import 'dart:io';
import 'package:dio/dio.dart';

/// F0-15 — one error type, decoded from five different server envelopes.
///
/// The API does not have a uniform error shape (plan §3.3). All five of these
/// are in use right now:
///
/// ```
/// {success, error, code, details}        AppError path
/// {success, message}                     TripController, InvoiceController
/// {success, error, details}              expense / party / truck controllers
/// {success, error, error_code}           documentController
/// {success, error: "<CODE>", message}    driverRoutes — `error` holds the code
/// ```
///
/// The plan's rule — "read `code ?? error_code ?? error` for the machine value
/// and `error ?? message` for the human one" — gets shapes 3 and 5 backwards:
/// in shape 3 `error` is prose, in shape 5 it is a code. So we decide by
/// looking at the value rather than by trusting the key.
enum ApiErrorCode {
  // ── auth ──────────────────────────────────────────────────────────────
  invalidAccessToken('INVALID_ACCESS_TOKEN'),
  accessTokenRequired('ACCESS_TOKEN_REQUIRED'),
  notAuthenticated('NOT_AUTHENTICATED'),
  passwordChangeRequired('PASSWORD_CHANGE_REQUIRED'),
  refreshTokenReuse('REFRESH_TOKEN_REUSE'),
  accountLocked('ACCOUNT_LOCKED'),
  csrfInvalid('CSRF_INVALID'),

  // ── authorisation ─────────────────────────────────────────────────────
  resourceAccessDenied('RESOURCE_ACCESS_DENIED'),
  actionNotPermitted('ACTION_NOT_PERMITTED'),

  // ── idempotency ───────────────────────────────────────────────────────
  idempotencyKeyRequired('IDEMPOTENCY_KEY_REQUIRED'),
  idempotencyKeyInvalid('IDEMPOTENCY_KEY_INVALID'),
  idempotencyKeyReused('IDEMPOTENCY_KEY_REUSED'),

  // ── files ─────────────────────────────────────────────────────────────
  /// A locked bank-statement PDF (`/expenses/parse-statement`, a 401). Named
  /// so the auth interceptor does not mistake it for an expired session and
  /// retry an upload that cannot be resent.
  passwordRequired('PASSWORD_REQUIRED'),

  // ── throttling ────────────────────────────────────────────────────────
  rateLimited('RATE_LIMITED'),

  // ── transport, not a server response ──────────────────────────────────
  offline('_OFFLINE'),
  timeout('_TIMEOUT'),

  unknown('_UNKNOWN');

  const ApiErrorCode(this.wire);
  final String wire;

  static ApiErrorCode parse(String? raw) {
    if (raw == null) return ApiErrorCode.unknown;
    for (final c in ApiErrorCode.values) {
      if (c.wire == raw) return c;
    }
    return ApiErrorCode.unknown;
  }
}

class ApiError implements Exception {
  ApiError({
    required this.code,
    required this.message,
    this.rawCode,
    this.status,
    this.details,
    this.path,
  });

  final ApiErrorCode code;

  /// The server's string, kept even when it is not one we know by name.
  final String? rawCode;

  /// Display-safe. Never a bare error code.
  final String message;

  final int? status;
  final Object? details;
  final String? path;

  /// True when nothing reached the server — the request should be retried
  /// rather than surfaced as a failure. Capture flows queue instead.
  bool get isTransport =>
      code == ApiErrorCode.offline || code == ApiErrorCode.timeout;

  /// The session is gone. Drop to the login screen.
  bool get isFatalAuth =>
      code == ApiErrorCode.accessTokenRequired ||
      code == ApiErrorCode.notAuthenticated ||
      code == ApiErrorCode.refreshTokenReuse;

  /// A retry might succeed after a refresh. The interceptor handles these; by
  /// the time one reaches UI code it has already failed twice.
  bool get isRecoverable =>
      code == ApiErrorCode.invalidAccessToken ||
      code == ApiErrorCode.csrfInvalid;

