import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/db/database.dart';
import '../../core/error/api_error.dart';
import '../../core/net/api_client.dart';
import '../../core/outbox/outbox.dart';
import '../../core/providers.dart';
import '../../core/refresh.dart';
import '../auth/auth_controller.dart';
import 'models/document.dart';

/// F2-11 … F2-20.
class DocumentRepository {
  DocumentRepository(this._api, this._db, this._tenantId);

  final ApiClient _api;
  final AppDatabase _db;
  final String _tenantId;

  static const cacheKey = 'documents:all';

  String get tenantId => _tenantId;

  Future<({List<DocumentFile> docs, DateTime fetchedAt})?> readCache() async {
    final row = await _db.readCache(cacheKey, _tenantId);
    if (row == null) return null;
    return (docs: decode(row.data), fetchedAt: row.fetchedAt);
  }

  /// `GET /api/documents` → `{success, count, data}`.
  ///
  /// Deliberately does **not** pass page/limit yet. BE-03 made pagination
  /// opt-in, and a fleet's document count is in the hundreds, not the
  /// millions — one cached read is simpler and the whole library is then
  /// available offline. Switch to paging when a real tenant makes it hurt.
  Future<List<DocumentFile>> fetch() async {
    final res = await _api.get<Map<dynamic, dynamic>>('/documents');
    final data = res['data'];
    await _db.writeCache(cacheKey, _tenantId, data);
    return decode(data);
  }

  /// Static because it is pure — that is what makes the wire contract
  /// testable without standing up a client and a database.
  static List<DocumentFile> decode(Object? data) {
    if (data is! List) return const [];
    final out = <DocumentFile>[];
    for (final item in data) {
      if (item is! Map) continue;
      final d = DocumentFile.fromJson(item);
      if (d.id.isNotEmpty) out.add(d);
    }
    return out;
  }

  /// F2-12 / F2-13 / F2-20 — queue an upload.
  ///
  /// Multipart through the outbox: `POST /api/documents` takes the file
  /// directly through multer, with no presign step. Queuing rather than
  /// posting is the point — a document is usually snapped standing next to the
  /// lorry, which is exactly where there is no signal.
  Future<void> enqueueUpload(
    Outbox outbox, {
    required File file,
    required DocOwner ownerType,
    required String ownerId,
    required String displayName,
    String? docType,
    DateTime? validityDate,
    required String mimeType,
  }) async {
    await outbox.enqueue(
      tenantId: _tenantId,
      method: 'POST',
      path: '/documents',
      attachmentField: 'file',
      attachmentPath: file.path,
      attachmentMime: mimeType,
      label: displayName,
      body: {
        'owner_type': ownerType.wire,
        'owner_id': ownerId,
        'display_name': displayName,
        if (docType != null && docType.trim().isNotEmpty)
          'doc_type': docType.trim(),
        if (validityDate != null)
          'validity_date': validityDate.toUtc().toIso8601String(),
      },
    );
  }

  /// F2-17. `PATCH /api/documents/:id/rename`.
  Future<void> rename(String id, String name) async {
    await _api.patch<dynamic>(
      '/documents/${Uri.encodeComponent(id)}/rename',
      body: {'display_name': name.trim()},
    );
    await _db.evictCache(cacheKey, _tenantId);
  }

  /// F2-18. Soft-delete server-side, gated on `documents:delete`.
  Future<void> remove(String id) async {
    await _api.delete<dynamic>('/documents/${Uri.encodeComponent(id)}');
    await _db.evictCache(cacheKey, _tenantId);
  }

  /// F2-19. `POST /api/documents/:id/share`.
  ///
  /// `mode` is required and must be `link` or `copy` — the server 400s without
  /// it. `link` signs for 24 hours, `copy` for 10 minutes. The response field
  /// is `signed_url`; there is no `url` or `share_url`.
  Future<String?> share(String id, {String mode = 'link'}) async {
    final res = await _api.post<Map<dynamic, dynamic>>(
      '/documents/${Uri.encodeComponent(id)}/share',
      body: {'mode': mode},
    );
    final data = res['data'];
    final url = data is Map ? data['signed_url'] : null;
    final s = url?.toString().trim();
    return (s == null || s.isEmpty) ? null : s;
  }

  /// F2-16 — pull the bytes down to a local file so the phone can open them.
  ///
  /// The endpoint is cookie-authenticated, so this cannot be a URL handed to
  /// the browser. Contents are written to the cache directory and are not part
  /// of the offline story: the app caches the document *index*, never the
  /// files.
  Future<String> download(String id, {required String savePath}) =>
      _api.downloadToFile(
        '/documents/${Uri.encodeComponent(id)}/file',
        savePath: savePath,
      );
}

