import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/crash/crash_reporter.dart';
import 'core/db/database.dart';
import 'core/net/api_client.dart';
import 'core/outbox/outbox.dart';
import 'core/providers.dart';
import 'core/router.dart';
import 'core/theme/app_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ]);
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(statusBarColor: Colors.transparent),
  );

  // The two async singletons. Built here so no widget ever awaits them.
  final db = AppDatabase();
  final api = await ApiClient.create(baseUrl: kApiBaseUrl);

  // Anything left mid-flight when the process died last time. Replaying is
  // safe — that is what the idempotency key is for.
  await db.recoverInflight();

  // Crash reporting, installed before anything else can throw. Draining here
  // is what gets a fatal crash out: the report that killed the app last time
  // is still in the table when it next opens.
  // Kept in step with pubspec.yaml by hand. If these drift, every report
  // from the field is stamped with the wrong build, which is worse than no
  // version at all — it sends you looking at the wrong code.
  CrashReporter.appVersion = '0.9.6+10';
  final crashes = CrashReporter(db, api);
  crashes.install();
  unawaited(crashes.drain());

  runApp(
    ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(db),
        apiClientProvider.overrideWithValue(api),
        crashReporterProvider.overrideWithValue(crashes),
      ],
      child: const AwajahiApp(),
    ),
  );
}

class AwajahiApp extends ConsumerStatefulWidget {
  const AwajahiApp({super.key});

  @override
  ConsumerState<AwajahiApp> createState() => _AwajahiAppState();
}

class _AwajahiAppState extends ConsumerState<AwajahiApp>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Coming back to the foreground is the most reliable moment to find a
  /// connection you did not have when the screen went dark.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      ref.read(outboxProvider).drain();
    }
  }

  @override
  Widget build(BuildContext context) {
    // Drain on every transition to online. `connectivity_plus` reports the
    // interface rather than reachability, so this is a hint to try, not a
    // promise the request will land — the outbox handles the failure.
    ref.listen(isOnlineProvider, (was, now) {
      if (now == true && was != true) {
        ref.read(outboxProvider).drain();
      }
    });

    return MaterialApp.router(
      title: 'Awajahi',
      debugShowCheckedModeBanner: false,
      routerConfig: ref.watch(routerProvider),

      // Dark is the default and primary; light follows the device.
      theme: buildAppTheme(Brightness.light),
      darkTheme: buildAppTheme(Brightness.dark),
      themeMode: ThemeMode.system,

      // A fleet owner with failing eyesight scales their system font. Let them,
      // but not so far that a trip card collapses.
      builder: (context, child) {
        final scale = MediaQuery.textScalerOf(
          context,
        ).clamp(minScaleFactor: 0.9, maxScaleFactor: 1.35);
        return MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: scale),
          child: child!,
        );
      },
    );
  }
}
