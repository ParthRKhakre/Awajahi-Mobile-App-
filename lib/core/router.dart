import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../features/auth/auth_controller.dart';
import '../features/auth/session.dart';
import '../features/auth/screens/force_password_screen.dart';
import '../features/auth/screens/login_screen.dart';
import '../features/auth/screens/register_screen.dart';
import '../features/auth/screens/otp_verify_screen.dart';
import '../features/auth/screens/splash_screen.dart';
import '../features/challan/screens/challan_list_screen.dart';
import '../features/challan/screens/challan_sync_screen.dart';
import '../features/challan/screens/chassis_engine_screen.dart';
import '../features/compliance/compliance_share_controller.dart';
import '../features/compliance/screens/compliance_dashboard_screen.dart';
import '../features/compliance/screens/share_compliance_screen.dart';
import '../features/documents/models/document.dart';
import '../features/documents/screens/document_detail_screen.dart';
import '../features/documents/screens/document_folder_screen.dart';
import '../features/documents/screens/document_list_screen.dart';
import '../features/documents/screens/document_upload_screen.dart';
import '../features/documents/screens/quick_upload_screen.dart';
import '../features/compliance/screens/expiring_soon_screen.dart';
import '../features/compliance/screens/lorry_compliance_screen.dart';
import '../features/compliance/screens/reminders_screen.dart';
import '../features/capture/models/expense_draft.dart';
import '../features/capture/screens/add_expense_screen.dart';
import '../features/capture/screens/record_payment_screen.dart';
import '../features/capture/screens/transfer_screen.dart';
import '../features/contacts/models/contact.dart';
import '../features/contacts/screens/contact_detail_screen.dart';
import '../features/contacts/screens/contact_form_screen.dart';
import '../features/contacts/screens/contacts_screen.dart';
import '../features/contacts/screens/lorry_detail_screen.dart';
import '../features/home/screens/home_screen.dart';
import '../features/inventory/screens/audit_detail_screen.dart';
import '../features/inventory/screens/audit_form_screen.dart';
import '../features/inventory/screens/handover_detail_screen.dart';
import '../features/inventory/screens/handover_form_screen.dart';
import '../features/inventory/screens/inventory_screen.dart';
import '../features/khata/screens/add_entry_screen.dart';
import '../features/khata/screens/add_shop_screen.dart';
import '../features/khata/screens/shop_ledger_screen.dart';
import '../features/khata/screens/shop_list_screen.dart';
import '../features/money/screens/money_screen.dart';
import '../features/munshi/munshi_controller.dart';
import '../features/munshi/screens/munshi_screen.dart';
import '../features/money/models/books.dart';
import '../features/money/screens/ai_inbox_screen.dart';
import '../features/money/screens/approvals_screen.dart';
import '../features/money/screens/statement_import_screen.dart';
import '../features/money/screens/bills_screen.dart';
import '../features/money/screens/invoices_screen.dart';
import '../features/money/screens/reports_screen.dart';
import '../features/money/screens/statement_screen.dart';
import '../features/money/screens/transactions_screen.dart';
import '../features/trips/screens/bilty_list_screen.dart';
import '../features/trips/screens/bulk_trips_screen.dart';
import '../features/trips/screens/trip_create_screen.dart';
import '../features/trips/screens/trip_detail_screen.dart';
import '../features/trips/screens/trip_list_screen.dart';
import '../features/shell/app_shell.dart';
import '../features/capture/screens/split_expense_screen.dart';
import '../features/company/screens/company_settings_screen.dart';
import '../features/money/screens/bank_accounts_screen.dart';
import '../features/home/screens/activity_log_screen.dart';
import '../features/tools/tools_screen.dart';
import '../features/team/screens/invite_member_screen.dart';
import '../features/team/screens/team_screen.dart';
import '../features/driver/driver_home_screen.dart';
import '../features/share/share_intake.dart';
import '../features/shell/phase_stubs.dart';
import '../ui/widgets/states.dart';
import 'theme/app_theme.dart';

final _rootKey = GlobalKey<NavigatorState>();

const _splash = '/splash';
const _login = '/login';
const _otp = '/otp';
const _setPassword = '/set-password';
const _register = '/register';

