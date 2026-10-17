import 'dart:io';

import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/db/database.dart';
import '../../core/error/api_error.dart';
import '../../core/net/api_client.dart';
import '../../core/providers.dart';
import '../../core/refresh.dart';
import '../auth/auth_controller.dart';
import '../auth/session.dart';
import 'models/company_profile.dart';

/// Who may open company settings, and who may change them.
///
/// Not `company_settings` alone. `GET /api/company` and `POST /api/company`
/// read and write **the signed-in user's own** company (`user.company_id`),
/// not the active tenant's. An admin of somebody else's company who opened
/// this screen would be shown — and would save into — their own record, under
/// the other company's name. So the screen only exists while the active
/// company is the user's own, which is the owner's session and nobody else's.
/// (Reported as BE-24.)
class CompanyAccess {
  const CompanyAccess({required this.canView, required this.canEdit});

  static const none = CompanyAccess(canView: false, canEdit: false);

  final bool canView;
  final bool canEdit;

  static CompanyAccess of(SessionUser? user, SessionAccess access) {
    if (user == null || access.isEntityLinked) return none;
    if (user.activeTenantId != user.userId) return none;
    return CompanyAccess(
      canView: access.canRead(Res.companySettings),
      canEdit: access.can(Res.companySettings, Act.update),
    );
  }
}

final companyAccessProvider = Provider<CompanyAccess>((ref) {
  return CompanyAccess.of(
    ref.watch(sessionProvider),
    ref.watch(accessProvider),
  );
});

/// Phase F-135 — the company's name, tax numbers, address, bank details and
/// branding, which every invoice and bilty prints.
///
/// Reads cache and work offline. Writes go straight to the server, not the
/// outbox: an image upload needs a fresh presigned URL anyway, and a settings
/// change queued for later would print the old GSTIN on the next invoice
/// while the screen said it had been saved.
class CompanyRepository {
  CompanyRepository(this._api, this._db, this._tenantId);

  final ApiClient _api;
  final AppDatabase _db;
  final String _tenantId;

  static const cacheKey = 'company:profile';

  Future<({CompanyProfile? profile, DateTime fetchedAt})?> readCache() async {
    final row = await _db.readCache(cacheKey, _tenantId);
    if (row == null) return null;
    final data = row.data;
    return (
      profile: data is Map ? CompanyProfile.fromJson(data) : null,
      fetchedAt: row.fetchedAt,
    );
  }

  /// `GET /api/company`. Null when the account has never saved one — the
  /// server answers that with a 404 "Company profile not set", which is a
  /// state of the account and not a failure.
  Future<CompanyProfile?> fetch() async {
    try {
      final res = await _api.get<Map<dynamic, dynamic>>('/company');
      final data = res['data'];
      if (data is! Map) return null;
      await _db.writeCache(cacheKey, _tenantId, data);
      return CompanyProfile.fromJson(data);
    } on ApiError catch (e) {
      if (e.status == 404) {
        await _db.writeCache(cacheKey, _tenantId, null);
        return null;
      }
      rethrow;
    }
  }

  /// `POST /api/company`, gated on `company_settings:update`. The server
  /// answers with the whole saved record.
  Future<CompanyProfile> save(Map<String, Object?> body) async {
    final res = await _api.post<Map<dynamic, dynamic>>('/company', body: body);
    final data = res['data'];
    if (data is! Map) {
      throw ApiError(
        code: ApiErrorCode.unknown,
        message: "The server didn't send the company back.",
      );
    }
    await _db.writeCache(cacheKey, _tenantId, data);
    return CompanyProfile.fromJson(data);
  }

  /// Upload [source] as [asset] and point the company at it.
  ///
  /// The web's three steps: `POST /storage/uploads/request-url` for a
  /// presigned PUT, the PUT itself, then `POST /company` with the one dotted
  /// branding path.
  Future<CompanyProfile> uploadBranding(
    BrandingAsset asset,
    File source,
  ) async {
    final (file, mime) = await prepareBrandingImage(asset, source);
    final presign = await _api.post<Map<dynamic, dynamic>>(
      '/storage/uploads/request-url',
      body: {
        'filename': file.path.split(Platform.pathSeparator).last,
        'mime_type': mime,
        'purpose': asset.purpose,
      },
    );
    final data = presign['data'];
    final url = data is Map ? data['upload_url']?.toString() : null;
    final objectPath = data is Map ? data['object_path']?.toString() : null;
    if (url == null || objectPath == null) {
      throw ApiError(
        code: ApiErrorCode.unknown,
        message: "Couldn't prepare the upload.",
      );
    }
    // Content-Type is part of the signature; it must be the mime sent above.
    await _api.putToS3(url: url, file: file, contentType: mime);
    return save({asset.path: objectPath});
  }