/// The local copy of [doc], if one is already on the device.
///
/// Null means "not downloaded", never "does not exist" — the app caches the
/// document *index*, not the files. Grid thumbnails use this so a library
/// gets more visual the more of it you have actually opened, without a
/// screenful of tiles quietly costing a screenful of downloads. On a lorry
/// that is somebody's data plan.
Future<File?> cachedDocumentFile(DocumentFile doc) async {
  try {
    final dir = await getTemporaryDirectory();
    final f = File('${dir.path}/documents/${doc.id}${doc.fileExtension}');
    if (await f.exists() && await f.length() > 0) return f;
  } catch (_) {
    // A cache we cannot read is simply a cache miss.
  }
  return null;
}

final documentRepositoryProvider = Provider<DocumentRepository>((ref) {
  return DocumentRepository(
    ref.watch(apiClientProvider),
    ref.watch(databaseProvider),
    ref.watch(tenantIdProvider),
  );
});

class DocumentState {
  const DocumentState({
    this.library,
    this.fetchedAt,
    this.refreshing = false,
    this.error,
    this.offline = false,
    this.filter,
    this.counts = const {},
    this.query = '',
    this.sort = DocSort.urgency,
    this.view = DocView.list,
  });

  final DocumentLibrary? library;
  final DateTime? fetchedAt;
  final bool refreshing;
  final ApiError? error;
  final bool offline;
  final DocOwner? filter;

  /// Matched locally against name, type and owner id. The whole library is
  /// cached, so searching is a scan of a few hundred rows and keeps working
  /// with no signal — a round trip per keystroke would be slower and would
  /// stop working in a dead zone.
  final String query;

  final DocSort sort;

  /// Purely presentational — it changes nothing about what is in the library,
  /// so it does not go through `_publish`.
  final DocView view;

  /// Counts over the **unfiltered** library. The filter chips have to be drawn
  /// from these: taking them off [library] means that once you filter to
  /// Driver every other chip reads zero and disappears, and there is no way
  /// back to Party without going via All.
  final Map<DocOwner, int> counts;

  int get totalCount => counts.values.fold(0, (a, b) => a + b);

  bool get hasData => library != null;

  DocumentState copyWith({
    DocumentLibrary? library,
    DateTime? fetchedAt,
    bool? refreshing,
    ApiError? error,
    bool clearError = false,
    bool? offline,
    DocOwner? filter,
    bool clearFilter = false,
    Map<DocOwner, int>? counts,
    String? query,
    DocSort? sort,
    DocView? view,
  }) => DocumentState(
    library: library ?? this.library,
    fetchedAt: fetchedAt ?? this.fetchedAt,
    refreshing: refreshing ?? this.refreshing,
    error: clearError ? null : (error ?? this.error),
    offline: offline ?? this.offline,
    filter: clearFilter ? null : (filter ?? this.filter),
    counts: counts ?? this.counts,
    query: query ?? this.query,
    sort: sort ?? this.sort,
    view: view ?? this.view,
  );
}

final documentControllerProvider =
    NotifierProvider<DocumentController, DocumentState>(DocumentController.new);

/// Looked up in the unfiltered set on purpose. `state.library` holds the
/// filtered view, and a document that is merely filtered out is not a document
/// that is gone — the detail screen tells those two apart.
final documentByIdProvider = Provider.family<DocumentFile?, String>((ref, id) {
  final state = ref.watch(documentControllerProvider);
  if (state.library == null) return null;
  for (final d in ref.read(documentControllerProvider.notifier).all) {
    if (d.id == id) return d;
  }
  return null;
});

class DocumentController extends Notifier<DocumentState> {
  List<DocumentFile> _all = const [];

  /// Every document, ignoring the current filter.
  List<DocumentFile> get all => _all;

  @override
  DocumentState build() {
    listenForRevalidate(
      ref,
      ttl: AppDatabase.listTtl,
      fetchedAt: () => state.fetchedAt,
      refresh: () => refresh(background: true),
    );
    Future.microtask(load);
    return const DocumentState();
  }

  DocumentRepository get _repo => ref.read(documentRepositoryProvider);

  void _publish({
    DocOwner? filter,
    bool clearFilter = false,
    String? query,
    DocSort? sort,
  }) {
    final f = clearFilter ? null : (filter ?? state.filter);
    final q = query ?? state.query;
    final srt = sort ?? state.sort;
    state = state.copyWith(
      library: DocumentLibrary.from(_all, filter: f, query: q, sort: srt),
      // Always over the unfiltered, unsearched set, so a chip never reads zero
      // just because the search box is narrowing the view.
      counts: DocumentLibrary.countsOf(_all),
      filter: f,
      clearFilter: f == null,
      query: q,
      sort: srt,
    );
  }