/// Where a signed-in session belongs, or null to leave it where it is.
///
/// Public so `route_guard_test` can pin it without standing up a GoRouter.
///
/// Two jobs. The first is the one Phase 1 added: the four screens above are
/// doors, not places, so a session that has finished with them goes to the
/// first tab its role can open rather than to a hard `'/'`.
///
/// The second is what a tenant switch exposed. `switchTenant` swaps the whole
/// permission map and the switcher simply pops its sheet, so an owner in one
/// company who switches into a company where they drive was left standing on a
/// Home they could no longer read, with no tab selected — Phase 1's bug
/// through a different door. Asking whether the current branch is still open
/// to this role catches that, and catches a deep link into a hidden tab on the
/// way past.
String? signedInRedirect(SessionAccess access, String loc) {
  if (loc == _splash ||
      loc == _login ||
      loc == _otp ||
      loc == _register ||
      loc == _setPassword) {
    return landingPath(access);
  }
  // A driver who lands on the empty Home (a stale back stack, a tenant
  // switch) goes to the driver home instead.
  if (access.isDriver && loc == '/') return landingPath(access);
  final tab = tabFor(loc);
  if (tab != null && !tab.visibleTo(access)) return landingPath(access);
  return null;
}

/// A route the tab bar cannot hide.
///
/// Every drill-down below is reached from a control that is already gated, and
/// an absent control is not a closed route. These arrive directly: a deep
/// link, a notification, a back stack that outlived a tenant switch, or a
/// `push` from a screen whose permissions changed underneath it.
///
/// Shown rather than redirected. A redirect from a link somebody sent you
/// looks like the app losing its place; [DeniedState] says which of the two
/// things happened, and Back still works.
///
/// [allow] is a predicate rather than a resource list because the actions
/// differ: opening the document library is a read, and opening the upload
/// screen is a create.
class _Guard extends ConsumerWidget {
  const _Guard({required this.allow, required this.what, required this.child});

  final bool Function(SessionAccess) allow;

