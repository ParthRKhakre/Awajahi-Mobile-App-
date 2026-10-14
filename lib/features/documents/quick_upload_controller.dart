import 'dart:io';

import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/error/api_error.dart';
import '../../core/net/api_client.dart';
import '../../core/providers.dart';
import '../trips/trip_controller.dart';
import 'document_controller.dart';
import 'models/quick_upload.dart';

/// The server's own cap, `MAX_BATCH_FILES` in quickUploadRoutes.
const quickUploadMaxFiles = 20;

/// multer's `fileSize` limit on `/quick-upload/*`.
const _maxBytes = 15 * 1024 * 1024;

/// How many files are with the LLM at once. Each one is a slow, paid call,
/// so the batch trickles through rather than landing all twenty together.
const _parallel = 2;

/// The analyse step is an LLM call on the far side of a phone network.
const _analyseTimeout = Duration(seconds: 120);

enum QuickStatus {
  /// Being compressed and checked on the phone.
  preparing,

  /// Ready to send, waiting for a free slot.
  waiting,
  analysing,

  /// The server has said what it is. What happens next depends on the kind.
  ready,
  saving,
  saved,

  /// The server already holds these exact bytes. Not an error: the same scan
  /// is legitimately filed against a second trip.
  duplicate,

  /// Opened in Add expense and saved there.
  handedOff,
  failed,
}

class QuickItem {
  const QuickItem({
    required this.id,
    required this.name,
    this.path,
    this.mime,
    this.bytes,
    this.status = QuickStatus.preparing,
    this.analysis,
    this.kind,
    this.tripId,
    this.tripLabel,
    this.tripSuggested = false,
    this.message,
  });

  final String id;

  /// What the person picked, as they would recognise it.
  final String name;

  /// The file that is actually sent — a compressed copy for a photo.
  final String? path;
  final String? mime;
  final int? bytes;

  final QuickStatus status;
  final QuickAnalysis? analysis;

  /// The server's verdict, or the person's correction of it.
  final QuickKind? kind;

  final String? tripId;
  final String? tripLabel;

  /// True when [tripId] was matched rather than chosen. The row says so.
  final bool tripSuggested;

  /// Why it failed, or what it duplicates.
  final String? message;

  bool get isPdf => mime == 'application/pdf';

  /// Over the server's limit. Not worth a retry: it would only spend data.
  bool get tooBig => (bytes ?? 0) > _maxBytes;

  /// A failed row retries whichever step it failed at.
  bool get failedAnalysing => status == QuickStatus.failed && analysis == null;

  bool get canSave =>
      (status == QuickStatus.ready || status == QuickStatus.failed) &&
      analysis != null &&
      (kind?.isPaper ?? false);

  QuickItem copyWith({
    String? path,
    String? mime,
    int? bytes,
    QuickStatus? status,
    QuickAnalysis? analysis,
    QuickKind? kind,
    String? tripId,
    String? tripLabel,
    bool? tripSuggested,
    bool clearTrip = false,
    String? message,
    bool clearMessage = false,
  }) => QuickItem(
    id: id,
    name: name,
    path: path ?? this.path,
    mime: mime ?? this.mime,
    bytes: bytes ?? this.bytes,
    status: status ?? this.status,
    analysis: analysis ?? this.analysis,
    kind: kind ?? this.kind,
    tripId: clearTrip ? null : (tripId ?? this.tripId),
    tripLabel: clearTrip ? null : (tripLabel ?? this.tripLabel),
    tripSuggested: clearTrip ? false : (tripSuggested ?? this.tripSuggested),
    message: clearMessage ? null : (message ?? this.message),
  );
}

class QuickUploadRepository {
  QuickUploadRepository(this._api);

  final ApiClient _api;

  /// `POST /quick-upload/analyze`. Field name `file`, one file per request.
  Future<QuickAnalysis> analyse(QuickItem item) async {
    final data = await _api.postMultipart<dynamic>(
      '/quick-upload/analyze',
      file: File(item.path!),
      fileField: 'file',
      fields: const {},
      filename: _sendName(item),
      contentType: item.mime,
      receiveTimeout: _analyseTimeout,
    );
    return QuickAnalysis.fromJson(data);
  }