  /// Take the image off the company. The file stays in the bucket, as it
  /// does when the web removes one.
  Future<CompanyProfile> removeBranding(BrandingAsset asset) =>
      save({asset.path: null});

  /// `GET /api/storage/objects/url` — a signed link, valid 15 minutes.
  Future<String?> imageUrl(String objectPath) async {
    final res = await _api.get<Map<dynamic, dynamic>>(
      '/storage/objects/url',
      query: {'path': objectPath},
    );
    final data = res['data'];
    return data is Map ? data['url']?.toString() : null;
  }
}

/// Shrinks a phone photo to what the server accepts for [asset].
///
/// A logo goes up as JPEG. A signature or stamp must be PNG and under 500 KB,
/// and a PNG's size is set by its pixels rather than a quality knob, so it is
/// re-encoded at falling widths until it fits.
Future<(File, String)> prepareBrandingImage(
  BrandingAsset asset,
  File source,
) async {
  final dir = await getTemporaryDirectory();
  final stamp = DateTime.now().millisecondsSinceEpoch;
  final widths = asset.pngOnly ? const [900, 700, 500, 360] : const [1200, 800];
  for (final w in widths) {
    final out =
        '${dir.path}/${asset.purpose}_${stamp}_$w'
        '.${asset.pngOnly ? 'png' : 'jpg'}';
    final result = await FlutterImageCompress.compressAndGetFile(
      source.absolute.path,
      out,
      format: asset.pngOnly ? CompressFormat.png : CompressFormat.jpeg,
      quality: 85,
      minWidth: w,
      minHeight: w,
    );
    if (result == null) continue;
    final file = File(result.path);
    if (await file.length() <= asset.maxBytes) {
      return (file, asset.pngOnly ? 'image/png' : 'image/jpeg');
    }
  }
  throw ApiError(
    code: ApiErrorCode.unknown,
    message:
        'That picture is too large for a ${asset.label.toLowerCase()} '
        '(${asset.maxBytes ~/ 1024} KB at most). Try a closer crop.',
  );
}

final companyRepositoryProvider = Provider<CompanyRepository>((ref) {
  return CompanyRepository(
    ref.watch(apiClientProvider),
    ref.watch(databaseProvider),
    ref.watch(tenantIdProvider),
  );
});

/// A signed link to one branding image, minted when its thumbnail is shown.
/// Keyed by object path, so a replaced image asks for a new link.
final brandingImageUrlProvider = FutureProvider.autoDispose
    .family<String?, String>((ref, objectPath) {
      return ref.watch(companyRepositoryProvider).imageUrl(objectPath);
    });

class CompanyState {
  const CompanyState({
    this.profile,
    this.loaded = false,
    this.loading = false,
    this.failed = false,
    this.fetchedAt,
    this.offline = false,
  });

  /// Null both before the first answer and when the account has no company;
  /// [loaded] tells the two apart.
  final CompanyProfile? profile;
  final bool loaded;
  final bool loading;
  final bool failed;
  final DateTime? fetchedAt;
  final bool offline;

  CompanyState copyWith({CompanyProfile? profile}) => CompanyState(
    profile: profile ?? this.profile,
    loaded: true,
    fetchedAt: DateTime.now().toUtc(),
  );
}

final companyProvider = NotifierProvider<CompanyController, CompanyState>(
  CompanyController.new,
);

class CompanyController extends Notifier<CompanyState> {
  @override
  CompanyState build() {
    listenForRevalidate(
      ref,
      ttl: AppDatabase.listTtl,
      fetchedAt: () => state.fetchedAt,
      refresh: () => refresh(background: true),
    );
    Future.microtask(load);
    return const CompanyState(loading: true);
  }

  Future<void> load() async {
    final repo = ref.read(companyRepositoryProvider);
    final cached = await repo.readCache();
    if (cached != null) {
      state = CompanyState(
        profile: cached.profile,
        loaded: true,
        fetchedAt: cached.fetchedAt,
      );
    }
    await refresh(background: cached != null);
  }

  Future<void> refresh({bool background = false}) async {
    if (!background) {
      state = CompanyState(
        profile: state.profile,
        loaded: state.loaded,
        loading: !state.loaded,
        fetchedAt: state.fetchedAt,
      );
    }
    try {
      final profile = await ref.read(companyRepositoryProvider).fetch();
      state = CompanyState(
        profile: profile,
        loaded: true,
        fetchedAt: DateTime.now().toUtc(),
      );
    } catch (_) {
      state = CompanyState(
        profile: state.profile,
        loaded: state.loaded,
        failed: !state.loaded,
        offline: state.loaded,
        fetchedAt: state.fetchedAt,
      );
    }
  }

  /// The server's answer to a write replaces what is shown, so the screen
  /// never displays a value the server did not keep.
  void saved(CompanyProfile profile) =>
      state = state.copyWith(profile: profile);
}
