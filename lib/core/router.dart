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
import '../features/documents/models/document.dart';
import '../features/documents/screens/document_detail_screen.dart';
import '../features/documents/screens/document_folder_screen.dart';
import '../features/documents/screens/document_list_screen.dart';
import '../features/documents/screens/document_upload_screen.dart';
import '../features/compliance/screens/expiring_soon_screen.dart';
import '../features/compliance/screens/lorry_compliance_screen.dart';
import '../features/compliance/screens/reminders_screen.dart';
import '../features/capture/screens/add_expense_screen.dart';
import '../features/capture/screens/record_payment_screen.dart';
import '../features/contacts/models/contact.dart';
import '../features/contacts/screens/contacts_screen.dart';
import '../features/home/screens/home_screen.dart';
import '../features/money/screens/money_screen.dart';
import '../features/money/screens/reports_screen.dart';
import '../features/money/screens/transactions_screen.dart';
import '../features/trips/screens/trip_create_screen.dart';
import '../features/trips/screens/trip_detail_screen.dart';
import '../features/trips/screens/trip_list_screen.dart';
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
      GoRoute(path: '/splash', builder: (_, _) => const SplashScreen()),
      GoRoute(path: '/login', builder: (_, _) => const LoginScreen()),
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
      // Capture. These sit outside the tab shell so the sheet's targets open
      // full-screen over whatever tab the FAB was tapped from.
      GoRoute(
        path: '/capture/expense',
        builder: (_, _) => const AddExpenseScreen(),
      ),
      GoRoute(
        path: '/capture/payment',
        builder: (_, _) => const RecordPaymentScreen(),
      ),

      // `?kind=lorries` lets Home's Fleet card land on the right list rather
      // than on Customers with a tab to find.
      GoRoute(
        path: '/contacts',
        builder: (_, state) => ContactsScreen(
          initial: ContactKind.fromKey(state.uri.queryParameters['kind']),
        ),
      ),

      GoRoute(
        path: '/documents',
        builder: (_, _) => const DocumentListScreen(),
        routes: [
          // Before ':id', or "new" would be read as a document id.
          GoRoute(path: 'new', builder: (_, _) => const DocumentUploadScreen()),
          // Likewise 'folder'. The owner id is a plate more often than not,
          // so it is a path segment of its own rather than part of a key.
          GoRoute(
            path: 'folder/:owner/:ownerId',
            builder: (_, state) => DocumentFolderScreen(
              ownerType: DocOwner.values.firstWhere(
                (o) => o.name == state.pathParameters['owner'],
                orElse: () => DocOwner.other,
              ),
              ownerId: state.pathParameters['ownerId']!,
            ),
          ),
          GoRoute(
            path: ':id',
            builder: (_, state) =>
                DocumentDetailScreen(id: state.pathParameters['id']!),
          ),
        ],
      ),

      GoRoute(
        path: '/challans',
        builder: (_, _) => const ChallanListScreen(),
        routes: [
          GoRoute(path: 'sync', builder: (_, _) => const ChallanSyncScreen()),
          GoRoute(
            path: 'identity/:truckNo',
            builder: (_, state) =>
                ChassisEngineScreen(truckNo: state.pathParameters['truckNo']!),
          ),
        ],
      ),
      // Branch order must match `kTabs` in features/shell/app_shell.dart —
      // the bar calls goBranch() with the index into that list.
      StatefulShellRoute.indexedStack(
        builder: (_, _, shell) => AppShell(navigationShell: shell),
        branches: [
          StatefulShellBranch(
            routes: [GoRoute(path: '/', builder: (_, _) => const HomeScreen())],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/trips',
                builder: (_, _) => const TripListScreen(),
                routes: [
                  GoRoute(
                    path: 'new',
                    builder: (_, _) => const TripCreateScreen(),
                  ),
                  GoRoute(
                    path: ':id',
                    builder: (_, s) =>
                        TripDetailScreen(id: s.pathParameters['id']!),
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/money',
                builder: (_, _) => const MoneyScreen(),
                routes: [
                  GoRoute(
                    path: 'transactions',
                    builder: (_, _) => const TransactionsScreen(),
                  ),
                  GoRoute(
                    path: 'reports',
                    builder: (_, _) => const ReportsListScreen(),
                    routes: [
                      GoRoute(
                        path: ':key',
                        builder: (_, s) =>
                            ReportScreen(reportKey: s.pathParameters['key']!),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
          // Compliance moved inside the shell when it gained a tab. Its
          // drill-downs stay nested, so a lorry opens *within* the tab and
          // the bar does not vanish underneath the user.
          StatefulShellBranch(
            routes: [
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
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/more',
                builder: (_, _) => const PhaseStub(
                  title: 'More',
                  phase: 'Everything so far',
                  delivers:
                      'Profile, company and team settings are still to come. '
                      'Everything you have today is below.',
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