  /// `POST /quick-upload/confirm` for a transport paper.
  ///
  /// Sent directly, never through the outbox. A retry is safe all the same:
  /// the server hashes the bytes, so a confirm that landed before a timeout
  /// comes back as a 409 duplicate rather than a second document.
  Future<void> filePaper(
    QuickItem item, {
    required QuickKind kind,
    String? tripId,
    bool allowDuplicate = false,
  }) async {
    await _api.postMultipart<dynamic>(
      '/quick-upload/confirm',
      file: File(item.path!),
      fileField: 'file',
      fields: {
        'category': kind.wire,
        'trip_id': ?tripId,
        if (allowDuplicate) 'allow_duplicate': 'true',
      },
      filename: _sendName(item),
      contentType: item.mime,
    );
  }
}

/// The name the server files it under. A gallery HEIC has been re-encoded
/// as JPEG by now, and the server takes its stored extension from the name.
String _sendName(QuickItem item) {
  final name = item.name;
  if (item.mime != 'image/jpeg' ||
      RegExp(r'\.jpe?g$', caseSensitive: false).hasMatch(name)) {
    return name;
  }
  final dot = name.lastIndexOf('.');
  return '${dot > 0 ? name.substring(0, dot) : name}.jpg';
}

final quickUploadRepositoryProvider = Provider<QuickUploadRepository>(
  (ref) => QuickUploadRepository(ref.watch(apiClientProvider)),
);

/// One batch, for as long as the Quick Upload screen is open.
final quickUploadProvider =
    AutoDisposeNotifierProvider<QuickUploadController, List<QuickItem>>(
      QuickUploadController.new,
    );

class QuickUploadController extends AutoDisposeNotifier<List<QuickItem>> {
  bool _disposed = false;
  int _seq = 0;
  int _inFlight = 0;

  @override
  List<QuickItem> build() {
    ref.onDispose(() => _disposed = true);
    return const [];
  }

  QuickUploadRepository get _repo => ref.read(quickUploadRepositoryProvider);

  int get room => quickUploadMaxFiles - state.length;

  QuickItem? _find(String id) {
    for (final i in state) {
      if (i.id == id) return i;
    }
    return null;
  }

  void _put(String id, QuickItem Function(QuickItem) change) {
    if (_disposed) return;
    state = [for (final i in state) i.id == id ? change(i) : i];
  }

  /// Adds picked files, up to the batch cap. Returns how many were left out.
  Future<int> add(List<({String path, String name})> picked) async {
    final take = picked.take(room > 0 ? room : 0).toList();
    final fresh = [
      for (final p in take)
        QuickItem(id: 'q${_seq++}', name: p.name, path: p.path),
    ];
    state = [...state, ...fresh];
    await Future.wait(fresh.map(_prepare));
    _pump();
    return picked.length - take.length;
  }

  void remove(String id) {
    final item = _find(id);
    // Pulling a row out from under its own request would let the answer land
    // on nothing; it can go once the server has replied.
    if (item == null ||
        item.status == QuickStatus.analysing ||
        item.status == QuickStatus.saving) {
      return;
    }
    state = [
      for (final i in state)
        if (i.id != id) i,
    ];
  }

  /// The person knows better than the LLM. Only the paper kinds can be
  /// chosen by hand: turning a file into a receipt or a list needs data the
  /// server did not extract.
  void setKind(String id, QuickKind kind) {
    if (!kind.isPaper) return;
    _put(id, (i) => i.copyWith(kind: kind));
  }

  void setTrip(String id, {String? tripId, String? label}) {
    _put(
      id,
      (i) => tripId == null
          ? i.copyWith(clearTrip: true)
          : i.copyWith(tripId: tripId, tripLabel: label, tripSuggested: false),
    );
  }

  void markHandedOff(String id) =>
      _put(id, (i) => i.copyWith(status: QuickStatus.handedOff));

  void retry(String id) {
    final item = _find(id);
    if (item == null || item.status != QuickStatus.failed) return;
    if (item.tooBig) return;
    if (item.failedAnalysing) {
      _put(
        id,
        (i) => i.copyWith(status: QuickStatus.waiting, clearMessage: true),
      );
      _pump();
    } else {
      save(id);
    }
  }

