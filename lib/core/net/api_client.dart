import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:dio_cookie_manager/dio_cookie_manager.dart';
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../error/api_error.dart';

/// F0-04 / F0-07 — the HTTP client.
///
/// ## Why a cookie jar and not a bearer token
///
/// Verified at commit `7704a2a`: no controller returns a token in a response
/// body. `token.service.js` sets `awajahi_access_token` (15 min),
/// `awajahi_refresh_token` (30 days) and `awajahi_csrf_token` (30 days) as
/// cookies. `authMiddleware` *does* accept `Authorization: Bearer`, but:
///
/// * `POST /auth/refresh` reads `req.cookies.awajahi_refresh_token` only,
/// * `POST /auth/logout` likewise,
/// * `POST /auth/switch-tenant` likewise,
/// * `csrfProtect` compares the cookie against the `x-csrf-token` header and
///   never looks at the Authorization header.
///
/// So a header-only client can read but can never write. Until BE-01 lands, a
/// persistent cookie jar is not a preference — it is the only thing that works.
class ApiClient {
  ApiClient._(this._dio, this._bare, this._jar, this.baseUrl);

  final Dio _dio;

  /// Used for `/auth/refresh` so a failing refresh cannot recurse into the
  /// retry interceptor.
  final Dio _bare;

  final PersistCookieJar _jar;
  final String baseUrl;

  static const _uuid = Uuid();

  /// Mirrored from the `csrfToken` field of every auth response body, and
  /// re-read from the jar on cold start. Sent as `x-csrf-token` on every
  /// mutation because `csrfProtect` runs globally before routing.
  String? _csrf;

  Future<bool>? _refreshCall;

  /// Fired when the session is unrecoverable — no refresh cookie, a rejected
  /// refresh, or `REFRESH_TOKEN_REUSE`. The app drops to login.
  void Function()? onSessionLost;

  /// Fired when the server reports `must_change_password`, so the router can
  /// raise the blocking screen from anywhere.
  void Function()? onPasswordChangeRequired;

  static Future<ApiClient> create({required String baseUrl}) async {
    final dir = await getApplicationSupportDirectory();
    final jar = PersistCookieJar(
      storage: FileStorage('${dir.path}/.cookies'),
      ignoreExpires: false,
    );

    BaseOptions opts() => BaseOptions(
      baseUrl: baseUrl,
      connectTimeout: const Duration(seconds: 12),
      receiveTimeout: const Duration(seconds: 25),
      sendTimeout: const Duration(seconds: 60),
      headers: const {
        'Accept': 'application/json',
        // Harmless today. Once BE-01 lands this is the switch that turns
        // on the body-token path server-side.
        'X-Client': 'mobile',
      },
      // Never throw on status — ApiError decides what a status means.
      validateStatus: (_) => true,
    );

    final dio = Dio(opts());
    final bare = Dio(opts());

    dio.interceptors.add(CookieManager(jar));
    bare.interceptors.add(CookieManager(jar));

    final client = ApiClient._(dio, bare, jar, baseUrl);
    dio.interceptors.add(_AuthInterceptor(client));
    await client._loadCsrfFromJar();
    return client;
  }

  Future<void> _loadCsrfFromJar() async {
    try {
      final cookies = await _jar.loadForRequest(Uri.parse(baseUrl));
      for (final c in cookies) {
        if (c.name == 'awajahi_csrf_token') {
          _csrf = c.value;
          return;
        }
      }
    } catch (_) {
      // A corrupt jar is not worth crashing over; the next login rebuilds it.
    }
  }

  /// Call after any response whose body carries a `csrfToken`.
  void adoptCsrf(Object? body) {
    if (body is Map && body['csrfToken'] is String) {
      _csrf = body['csrfToken'] as String;
    }
  }

  String? get csrfToken => _csrf;

  /// Server contract: `^[a-zA-Z0-9_-]{16,64}$`. A v4 UUID with the dashes
  /// stripped is 32 chars and always matches.
  static String newIdempotencyKey() => _uuid.v4().replaceAll('-', '');

  // ── verbs ───────────────────────────────────────────────────────────────

  Future<T> get<T>(String path, {Map<String, dynamic>? query}) =>
      _send<T>('GET', path, query: query);

  Future<T> post<T>(
    String path, {
    Object? body,
    String? idempotencyKey,
    Map<String, dynamic>? query,
  }) => _send<T>(
    'POST',
    path,
    body: body,
    idempotencyKey: idempotencyKey,
    query: query,
  );

  Future<T> patch<T>(String path, {Object? body, String? idempotencyKey}) =>
      _send<T>('PATCH', path, body: body, idempotencyKey: idempotencyKey);

  Future<T> put<T>(String path, {Object? body, String? idempotencyKey}) =>
      _send<T>('PUT', path, body: body, idempotencyKey: idempotencyKey);

  Future<T> delete<T>(String path, {Object? body, String? idempotencyKey}) =>
      _send<T>('DELETE', path, body: body, idempotencyKey: idempotencyKey);

