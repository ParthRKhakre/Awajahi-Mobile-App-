import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/crash/crash_reporter.dart';
import 'core/db/database.dart';
import 'core/net/api_client.dart';
import 'core/outbox/outbox.dart';
import 'core/providers.dart';
import 'core/refresh.dart';
import 'core/router.dart';
import 'core/theme/app_theme.dart';
import 'features/share/share_intake.dart';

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
  CrashReporter.appVersion = '0.15.0+30';
  final crashes = CrashReporter(db, api);
  crashes.install();
  unawaited(crashes.drain());

  // The outbox is built here rather than by its provider, so the container
  // can wire its "a write landed" signal to the revalidation notifier below.
  final outbox = Outbox(db, api);

  runApp(
    ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(db),
        apiClientProvider.overrideWithValue(api),
        crashReporterProvider.overrideWithValue(crashes),
        outboxProvider.overrideWithValue(outbox),
      ],
      child: _WireOutbox(outbox: outbox, child: const AwajahiApp()),
    ),
  );
}

/// Connects the outbox's completion callback to the revalidation signal.
///
/// A widget rather than a line in `main` because the callback needs a `Ref`,
/// and the container does not exist until [ProviderScope] builds.
class _WireOutbox extends ConsumerStatefulWidget {
  const _WireOutbox({required this.outbox, required this.child});

  final Outbox outbox;
  final Widget child;

  @override
  ConsumerState<_WireOutbox> createState() => _WireOutboxState();
}

class _WireOutboxState extends ConsumerState<_WireOutbox> {
  @override
  void initState() {
    super.initState();
    widget.outbox.onSent = () {
      if (mounted) ref.read(revalidateProvider.notifier).pingAfterWrite();
    };
  }

  @override
  void dispose() {
    widget.outbox.onSent = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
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
  /// connection you did not have when the screen went dark — and the moment
  /// what is on screen is most likely to be out of date. The phone may have
  /// been in a pocket for six hours; a trip could have been advanced on the
  /// web, or by someone else on the team, the whole time.
  ///
  /// Draining and revalidating are separate concerns: one pushes what this
  /// device owes the server, the other pulls what the server has that this
  /// device does not.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      ref.read(outboxProvider).drain();
      ref.read(revalidateProvider.notifier).ping();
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
          child: ShareIntakeHost(child: child!),
        );
      },
    );
  }
}