  /// Compress a photo, check the size, decide the type.
  Future<void> _prepare(QuickItem item) async {
    var path = item.path!;
    final lower = item.name.toLowerCase();
    final isPdf = lower.endsWith('.pdf');
    var mime = isPdf
        ? 'application/pdf'
        : lower.endsWith('.png')
        ? 'image/png'
        : 'image/jpeg';

    if (!isPdf) {
      // Sharper than a receipt: an LR's small print is exactly what the LLM
      // has to read. Also turns a gallery HEIC into a JPEG the server takes.
      try {
        final dir = await getTemporaryDirectory();
        final out = await FlutterImageCompress.compressAndGetFile(
          path,
          '${dir.path}/quick_${DateTime.now().microsecondsSinceEpoch}.jpg',
          quality: 82,
          minWidth: 2000,
          minHeight: 2000,
        );
        if (out != null) {
          path = out.path;
          mime = 'image/jpeg';
        }
      } catch (_) {
        // The original is still worth trying.
      }
    }

    final bytes = await _length(path);
    if (bytes == null) {
      _put(
        item.id,
        (i) => i.copyWith(
          status: QuickStatus.failed,
          message: "Couldn't read this file.",
        ),
      );
      return;
    }

    if (bytes > _maxBytes) {
      _put(
        item.id,
        (i) => i.copyWith(
          path: path,
          mime: mime,
          bytes: bytes,
          status: QuickStatus.failed,
          message: 'Over the 15 MB limit.',
        ),
      );
      return;
    }

    _put(
      item.id,
      (i) => i.copyWith(
        path: path,
        mime: mime,
        bytes: bytes,
        status: QuickStatus.waiting,
      ),
    );
  }

  static Future<int?> _length(String path) async {
    try {
      return await File(path).length();
    } catch (_) {
      return null;
    }
  }

  void _pump() {
    while (!_disposed && _inFlight < _parallel) {
      final next = state
          .where((i) => i.status == QuickStatus.waiting)
          .firstOrNull;
      if (next == null) return;
      _inFlight++;
      _put(next.id, (i) => i.copyWith(status: QuickStatus.analysing));
      _analyse(next.id).whenComplete(() {
        _inFlight--;
        _pump();
      });
    }
  }

  Future<void> _analyse(String id) async {
    final item = _find(id);
    if (item == null) return;
    try {
      final a = await _repo.analyse(item);
      // The screen was closed while the LLM was reading. `ref` is dead.
      if (_disposed) return;
      final trip = a.kind.isPaper
          ? suggestTrip(a.paper, ref.read(tripListProvider).trips)
          : null;
      _put(
        id,
        (i) => i.copyWith(
          status: QuickStatus.ready,
          analysis: a,
          kind: a.kind,
          tripId: trip?.id,
          tripLabel: trip == null
              ? null
              : '${trip.referenceLabel}  ·  ${trip.route}',
          tripSuggested: trip != null,
          clearMessage: true,
        ),
      );
    } on ApiError catch (e) {
      _put(id, (i) => i.copyWith(status: QuickStatus.failed, message: _say(e)));
    }
  }

  /// Files one paper. [allowDuplicate] is the "save anyway" on a duplicate.
  Future<void> save(String id, {bool allowDuplicate = false}) async {
    final item = _find(id);
    final kind = item?.kind;
    if (item == null || kind == null || !kind.isPaper) return;
    if (item.status == QuickStatus.saving || item.status == QuickStatus.saved) {
      return;
    }

    _put(id, (i) => i.copyWith(status: QuickStatus.saving, clearMessage: true));
    try {
      await _repo.filePaper(
        item,
        kind: kind,
        tripId: item.tripId,
        allowDuplicate: allowDuplicate,
      );
      _put(id, (i) => i.copyWith(status: QuickStatus.saved));
      if (!_disposed) {
        // So the library, and a trip's Docs tab, show it without a pull.
        ref
            .read(documentControllerProvider.notifier)
            .refresh(background: true)
            .ignore();
      }
    } on ApiError catch (e) {
      final dup = e.rawCode == 'DUPLICATE_DOCUMENT';
      _put(
        id,
        (i) => i.copyWith(
          status: dup ? QuickStatus.duplicate : QuickStatus.failed,
          message: dup ? e.message : _say(e),
        ),
      );
    }
  }

  /// Every paper that is ready, one after another. Sequential on purpose: a
  /// batch on 2G is better landing one file at a time than all timing out
  /// together.
  Future<void> saveAllPapers() async {
    final ids = [
      for (final i in state)
        if (i.status == QuickStatus.ready && (i.kind?.isPaper ?? false)) i.id,
    ];
    for (final id in ids) {
      if (_disposed) return;
      await save(id);
    }
  }

  static String _say(ApiError e) {
    if (e.code == ApiErrorCode.offline) return 'No connection. Try again.';
    if (e.code == ApiErrorCode.timeout) {
      return 'The server took too long. Try again.';
    }
    if (e.status == 413) return 'Over the 15 MB limit.';
    return e.message;
  }
}