  Future<T> _send<T>(
    String method,
    String path, {
    Object? body,
    Map<String, dynamic>? query,
    String? idempotencyKey,
  }) async {
    // `validateStatus: (_) => true` stops Dio throwing on a status code, but
    // it does NOT stop it throwing on a transport failure — a refused
    // connection, a DNS miss, a timeout. Those arrive as a raw DioException.
    //
    // Every caller catches `on ApiError`, so letting one through turns "the
    // lorry is in a dead zone" into an unhandled exception and no offline
    // state at all. Convert here, at the single door every request goes
    // through.
    final Response<dynamic> res;
    try {
      res = await _dio.request<dynamic>(
        path,
        data: body,
        queryParameters: query,
        options: Options(
          method: method,
          headers: {'X-Idempotency-Key': ?idempotencyKey},
        ),
      );
    } on ApiError {
      rethrow;
    } catch (e) {
      throw ApiError.from(e);
    }
    return _unwrap<T>(res);
  }

  T _unwrap<T>(Response<dynamic> res) {
    final status = res.statusCode ?? 0;
    if (status >= 200 && status < 300) {
      adoptCsrf(res.data);
      return res.data as T;
    }
    final err = ApiError.fromResponse(
      res.data,
      status: status,
      path: res.requestOptions.path,
    );
    if (err.code == ApiErrorCode.passwordChangeRequired) {
      onPasswordChangeRequired?.call();
    }
    if (err.isFatalAuth) onSessionLost?.call();
    throw err;
  }

  /// Multipart POST, for the endpoints that take a file directly rather than
  /// through an S3 presign: `POST /api/documents` and `/api/quick-upload/*`.
  ///
  /// For `/documents` the server caps at 5 MB and accepts only JPEG, PNG and PDF
  /// (`uploadMiddleware`), so callers compress before getting here — a 413
  /// after a slow upload on 2G is the worst possible way to find out.
  Future<T> postMultipart<T>(
    String path, {
    required File file,
    required String fileField,
    required Map<String, dynamic> fields,
    String? filename,
    String? contentType,
    String? idempotencyKey,
    Duration? receiveTimeout,
  }) async {
    final form = FormData.fromMap({
      ...fields,
      fileField: await MultipartFile.fromFile(
        file.path,
        filename: filename ?? file.path.split(Platform.pathSeparator).last,
        contentType: contentType == null
            ? null
            : DioMediaType.parse(contentType),
      ),
    });

    final Response<dynamic> res;
    try {
      res = await _dio.post<dynamic>(
        path,
        data: form,
        options: Options(
          headers: {'X-Idempotency-Key': ?idempotencyKey},
          // Null keeps the client-wide 25 s. Quick Upload's analyse step runs
          // the file through an LLM, which routinely takes longer than that.
          receiveTimeout: receiveTimeout,
        ),
      );
    } on ApiError {
      rethrow;
    } catch (e) {
      throw ApiError.from(e);
    }
    return _unwrap<T>(res);
  }

  /// GET an endpoint that answers either with a file or with JSON — the
  /// report export sends the spreadsheet itself for a small report and a
  /// `202 { job_id }` for a large one. The body comes back as bytes either
  /// way; [json] is the decoded body when the server said it was JSON.
  ///
  /// An error status still throws [ApiError], decoded from its JSON body.
  Future<({int status, List<int> bytes, Map<dynamic, dynamic>? json})>
  getFileOrJson(String path, {Map<String, dynamic>? query}) async {
    final Response<List<int>> res;
    try {
      res = await _dio.get<List<int>>(
        path,
        queryParameters: query,
        options: Options(
          responseType: ResponseType.bytes,
          receiveTimeout: const Duration(seconds: 60),
        ),
      );
    } on ApiError {
      rethrow;
    } catch (e) {
      throw ApiError.from(e);
    }
    final bytes = res.data ?? const <int>[];
    final type = res.headers.value(Headers.contentTypeHeader) ?? '';
    Map<dynamic, dynamic>? json;
    if (type.contains('json')) {
      try {
        final decoded = jsonDecode(utf8.decode(bytes));
        if (decoded is Map) json = decoded;
      } catch (_) {}
    }
    final status = res.statusCode ?? 0;
    if (status < 200 || status >= 300) {
      final err = ApiError.fromResponse(
        json,
        status: status,
        path: res.requestOptions.path,
      );
      if (err.isFatalAuth) onSessionLost?.call();
      throw err;
    }
    return (status: status, bytes: bytes, json: json);
  }

  /// The bytes behind a signed S3 link: fetched bare, since S3 refuses a
  /// request carrying this app's cookies or auth header.
  Future<List<int>> fetchSigned(String url) async {
    try {
      final res = await Dio().get<List<int>>(
        url,
        options: Options(
          responseType: ResponseType.bytes,
          receiveTimeout: const Duration(seconds: 60),
        ),
      );
      return res.data ?? const [];
    } catch (e) {
      throw ApiError.from(e);
    }
  }