  /// The UI should have prevented this by hiding the control. Worth reporting.
  bool get isPermissionBug =>
      code == ApiErrorCode.resourceAccessDenied ||
      code == ApiErrorCode.actionNotPermitted;

  static final _codeLike = RegExp(r'^[A-Z][A-Z0-9_]{2,}$');

  factory ApiError.from(Object error, [StackTrace? _]) {
    if (error is ApiError) return error;

    if (error is DioException) {
      switch (error.type) {
        case DioExceptionType.connectionTimeout:
        case DioExceptionType.sendTimeout:
        case DioExceptionType.receiveTimeout:
          return ApiError(
            code: ApiErrorCode.timeout,
            message: 'The server took too long to respond.',
            path: error.requestOptions.path,
          );
        case DioExceptionType.connectionError:
        case DioExceptionType.unknown:
          if (error.error is SocketException || error.error is HttpException) {
            return ApiError(
              code: ApiErrorCode.offline,
              message: "Couldn't reach the server.",
              path: error.requestOptions.path,
            );
          }
          break;
        default:
          break;
      }
      final res = error.response;
      if (res != null) {
        return ApiError.fromResponse(
          res.data,
          status: res.statusCode,
          path: error.requestOptions.path,
        );
      }
      return ApiError(
        code: ApiErrorCode.unknown,
        message: "Couldn't reach the server.",
        path: error.requestOptions.path,
      );
    }

    if (error is SocketException) {
      return ApiError(
        code: ApiErrorCode.offline,
        message: "Couldn't reach the server.",
      );
    }

    return ApiError(
      code: ApiErrorCode.unknown,
      message: 'Something went wrong.',
    );
  }

  factory ApiError.fromResponse(Object? body, {int? status, String? path}) {
    String? rawCode;
    String? human;
    Object? details;

    if (body is Map) {
      final code = body['code']?.toString();
      final errorCode = body['error_code']?.toString();
      final err = body['error']?.toString();
      final msg = body['message']?.toString();
      details = body['details'];

      // `error` is sometimes the machine code (driverRoutes) and sometimes the
      // prose (expense/party/truck). Shape decides, not the key name.
      final errIsCode = err != null && _codeLike.hasMatch(err);

      rawCode = code ?? errorCode ?? (errIsCode ? err : null);
      human = msg ?? (errIsCode ? null : err);
    } else if (body is String && body.isNotEmpty && body.length < 300) {
      human = body;
    }

    final parsed = ApiErrorCode.parse(rawCode);
    return ApiError(
      code: parsed,
      rawCode: rawCode,
      message: human?.trim().isNotEmpty == true
          ? human!.trim()
          : _fallbackMessage(parsed, status),
      status: status,
      details: details,
      path: path,
    );
  }

  static String _fallbackMessage(ApiErrorCode code, int? status) {
    switch (code) {
      case ApiErrorCode.accountLocked:
        return 'Too many failed attempts. This account is locked for 15 minutes.';
      case ApiErrorCode.rateLimited:
        return 'Too many requests. Try again in a moment.';
      case ApiErrorCode.passwordChangeRequired:
        return 'You need to set your own password before continuing.';
      case ApiErrorCode.resourceAccessDenied:
      case ApiErrorCode.actionNotPermitted:
        return "Your role doesn't allow that.";
      case ApiErrorCode.idempotencyKeyReused:
        return "That request was already sent with different details.";
      case ApiErrorCode.offline:
        return "Couldn't reach the server.";
      case ApiErrorCode.timeout:
        return 'The server took too long to respond.';
      default:
        break;
    }
    if (status == null) return 'Something went wrong.';
    if (status == 404) return "That isn't there any more.";
    if (status >= 500) {
      return "The server had a problem. This is on our side, not yours.";
    }
    if (status == 413) return 'That file is too large. The limit is 5 MB.';
    if (status >= 400) return "That didn't work.";
    return 'Something went wrong.';
  }

  @override
  String toString() =>
      'ApiError(${rawCode ?? code.name}${status == null ? '' : ' $status'}'
      '${path == null ? '' : ' $path'}): $message';
}
