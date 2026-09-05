import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../db/database.dart';
import '../error/api_error.dart';
import '../net/api_client.dart';

/// F0-17 / F8-05 — crash reporting.
///
/// Sentry is not usable here: its Android SDK pins a Kotlin language version
/// the project's AGP will not compile, and it has failed to build on every
/// attempt. So crashes go to the app's own backend instead. That is a smaller
/// pipeline than a hosted service, but it has three properties that matter
/// more than features: it always builds, the data never leaves the customer's
/// own infrastructure, and it needs no third-party account to read.
///
/// A report is written to the local database first and sent afterwards. A
/// crash that kills the isolate mid-send would otherwise be the one crash
/// nobody ever hears about.
class CrashReporter {
  CrashReporter(this._db, this._api);

  final AppDatabase _db;
  final ApiClient _api;

  static const _uuid = Uuid();

  /// Set once at startup so every report carries it.
  static String appVersion = 'unknown';
  static String? _tenantId;

  /// Reports written before sign-in carry no tenant; the server files those
  /// against the session it received them on.
  static void setTenant(String? tenantId) => _tenantId = tenantId;

  bool _draining = false;

  /// Installs the handlers. Everything Flutter can catch routes here.
  ///
  /// Must run inside the same zone as `runApp`, which is why bootstrap calls
  /// it rather than main doing it before the binding exists.
  void install() {
    final priorFlutterError = FlutterError.onError;

    FlutterError.onError = (details) {
      // Still print it. Swallowing the console output would make local
      // debugging worse in exchange for nothing.
      priorFlutterError?.call(details);
      unawaited(
        record(
          details.exception,
          details.stack ?? StackTrace.current,
          context: details.context?.toDescription(),
          fatal: false,
        ),
      );
    };

    // Errors that escape the framework entirely — an async gap with no
    // catch, a callback outside a widget. Returning true marks them handled
    // so the process is not killed for something already recorded.
    PlatformDispatcher.instance.onError = (error, stack) {
      unawaited(record(error, stack, fatal: true));
      return true;
    };
  }

  /// Writes a report locally, then tries to send it.
  Future<void> record(
    Object error,
    StackTrace stack, {
    String? context,
    bool fatal = false,
  }) async {
    // An ApiError is a server or a network saying no. It is handled at every
    // call site and shown to the user; recording it as a crash would bury the
    // real ones under a pile of "you were offline".
    if (error is ApiError) return;

    try {
      await _db.recordCrash(
        CrashReportsCompanion.insert(
          id: _uuid.v4(),
          tenantId: Value(_tenantId),
          message: _describe(error),
          stack: _trim(stack.toString()),
          context: Value(context),
          device: _device(),
          fatal: Value(fatal),
          occurredAt: DateTime.now().toUtc(),
        ),
      );
      await _db.trimCrashes();
    } catch (_) {
      // The reporter must never throw. A failure to record a crash cannot be
      // allowed to become a second crash.
      return;
    }

    unawaited(drain());
  }

  /// Sends whatever is queued. Called after every report and once at startup,
  /// which is what gets the fatal ones out — the one that killed the app is
  /// still sitting in the table when it next opens.
  Future<void> drain() async {
    if (_draining) return;
    _draining = true;
    try {
      final rows = await _db.pendingCrashes();
      for (final row in rows) {
        try {
          await _api.post<dynamic>(
            '/client-errors',
            body: {
              'message': row.message,
              'stack': row.stack,
              'context': row.context,
              'device': row.device,
              'fatal': row.fatal,
              'occurred_at': row.occurredAt.toIso8601String(),
              'app_version': appVersion,
            },
          );
          await _db.deleteCrash(row.id);
        } on ApiError catch (e) {
          // 404 means this server has no crash endpoint. Nothing will ever
          // accept these, so drop them rather than retrying forever on every
          // launch.
          if (e.status == 404) {
            await _db.deleteCrash(row.id);
            continue;
          }
          final attempts = row.attempts + 1;
          if (attempts >= 5) {
            await _db.deleteCrash(row.id);
          } else {
            await _db.bumpCrashAttempts(row.id, attempts);
          }
          // Offline, most likely. Stop here and try again next launch rather
          // than hammering a dead connection down the whole queue.
          break;
        }
      }
    } catch (_) {
      // Never throws.
    } finally {
      _draining = false;
    }
  }

  static String _describe(Object error) {
    final s = error.toString().trim();
    return s.isEmpty ? error.runtimeType.toString() : _cap(s, 500);
  }

  /// Stack traces are the bulk of a report and the tail is rarely the useful
  /// part, so this keeps the top.
  static String _trim(String stack) => _cap(stack, 4000);

  static String _cap(String s, int max) =>
      s.length <= max ? s : '${s.substring(0, max)}…';

  static String _device() {
    // Deliberately not device_info_plus: this needs three strings, and the
    // platform already has them without another dependency in the APK.
    final v = Platform.operatingSystemVersion;
    return 'Android ${_cap(v, 120)} · ${Platform.localeName}';
  }
}
