import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../features/auth/auth_controller.dart';
import '../features/auth/screens/force_password_screen.dart';
import '../features/auth/screens/login_screen.dart';
import '../features/auth/screens/otp_verify_screen.dart';
import '../features/auth/screens/splash_screen.dart';
import '../features/challan/screens/challan_list_screen.dart';
import '../features/challan/screens/challan_sync_screen.dart';
import '../features/challan/screens/chassis_engine_screen.dart';
import '../features/compliance/screens/compliance_dashboard_screen.dart';
import '../features/documents/screens/document_detail_screen.dart';
import '../features/documents/screens/document_list_screen.dart';
import '../features/documents/screens/document_upload_screen.dart';
import '../features/compliance/screens/expiring_soon_screen.dart';
import '../features/compliance/screens/lorry_compliance_screen.dart';
import '../features/compliance/screens/reminders_screen.dart';
import '../features/shell/app_shell.dart';
import '../features/shell/phase_stubs.dart';

final _rootKey = GlobalKey<NavigatorState>();

/// The auth state machine owns navigation. No screen calls `go('/login')` on a
/// 401 — the interceptor moves the state, and this redirect follows.
final routerProvider = Provider<GoRouter>((ref) {
  final refresh = ValueNotifier<int>(0);
  ref.listen(authControllerProvider, (_, _) => refresh.value++);
  ref.onDispose(refresh.dispose);

  return GoRouter(
    navigatorKey: _rootKey,
    refreshListenable: refresh,
    initialLocation: '/splash',
    redirect: (context, state) {
      final auth = ref.read(authControllerProvider);
      final loc = state.matchedLocation;

      const splash = '/splash';
      const setPassword = '/set-password';
      final atAuth = loc == '/login' || loc == '/otp';

      return switch (auth) {
        AuthRestoring() => loc == splash ? null : splash,
        AuthSignedOut() => atAuth ? null : '/login',
        // Pinned. There is nowhere else to go until the password is changed:
        // every authorise()-gated route 403s while must_change_password is set.
        AuthMustChangePassword() => loc == setPassword ? null : setPassword,
        AuthSignedIn() =>
          (loc == splash || atAuth || loc == setPassword) ? '/' : null,
      };
    },
    routes: [
      GoRoute(
        path: '/splash',
        builder: (_, _) => const SplashScreen(),
      ),
      GoRoute(
        path: '/login',
        builder: (_, _) => const LoginScreen(),
      ),
      GoRoute(
        path: '/otp',
        builder: (_, state) => OtpVerifyScreen(args: state.extra! as OtpArgs),
      ),
      GoRoute(
        path: '/set-password',
        builder: (_, _) => const ForcePasswordScreen(),
      ),

      // Phases 1 and 2. Pushed over the shell rather than inside a branch:
      // these are drill-downs, and the design shows them without the tab bar.
      //
      // Compliance Reads the same fleet cache as
      // Challans, so it opens instantly and works offline from first launch.
      GoRoute(
        path: '/documents',
        builder: (_, _) => const DocumentListScreen(),
        routes: [
          // Before ':id', or "new" would be read as a document id.
          GoRoute(path: 'new', builder: (_, _) => const DocumentUploadScreen()),
          GoRoute(
            path: ':id',
            builder: (_, state) =>
                DocumentDetailScreen(id: state.pathParameters['id']!),
          ),
        ],
      ),

      GoRoute(
        path: '/compliance',
        builder: (_, _) => const ComplianceDashboardScreen(),
        routes: [
          GoRoute(
            path: 'expiring',
            builder: (_, _) => const ExpiringSoonScreen(),
          ),
          GoRoute(
            path: ':truckNo',
            builder: (_, state) => LorryComplianceScreen(
              truckNo: state.pathParameters['truckNo']!,
            ),
            routes: [
              GoRoute(
                path: 'reminders',
                builder: (_, state) => RemindersScreen(
                  truckNo: state.pathParameters['truckNo']!,
                ),
              ),
            ],
          ),
        ],
      ),

      GoRoute(
        path: '/challans',
        builder: (_, _) => const ChallanListScreen(),
        routes: [
          GoRoute(
            path: 'sync',
            builder: (_, _) => const ChallanSyncScreen(),
          ),
          GoRoute(
            path: 'identity/:truckNo',
            builder: (_, state) => ChassisEngineScreen(
              truckNo: state.pathParameters['truckNo']!,
            ),
          ),
        ],
      ),
      StatefulShellRoute.indexedStack(
        builder: (_, _, shell) => AppShell(navigationShell: shell),
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/',
                builder: (_, _) => const PhaseStub(
                  title: 'Home',
                  phase: 'Phase 3 · Home',
                  delivers:
                      'Fleet and trip KPIs, the money strip, receivables with '
                      'an overdue split, the expiring-documents alert and the '
                      'recent activity feed. Designed on boards 09 and 10.',
                ),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/trips',
                builder: (_, _) => const PhaseStub(
                  title: 'Trips',
                  phase: 'Phase 4 · Trips',
                  delivers:
                      'Paginated trip list with search and status filters, '
                      'trip detail with the six-step timeline, charges, '
                      'payments and expenses tabs, and the one-step status '
                      'move. Designed on boards 11 to 13.',
                ),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/money',
                builder: (_, _) => const PhaseStub(
                  title: 'Money',
                  phase: 'Phase 6 · Money & Reports',
                  delivers:
                      'In, out and net for the period, the category donut, the '
                      'transactions list and the five reports. Designed on '
                      'boards 14 and 15.',
                ),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/more',
                builder: (_, _) => const PhaseStub(
                  title: 'More',
                  phase: 'Phases 1, 2 and 7',
                  delivers:
                      'Challans and Compliance are built. Documents needs '
                      'BE-03 first; share links need BE-06 and BE-07. Then '
                      'Contacts and Fleet.',
                  showDiagnostics: true,
                ),
              ),
            ],
          ),
        ],
      ),
    ],
  );
});