  /// Download an authenticated endpoint's bytes to a local file.
  ///
  /// `/documents/:id/file` streams from S3 behind `authenticate` +
  /// `authorise('documents','read')`, and the session is an httpOnly cookie
  /// held in this client's jar. Handing that URL to the system browser gets a
  /// 401 every time — the bytes have to come through here.
  ///
  /// Returns the path written. Errors arrive as [ApiError] like any other
  /// call, including transport failures.
  Future<String> downloadToFile(
    String path, {
    required String savePath,
    Map<String, dynamic>? query,
  }) async {
    try {
      await _dio.download(
        path,
        savePath,
        queryParameters: query,
        // `download` has its own default validateStatus, so an error status
        // has to be caught rather than inspected: the body on failure is a
        // JSON envelope, not the file.
      );
    } on ApiError {
      rethrow;
    } catch (e) {
      final err = ApiError.from(e);
      if (err.isFatalAuth) onSessionLost?.call();
      throw err;
    }
    return savePath;
  }

  /// Raw S3 PUT. No cookies, no auth header, and the Content-Type must match
  /// the `file_type` sent to `/presign` byte for byte — it is part of the
  /// signature, and a mismatch fails with an opaque 403.
  Future<void> putToS3({
    required String url,
    required File file,
    required String contentType,
  }) async {
    final bytes = await file.readAsBytes();
    final Response<dynamic> res;
    try {
      res = await Dio().put<dynamic>(
        url,
        data: Stream.fromIterable([bytes]),
        options: Options(
          headers: {
            Headers.contentTypeHeader: contentType,
            Headers.contentLengthHeader: bytes.length,
          },
          validateStatus: (_) => true,
        ),
      );
    } catch (e) {
      // Same reason as _send: a dropped upload must reach the outbox as a
      // transport ApiError so the row is requeued, not failed.
      throw ApiError.from(e);
    }
    final code = res.statusCode ?? 0;
    if (code < 200 || code >= 300) {
      throw ApiError(
        code: ApiErrorCode.unknown,
        message: "Couldn't upload the photo.",
        status: code,
        path: 's3',
      );
    }
  }

  // ── refresh ─────────────────────────────────────────────────────────────

  /// Single-flight. Ten screens hitting 401 at once produce **one** refresh
  /// call — firing several in parallel rotates the refresh token repeatedly and
  /// trips the server's reuse detection, which logs the user out for real.
  Future<bool> refresh() {
    final inFlight = _refreshCall;
    if (inFlight != null) return inFlight;

    final completer = Completer<bool>();
    _refreshCall = completer.future;

    Future<void>(() async {
      try {
        final res = await _bare.post<dynamic>('/auth/refresh');
        final ok = (res.statusCode ?? 0) >= 200 && (res.statusCode ?? 0) < 300;
        if (ok) adoptCsrf(res.data);
        if (!ok) {
          final err = ApiError.fromResponse(res.data, status: res.statusCode);
          if (err.code == ApiErrorCode.refreshTokenReuse) onSessionLost?.call();
        }
        completer.complete(ok);
      } catch (_) {
        completer.complete(false);
      } finally {
        _refreshCall = null;
      }
    });

    return completer.future;
  }

  Future<void> clearSession() async {
    _csrf = null;
    await _jar.deleteAll();
  }
}

class _AuthInterceptor extends Interceptor {
  _AuthInterceptor(this.client);

  final ApiClient client;

  static const _retriedFlag = 'awajahi.retried';

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    final method = options.method.toUpperCase();
    final mutating = method != 'GET' && method != 'HEAD' && method != 'OPTIONS';
    final csrf = client.csrfToken;
    if (mutating && csrf != null) {
      options.headers['x-csrf-token'] = csrf;
    }
    handler.next(options);
  }

  @override
  void onResponse(
    Response<dynamic> response,
    ResponseInterceptorHandler handler,
  ) async {
    final status = response.statusCode ?? 0;
    final alreadyRetried = response.requestOptions.extra[_retriedFlag] == true;

    // validateStatus lets everything through, so the retry decision lives here
    // rather than in onError.
    final worthRetrying =
        !alreadyRetried &&
        (status == 401 || status == 403) &&
        !response.requestOptions.path.startsWith('/auth/refresh');

    if (!worthRetrying) return handler.next(response);

    final err = ApiError.fromResponse(response.data, status: status);

    // A 403 is only worth a retry when it is specifically a stale CSRF token.
    // A permissions 403 will fail identically forever.
    final retryable =
        err.code == ApiErrorCode.invalidAccessToken ||
        err.code == ApiErrorCode.csrfInvalid ||
        (status == 401 && err.code == ApiErrorCode.unknown);

    if (!retryable) return handler.next(response);

    final refreshed = await client.refresh();
    if (!refreshed) return handler.next(response);

    try {
      final opts = response.requestOptions;
      opts.extra[_retriedFlag] = true;
      final csrf = client.csrfToken;
      if (csrf != null) opts.headers['x-csrf-token'] = csrf;
      final retried = await client._dio.fetch<dynamic>(opts);
      return handler.resolve(retried);
    } catch (_) {
      return handler.next(response);
    }
  }
}
