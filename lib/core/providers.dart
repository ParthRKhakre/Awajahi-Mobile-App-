import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'crash/crash_reporter.dart';
import 'db/database.dart';
import 'net/api_client.dart';

/// Where the API lives. Override at build time:
///
/// ```
/// flutter run --dart-define=AWAJAHI_API=https://staging.awajahi.com/api
/// ```
/// Production, from `frontend/.env.production` (`VITE_API_URL`). Routes are
/// mounted at `/api` in `backend/server.js:109`.
///
/// For a local backend on the same machine, `10.0.2.2` is the emulator's route
/// to the host: `--dart-define=AWAJAHI_API=http://10.0.2.2:3001/api`.
const kApiBaseUrl = String.fromEnvironment(
  'AWAJAHI_API',
  defaultValue: 'https://api.awajahi.com/api',
);

/// Overridden in [bootstrap] once the async singletons exist, so no widget
/// ever has to await them.
final databaseProvider = Provider<AppDatabase>(
  (_) => throw StateError('databaseProvider not initialised'),
);

final apiClientProvider = Provider<ApiClient>(
  (_) => throw StateError('apiClientProvider not initialised'),
);

final crashReporterProvider = Provider<CrashReporter>(
  (_) => throw StateError('crashReporterProvider not initialised'),
);

/// F0-16 — online/offline. Drives the offline chip and kicks the outbox drain.
///
/// `connectivity_plus` reports the *interface*, not reachability: a lorry
/// parked under a flyover has a 4G interface and no route to anything. So this
/// is treated as a hint for when to *try*, never as proof a request will work.
final connectivityProvider = StreamProvider<bool>((ref) async* {
  final c = Connectivity();
  bool online(List<ConnectivityResult> r) =>
      r.isNotEmpty && !r.every((e) => e == ConnectivityResult.none);

  yield online(await c.checkConnectivity());
  yield* c.onConnectivityChanged.map(online);
});

final isOnlineProvider = Provider<bool>(
  (ref) => ref.watch(connectivityProvider).value ?? true,
);
