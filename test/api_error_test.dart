import 'dart:io';

import 'package:awajahi/core/error/api_error.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

/// Regression cover for the bug the preview harness found: `ApiClient._send`
/// let a raw `DioException` escape on a refused connection.
///
/// `validateStatus: (_) => true` stops Dio throwing on a *status code*, not on
/// a *transport failure*. Every controller catches `on ApiError`, so one
/// escaping DioException turned "the lorry is in a dead zone" into an
/// unhandled exception and no offline state at all — which broke the offline
/// promise the whole app is built on.

RequestOptions _req([String path = '/trucks']) => RequestOptions(path: path);

void main() {
  group('transport failures become offline, not crashes', () {
    test('a refused connection', () {
      final e = ApiError.from(
        DioException(
          requestOptions: _req(),
          type: DioExceptionType.connectionError,
          error: const SocketException('Connection refused'),
        ),
      );
      expect(e.code, ApiErrorCode.offline);
      expect(e.isTransport, isTrue);
      expect(e.message, "Couldn't reach the server.");
    });

    test('a bare SocketException', () {
      final e = ApiError.from(const SocketException('No route to host'));
      expect(e.code, ApiErrorCode.offline);
      expect(e.isTransport, isTrue);
    });

    test('all three timeout flavours', () {
      for (final type in [
        DioExceptionType.connectionTimeout,
        DioExceptionType.sendTimeout,
        DioExceptionType.receiveTimeout,
      ]) {
        final e = ApiError.from(
          DioException(requestOptions: _req(), type: type),
        );
        expect(e.code, ApiErrorCode.timeout, reason: type.name);
        expect(e.isTransport, isTrue, reason: type.name);
      }
    });

    test('a transport failure is never mistaken for a fatal auth error', () {
      // Otherwise a dead zone would log the user out.
      final e = ApiError.from(
        DioException(
          requestOptions: _req(),
          type: DioExceptionType.connectionError,
          error: const SocketException('down'),
        ),
      );
      expect(e.isFatalAuth, isFalse);
    });

    test('an unrecognised object still yields an ApiError, never a throw', () {
      final e = ApiError.from(Exception('something odd'));
      expect(e, isA<ApiError>());
      expect(e.code, ApiErrorCode.unknown);
    });
  });

  group('server envelopes decode by shape, not by key name', () {
    test('shape 1 — {error, code}', () {
      final e = ApiError.fromResponse({
        'success': false,
        'error': 'Invalid credentials',
        'code': 'INVALID_CREDENTIALS',
      }, status: 401);
      expect(e.rawCode, 'INVALID_CREDENTIALS');
      expect(e.message, 'Invalid credentials');
    });

    test('shape 2 — {message} only', () {
      final e = ApiError.fromResponse({
        'success': false,
        'message': 'Trip is locked',
      }, status: 409);
      expect(e.message, 'Trip is locked');
    });

    test('shape 3 — `error` holds prose', () {
      final e = ApiError.fromResponse({
        'success': false,
        'error': 'Truck not found',
        'details': 'x',
      }, status: 404);
      expect(e.message, 'Truck not found');
      expect(e.rawCode, isNull, reason: 'prose must not be read as a code');
    });

    test('shape 4 — {error_code}', () {
      final e = ApiError.fromResponse({
        'success': false,
        'error': 'Bad file',
        'error_code': 'UNSUPPORTED_TYPE',
      }, status: 400);
      expect(e.rawCode, 'UNSUPPORTED_TYPE');
      expect(e.message, 'Bad file');
    });

    test('shape 5 — `error` holds the CODE and `message` the prose', () {
      // driverRoutes does this. The naive "error ?? message" rule would show
      // the user a bare machine code.
      final e = ApiError.fromResponse({
        'success': false,
        'error': 'DRIVER_HAS_ACTIVE_TRIP',
        'message': 'That driver is on a trip.',
      }, status: 409);
      expect(e.rawCode, 'DRIVER_HAS_ACTIVE_TRIP');
      expect(e.message, 'That driver is on a trip.');
      expect(e.message, isNot(contains('_')));
    });

    test('named codes are recognised', () {
      expect(
        ApiError.fromResponse({
          'code': 'PASSWORD_CHANGE_REQUIRED',
        }, status: 403).code,
        ApiErrorCode.passwordChangeRequired,
      );
      expect(
        ApiError.fromResponse({
          'code': 'IDEMPOTENCY_KEY_REUSED',
        }, status: 422).code,
        ApiErrorCode.idempotencyKeyReused,
      );
      expect(
        ApiError.fromResponse({
          'code': 'REFRESH_TOKEN_REUSE',
        }, status: 401).isFatalAuth,
        isTrue,
      );
    });

    test('an empty body still produces something showable', () {
      final e = ApiError.fromResponse(null, status: 500);
      expect(e.message.isNotEmpty, isTrue);
      expect(e.message, isNot(contains('null')));
    });
  });
}