  Future<void> load() async {
    final cached = await _repo.readCache();
    if (cached != null) {
      _all = cached.docs;
      state = state.copyWith(
        library: DocumentLibrary.from(
          _all,
          filter: state.filter,
          query: state.query,
          sort: state.sort,
        ),
        counts: DocumentLibrary.countsOf(_all),
        fetchedAt: cached.fetchedAt,
        clearError: true,
      );
    }
    await refresh(background: cached != null);
  }

  Future<void> refresh({bool background = false}) async {
    state = state.copyWith(refreshing: true, clearError: background);
    try {
      _all = await _repo.fetch();
      state = state.copyWith(
        library: DocumentLibrary.from(
          _all,
          filter: state.filter,
          query: state.query,
          sort: state.sort,
        ),
        counts: DocumentLibrary.countsOf(_all),
        fetchedAt: DateTime.now().toUtc(),
        refreshing: false,
        offline: false,
        clearError: true,
      );
    } on ApiError catch (e) {
      state = state.copyWith(
        refreshing: false,
        offline: e.isTransport,
        error: state.hasData ? null : e,
        clearError: state.hasData,
      );
    }
  }

  void setFilter(DocOwner? owner) =>
      _publish(filter: owner, clearFilter: owner == null);

  void setQuery(String query) => _publish(query: query);

  void setSort(DocSort sort) => _publish(sort: sort);

  void setView(DocView view) => state = state.copyWith(view: view);

  void toggleView() =>
      setView(state.view == DocView.list ? DocView.grid : DocView.list);

  Future<ApiError?> upload({
    required File file,
    required DocOwner ownerType,
    required String ownerId,
    required String displayName,
    String? docType,
    DateTime? validityDate,
    required String mimeType,
  }) async {
    try {
      await _repo.enqueueUpload(
        ref.read(outboxProvider),
        file: file,
        ownerType: ownerType,
        ownerId: ownerId,
        displayName: displayName,
        docType: docType,
        validityDate: validityDate,
        mimeType: mimeType,
      );
      // The server assigns the id, so there is no honest optimistic row to
      // add. The queue chip carries the pending state until it lands.
      return null;
    } on ApiError catch (e) {
      return e;
    }
  }

  Future<ApiError?> rename(String id, String name) async {
    try {
      await _repo.rename(id, name);
      _all = [
        for (final d in _all) d.id == id ? d.copyWith(name: name.trim()) : d,
      ];
      _publish();
      await refresh(background: true);
      return null;
    } on ApiError catch (e) {
      return e;
    }
  }

  Future<ApiError?> remove(String id) async {
    try {
      await _repo.remove(id);
      _all = _all.where((d) => d.id != id).toList();
      _publish();
      await refresh(background: true);
      return null;
    } on ApiError catch (e) {
      return e;
    }
  }

  /// [mode] picks the server's signing window: `link` is valid for 24 hours
  /// and is what gets sent to someone else, `copy` for 10 minutes and is what
  /// goes on the clipboard to be pasted straight away. The server refuses the
  /// request without one.
  Future<({String? url, ApiError? error})> share(
    String id, {
    String mode = 'link',
  }) async {
    try {
      return (url: await _repo.share(id, mode: mode), error: null);
    } on ApiError catch (e) {
      return (url: null, error: e);
    }
  }

  /// F2-16 — fetch the bytes and hand back a path the phone can open.
  ///
  /// The file lands in the cache directory under its own id, so opening the
  /// same document twice does not accumulate copies.
  ///
  /// A file already on disk is reused rather than re-fetched. Stored bytes are
  /// immutable — a rename changes `display_name` and nothing else, and a
  /// replaced document gets a new id — so a cached copy cannot go stale. This
  /// started mattering when the detail screen began fetching images on open
  /// for the preview: without it, every visit to a document costs its full
  /// size again, which on a lorry is somebody's data plan.
  ///
  /// [force] re-fetches anyway, for the retry after a failed or truncated
  /// download.
  Future<({String? path, ApiError? error})> open(
    DocumentFile doc, {
    bool force = false,
  }) async {
    try {
      final dir = await getTemporaryDirectory();
      final folder = Directory('${dir.path}/documents');
      if (!await folder.exists()) await folder.create(recursive: true);
      final path = '${folder.path}/${doc.id}${doc.fileExtension}';

      // Zero bytes means an interrupted download, not a cached file.
      final existing = File(path);
      if (!force && await existing.exists() && await existing.length() > 0) {
        return (path: path, error: null);
      }

      await _repo.download(doc.id, savePath: path);
      return (path: path, error: null);
    } on ApiError catch (e) {
      return (path: null, error: e);
    }
  }
}