  /// What is being opened, lower case, for the sentence in [DeniedState].
  final String what;

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (allow(ref.watch(accessProvider))) return child;
    return Scaffold(
      backgroundColor: context.colors.bg,
      appBar: AppBar(),
      body: DeniedState(what: what),
    );
  }
}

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

      final atAuth = loc == _login || loc == _otp || loc == _register;

      return switch (auth) {
        AuthRestoring() => loc == _splash ? null : _splash,
        AuthSignedOut() => atAuth ? null : _login,
        // Pinned. There is nowhere else to go until the password is changed:
        // every authorise()-gated route 403s while must_change_password is set.
        AuthMustChangePassword() => loc == _setPassword ? null : _setPassword,
        AuthSignedIn() => signedInRedirect(ref.read(accessProvider), loc),
      };
    },
    routes: [
      GoRoute(path: '/splash', builder: (_, _) => const SplashScreen()),
      GoRoute(path: '/login', builder: (_, _) => const LoginScreen()),
      // F-145. A new transporter's account and company.
      GoRoute(path: '/register', builder: (_, _) => const RegisterScreen()),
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
      // F-143. One bill shared across lorries, trips or heads; queued like an
      // expense, so the same grant.
      GoRoute(
        path: '/capture/split',
        builder: (_, _) => _Guard(
          allow: (a) => a.can(Res.expenses, Act.create),
          what: 'recording expenses',
          child: const SplitExpenseScreen(),
        ),
      ),
      GoRoute(
        path: '/capture/expense',
        builder: (_, s) => _Guard(
          allow: (a) => a.can(Res.expenses, Act.create),
          what: 'recording expenses',
          // A bill read by Quick Upload arrives as a ready draft.
          child: s.extra is ExpenseStart
              ? AddExpenseScreen(
                  initial: (s.extra! as ExpenseStart).draft,
                  cameraFirst: true,
                )
              : AddExpenseScreen(
                  initial: s.extra is ExpenseDraft
                      ? s.extra! as ExpenseDraft
                      : null,
                ),
        ),
      ),
      // Drivers first: where a driver's login lands. Outside the tab shell so
      // he sees one screen built for him, not the owner's tabs.
      GoRoute(
        path: '/driver',
        builder: (_, _) => _Guard(
          allow: (a) => a.isDriver,
          what: 'the driver home',
          child: const DriverHomeScreen(),
        ),
      ),
      // Mobile sheet #27 / #28. Opened by ShareIntakeHost with the files
      // another app shared; each choice re-checks its own grant.
      GoRoute(
        path: '/share',
        builder: (_, s) => ShareTargetScreen(
          files: s.extra is List<SharedFile>
              ? s.extra! as List<SharedFile>
              : const [],
        ),
      ),
      GoRoute(
        path: '/capture/payment',
        builder: (_, _) => _Guard(
          allow: (a) => a.can(Res.partyPayments, Act.create),
          what: 'recording payments',
          child: const RecordPaymentScreen(),
        ),
      ),
      GoRoute(
        path: '/capture/transfer',
        builder: (_, _) => _Guard(
          // Both legs are expenses, and the screen lists the company's bank
          // accounts — which the server hands to anyone who asks.
          allow: (a) => a.can(Res.expenses, Act.create) && a.canSeeBankDetails,
          what: 'moving money between accounts',
          child: const TransferScreen(),
        ),
      ),

      // F-135. Reached from More. The screen adds its own check on top of
      // this one — see CompanyAccess for why a grant alone is not enough.
      GoRoute(
        path: '/company',
        builder: (_, _) => _Guard(
          allow: (a) => a.canRead(Res.companySettings),
          what: 'company settings',
          child: const CompanySettingsScreen(),
        ),
      ),

      // F-155. The toll route needs tools:read on the server; the fuel
      // price does not, but the screen is one tool.
      GoRoute(
        path: '/tools',
        builder: (_, _) => _Guard(
          allow: (a) => a.canRead(Res.tools),
          what: 'tools',
          child: const ToolsScreen(),
        ),
      ),

      // F-153. Home → Recent activity → See all. The same gate as the
      // server's route.
      GoRoute(
        path: '/activity',
        builder: (_, _) => _Guard(
          allow: (a) => a.canRead(Res.dashboard),
          what: 'the activity log',
          child: const ActivityLogScreen(),
        ),
      ),

      // F-146. Reading needs what the transaction panel needs; the screen
      // hides the writes from roles without canManageBankAccounts.
      GoRoute(
        path: '/bank-accounts',
        builder: (_, _) => _Guard(
          allow: (a) => a.canSeeBankDetails,
          what: 'bank accounts',
          child: const BankAccountsScreen(),
        ),
      ),

      // Phase 10. Pushed over the shell like the other drill-downs — it is
      // reached from More, and the bar stops at four.
      GoRoute(
        path: '/team',
        builder: (_, _) => _Guard(
          allow: (a) => a.canRead(Res.users),
          what: 'the team list',
          child: const TeamScreen(),
        ),
        routes: [
          // Both, not either: `users:create` adds the person and `roles:read`
          // names the role they are added as. The form cannot be filled in
          // without the second.
          GoRoute(
            path: 'invite',
            builder: (_, _) => _Guard(
              allow: (a) =>
                  a.can(Res.users, Act.create) && a.canRead(Res.roles),
              what: 'inviting people',
              child: const InviteMemberScreen(),
            ),
          ),
        ],
      ),

      // Phase 11. Reached from More, like Team, and pushed over the shell for
      // the same reason: the bar stops at four.
      //
      // The drill-downs are gated separately from the register because the
      // grants are. `inventory:read` opens the list and a past check;
      // `inventory:create` is what starting a new one takes, and a role that
      // holds read alone reaches the form only by deep link.
      GoRoute(
        path: '/inventory',
        builder: (_, _) => _Guard(
          allow: (a) => a.canRead(Res.inventory),
          what: 'the inventory register',
          child: const InventoryScreen(),
        ),
        routes: [
          GoRoute(
            path: 'check/:truckId',
            builder: (_, s) => _Guard(
              allow: (a) => a.can(Res.inventory, Act.create),
              what: 'taking inventory checks',
              child: AuditFormScreen(truckId: s.pathParameters['truckId']!),
            ),
          ),
          GoRoute(
            path: 'audit/:auditId',
            builder: (_, s) => _Guard(
              allow: (a) => a.canRead(Res.inventory),
              what: 'inventory checks',
              child: AuditDetailScreen(auditId: s.pathParameters['auditId']!),
            ),
          ),
          // Three segments, so it can never be mistaken for the two-segment
          // detail route below it whatever order they are declared in.
          GoRoute(
            path: 'handover/new/:truckId',
            builder: (_, s) => _Guard(
              allow: (a) => a.can(Res.inventory, Act.create),
              what: 'recording handovers',
              child: HandoverFormScreen(truckId: s.pathParameters['truckId']!),
            ),
          ),
          GoRoute(
            path: 'handover/:handoverId',
            builder: (_, s) => _Guard(
              allow: (a) => a.canRead(Res.inventory),
              what: 'handovers',
              child: HandoverDetailScreen(
                handoverId: s.pathParameters['handoverId']!,
              ),
            ),
          ),
        ],
      ),

      // Phase 13. `canUseMunshi` is the only gate there is — the route has
      // `authenticate` and no `authorise`, and its prompt carries per-trip
      // freight, hire cost and net profit for the whole company.
      GoRoute(
        path: '/munshi',
        builder: (_, _) => _Guard(
          allow: canUseMunshi,
          what: 'Munshi',
          child: const MunshiScreen(),
        ),
      ),

      // Phase 12. Reached from More, pushed over the shell like Team and
      // Inventory.
      //
      // `/khata/new` is declared before `/khata/:shopId` so the literal wins:
      // go_router matches in declaration order, and a `new` shop id is not a
      // thing but a route that swallowed it would be.
      GoRoute(
        path: '/khata',
        builder: (_, _) => _Guard(
          allow: (a) => a.canRead(Res.shopKhata),
          what: 'shop accounts',
          child: const ShopListScreen(),
        ),
        routes: [
          GoRoute(
            path: 'new',
            builder: (_, _) => _Guard(
              allow: (a) => a.can(Res.shopKhata, Act.create),
              what: 'adding shops',
              child: const AddShopScreen(),
            ),
          ),
          GoRoute(
            path: ':shopId',
            builder: (_, s) => _Guard(
              allow: (a) => a.canRead(Res.shopKhata),
              what: 'shop accounts',
              child: ShopLedgerScreen(shopId: s.pathParameters['shopId']!),
            ),
            routes: [
              GoRoute(
                path: 'entry',
                builder: (_, s) => _Guard(
                  allow: (a) => a.can(Res.shopKhata, Act.create),
                  what: 'recording shop entries',
                  child: AddEntryScreen(shopId: s.pathParameters['shopId']!),
                ),
              ),
            ],
          ),
        ],
      ),

      // `?kind=lorries` lets Home's Fleet card land on the right list rather
      // than on Customers with a tab to find.
      GoRoute(
        path: '/contacts',
        // Four lists behind one screen, each its own resource. Any one of
        // them is enough to open it; which chips appear is Phase 6.
        builder: (_, state) => _Guard(
          allow: (a) =>
              a.canRead(Res.parties) ||
              a.canRead(Res.suppliers) ||
              a.canRead(Res.drivers) ||
              a.canRead(Res.trucks),
          what: 'the contact book',
          child: ContactsScreen(
            initial: ContactKind.fromKey(state.uri.queryParameters['kind']),
          ),
        ),
        routes: [
          // `new/<kind>` before `<kind>/<id>`, or "new" reads as a kind.
          GoRoute(
            path: 'new/:kind',
            builder: (_, s) {
              final kind = ContactKind.fromKey(s.pathParameters['kind']);
              return _Guard(
                allow: (a) => a.can(kind.resource, Act.create),
                what: 'adding ${kind.label.toLowerCase()}',
                child: ContactFormScreen(kind: kind),
              );
            },
          ),
          GoRoute(
            path: ':kind/:id',
            builder: (_, s) {
              final kind = ContactKind.fromKey(s.pathParameters['kind']);
              final id = s.pathParameters['id']!;
              return _Guard(
                allow: (a) => a.canRead(kind.resource),
                what: kind.label.toLowerCase(),
                child: kind == ContactKind.lorries
                    ? LorryDetailScreen(truckNo: id)
                    : ContactDetailScreen(kind: kind, id: id),
              );
            },
            routes: [
              // The record rides in `extra` from the screen that opened the
              // form. A cold deep link has none, so it lands on the record
              // instead of an empty form that would save blanks over it.
              GoRoute(
                path: 'edit',
                builder: (_, s) {
                  final kind = ContactKind.fromKey(s.pathParameters['kind']);
                  final id = s.pathParameters['id']!;
                  final existing = s.extra is Contact
                      ? s.extra as Contact
                      : null;
                  return _Guard(
                    allow: (a) => a.can(kind.resource, Act.update),
                    what: 'editing ${kind.label.toLowerCase()}',
                    child: existing == null
                        ? (kind == ContactKind.lorries
                              ? LorryDetailScreen(truckNo: id)
                              : ContactDetailScreen(kind: kind, id: id))
                        : ContactFormScreen(kind: kind, existing: existing),
                  );
                },
              ),
            ],
          ),
        ],
      ),

      // `/statement/<party|supplier|driver|truck>/<id>?name=` — gated as the
      // server gates /ledgers, on reports:read.
      GoRoute(
        path: '/statement/:of/:id',
        builder: (_, s) {
          final of = StatementOf.values.firstWhere(
            (o) => o.wire == s.pathParameters['of'],
            orElse: () => StatementOf.party,
          );
          return _Guard(
            allow: (a) => a.canRead(Res.reports),
            what: 'statements',
            child: StatementScreen(
              of: of,
              id: s.pathParameters['id']!,
              name: s.uri.queryParameters['name'] ?? '',
            ),
          );
        },
      ),

      GoRoute(
        path: '/documents',
        builder: (_, _) => _Guard(
          allow: (a) => a.canRead(Res.documents),
          what: 'the document library',
          child: const DocumentListScreen(),
        ),
        routes: [
          // Before ':id', or "new" would be read as a document id.
          GoRoute(
            path: 'new',
            builder: (_, s) => _Guard(
              allow: (a) => a.can(Res.documents, Act.create),
              what: 'uploading documents',
              // A file shared from another app arrives already attached.
              child: DocumentUploadScreen(
                initialFile: s.extra is SharedFile
                    ? s.extra! as SharedFile
                    : null,
              ),
            ),
          ),
          GoRoute(
            path: 'quick',
            builder: (_, s) => _Guard(
              allow: (a) => a.can(Res.documents, Act.create),
              what: 'uploading documents',
              child: s.extra is List<SharedFile>
                  ? QuickUploadSeed(
                      files: s.extra! as List<SharedFile>,
                      child: const QuickUploadScreen(),
                    )
                  : const QuickUploadScreen(),
            ),
          ),
          // Likewise 'folder'. The owner id is a plate more often than not,
          // so it is a path segment of its own rather than part of a key.
          GoRoute(
            path: 'folder/:owner/:ownerId',
            builder: (_, state) => _Guard(
              allow: (a) => a.canRead(Res.documents),
              what: 'the document library',
              child: DocumentFolderScreen(
                ownerType: DocOwner.values.firstWhere(
                  (o) => o.name == state.pathParameters['owner'],
                  orElse: () => DocOwner.other,
                ),
                ownerId: state.pathParameters['ownerId']!,
              ),
            ),
          ),
          GoRoute(
            path: ':id',
            builder: (_, state) => _Guard(
              allow: (a) => a.canRead(Res.documents),
              what: 'the document library',
              child: DocumentDetailScreen(id: state.pathParameters['id']!),
            ),
          ),
        ],
      ),

      // Pushed over the shell rather than given a tab. The bar stops at four;
      // Compliance and Challans are reached from cards on Home, which have
      // room to show their own state before you open them.
      GoRoute(
        path: '/compliance',
        // Compliance is decoded locally from the fleet payload — six expiry
        // dates per lorry off `GET /trucks` — so `trucks:read` is the honest
        // gate, the same one Home's tile carries and the same one the backend
        // enforces on the route underneath.
        builder: (_, _) => _Guard(
          allow: (a) => a.canRead(Res.trucks),
          what: 'compliance',
          child: const ComplianceDashboardScreen(),
        ),
        routes: [
          GoRoute(
            path: 'expiring',
            builder: (_, _) => _Guard(
              allow: (a) => a.canRead(Res.trucks),
              what: 'compliance',
              child: const ExpiringSoonScreen(),
            ),
          ),
          GoRoute(
            path: ':truckNo',
            builder: (_, state) => _Guard(
              allow: (a) => a.canRead(Res.trucks),
              what: 'compliance',
              child: LorryComplianceScreen(
                truckNo: state.pathParameters['truckNo']!,
              ),
            ),
            routes: [
              GoRoute(
                path: 'reminders',
                builder: (_, state) => _Guard(
                  allow: (a) => a.can(Res.trucks, Act.update),
                  what: 'compliance reminders',
                  child: RemindersScreen(
                    truckNo: state.pathParameters['truckNo']!,
                  ),
                ),
              ),
              // The one route in the app whose product is a URL that needs no
              // login. `canShareCompliance` is the whole gate — the server
              // puts `authenticate` on the mint endpoint and no `authorise`
              // at all — so it is spelled once, there, and used both by the
              // control and by this guard.
              GoRoute(
                path: 'share',
                builder: (_, state) => _Guard(
                  allow: canShareCompliance,
                  what: 'sharing a lorry papers',
                  child: ShareComplianceScreen(
                    truckNo: state.pathParameters['truckNo']!,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),

      GoRoute(
        path: '/challans',
        // Both resources, and not belt-and-braces: the list is built from the
        // fleet cache (`trucks`) and each lookup is `GET
        // /compliance/challan/:truckNo` (`compliance`). A role holding one
        // would get a list it could not fill or lookups it had no lorries for.
        builder: (_, _) => _Guard(
          allow: (a) => a.canRead(Res.trucks) && a.canRead(Res.compliance),
          what: 'challans',
          child: const ChallanListScreen(),
        ),
        routes: [
          GoRoute(
            path: 'sync',
            builder: (_, _) => _Guard(
              allow: (a) => a.canRead(Res.trucks) && a.canRead(Res.compliance),
              what: 'challans',
              child: const ChallanSyncScreen(),
            ),
          ),
          GoRoute(
            path: 'identity/:truckNo',
            builder: (_, state) => _Guard(
              allow: (a) => a.can(Res.trucks, Act.update),
              what: 'lorry identity details',
              child: ChassisEngineScreen(
                truckNo: state.pathParameters['truckNo']!,
              ),
            ),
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
                  // Inside the Trips branch, so the tab check above only
                  // asks whether the role may *read* trips. The list already
                  // hides its create button; this is the same answer for the
                  // link to the form.
                  GoRoute(
                    path: 'new',
                    builder: (_, _) => _Guard(
                      allow: (a) => a.can(Res.trips, Act.create),
                      what: 'creating trips',
                      child: const TripCreateScreen(),
                    ),
                  ),
                  // Before ':id', or "bilties" is read as a trip id. Inside
                  // the Trips branch, so trips:read already holds.
                  GoRoute(
                    path: 'bilties',
                    builder: (_, _) => const BiltyListScreen(),
                  ),
                  // F-159. Also before ':id'.
                  GoRoute(
                    path: 'upload',
                    builder: (_, _) => _Guard(
                      allow: (a) => a.can(Res.trips, Act.create),
                      what: 'uploading trips',
                      child: const BulkTripsScreen(),
                    ),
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
                    path: 'invoices',
                    builder: (_, _) => _Guard(
                      allow: (a) => a.canRead(Res.invoices),
                      what: 'invoices',
                      child: const InvoicesScreen(),
                    ),
                  ),
                  GoRoute(
                    path: 'bills',
                    builder: (_, _) => _Guard(
                      allow: (a) => a.canRead(Res.invoices),
                      what: 'vendor bills',
                      child: const BillsScreen(),
                    ),
                  ),
                  // Deciding an item creates or reverses an expense, so the
                  // gate is expenses:update, as on the server (awajahi_v2
                  // fix/route-permissions; before that the server checked
                  // nothing). A driver can file expenses, not approve them.
                  GoRoute(
                    path: 'ai-inbox',
                    builder: (_, _) => _Guard(
                      allow: (a) => a.can(Res.expenses, Act.update),
                      what: 'the AI inbox',
                      child: const AiInboxScreen(),
                    ),
                  ),
                  // F-157. Booking drafts needs expenses:create, and the
                  // screen lists the company's bank accounts.
                  GoRoute(
                    path: 'import',
                    builder: (_, _) => _Guard(
                      allow: (a) =>
                          a.can(Res.expenses, Act.create) &&
                          a.canSeeBankDetails,
                      what: 'importing statements',
                      child: const StatementImportScreen(),
                    ),
                  ),
                  // F-147. Same gate as the server's bulk-status route.
                  GoRoute(
                    path: 'approvals',
                    builder: (_, _) => _Guard(
                      allow: (a) => a.can(Res.expenses, Act.update),
                      what: 'approving expenses',
                      child: const ApprovalsScreen(),
                    ),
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
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/more',
                builder: (_, _) => const PhaseStub(
                  title: 'More',
                  phase: 'Everything so far',
                  delivers:
                      'Profile settings are still to come. '
                      'Challans, Compliance, Documents and Contacts live on '
                      'the Home screen.',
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
