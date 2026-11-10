import 'package:flutter/material.dart';

import '../capture/screens/capture_sheet.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_theme.dart';
import '../auth/auth_controller.dart';
import '../auth/session.dart';

/// F0-03 — the five-slot bar with the capture FAB in the middle.
///
/// Tabs are gated on the `permissions` object from `/auth/me`, never on a role
/// name: roles are tenant-defined, so `roleName == 'owner'` is wrong the first
/// time a customer renames one. A tab the role cannot read is not disabled —
/// it is absent, and the bar reflows.
class TabSpec {
  const TabSpec({
    required this.path,
    required this.icon,
    required this.activeIcon,
    required this.label,
    this.requires = const {},
    this.insidersOnly = false,
  });

  final String path;
  final IconData icon;
  final IconData activeIcon;
  final String label;

  /// Every resource the role must be able to read before this tab appears.
  /// Empty means always visible.
  ///
  /// A set rather than a single resource because Money needs two. It opens on
  /// the company-wide overview — money in, money out, the spend donut — and
  /// `expenses:read` alone is held by a driver recording diesel and by a
  /// dispatcher. Gating on it handed both of them the fleet's cash position.
  /// The pair is [Permissions.grantsMoney]; the same rule gates trip money.
  final Set<String> requires;

  /// Hidden from an outside party whatever the map says.
  ///
  /// A supplier or driver who picked up both halves of the ledger through a
  /// custom role still has no business in the company's cash position. With
  /// [requires] this is exactly [SessionAccess.canSeeMoney], spelled out here
  /// so the bar and the money widgets cannot answer differently.
  final bool insidersOnly;

  bool visibleTo(SessionAccess access) =>
      requires.every(access.canRead) &&
      (!insidersOnly || !access.isEntityLinked);
}

/// **Order is load-bearing.** [AppShell] calls `goBranch(i)` with the index
/// into this list, so it must match the order of the `StatefulShellBranch`es
/// in `core/router.dart` exactly. Adding a tab means adding a branch in the
/// same position. `test/shell_tabs_test.dart` pins it.
///
/// Four is the ceiling. Compliance and Challans reach the same depth from
/// cards on Home, which have room to carry their own state — a fifth tab
/// would be a label with nothing but an icon's worth of meaning.
const kTabs = <TabSpec>[
  TabSpec(
    path: '/',
    icon: Icons.home_outlined,
    activeIcon: Icons.home_rounded,
    label: 'Home',
    requires: {Res.dashboard},
  ),
  TabSpec(
    path: '/trips',
    icon: Icons.route_outlined,
    activeIcon: Icons.route_rounded,
    label: 'Trips',
    requires: {Res.trips},
  ),
  TabSpec(
    path: '/money',
    icon: Icons.account_balance_wallet_outlined,
    activeIcon: Icons.account_balance_wallet_rounded,
    label: 'Money',
    requires: {Res.invoices, Res.expenses},
    insidersOnly: true,
  ),
  TabSpec(
    path: '/more',
    icon: Icons.grid_view_outlined,
    activeIcon: Icons.grid_view_rounded,
    label: 'More',
  ),
];

/// The tab whose branch [loc] sits in, or null for a route pushed over the
/// shell.
///
/// The bar hides a tab the role cannot open, which is most of the defence —
/// but a hidden tab is not a closed branch. `/trips/abc` still resolves for a
/// role with no `trips`, reached by a deep link, a notification, or a back
/// stack that outlived a tenant switch.
///
/// Home is matched exactly. Every other tab owns its subtree, so `/trips` and
/// `/trips/abc` answer the same way — which is the point: the detail screen is
/// no less gated than the list.
TabSpec? tabFor(String loc) {
  for (final tab in kTabs) {
    if (tab.path == '/') {
      if (loc == '/') return tab;
    } else if (loc == tab.path || loc.startsWith('${tab.path}/')) {
      return tab;
    }
  }
  return null;
}

/// Where a signed-in session lands.
///
/// `/` is the Home branch, gated on `dashboard`. A role without it — a driver,
/// a dispatcher — correctly gets no Home tab and the bar reflows, but the
/// router still has to send them somewhere they can actually read. Sending
/// them to `/` put them on a screen full of denied cards with no tab
/// selected, which looks like the app failing to load rather than a
/// permission they do not hold.
///
/// Returns the first tab in [kTabs] the role can open, so it stays correct
/// when tabs are added or reordered.
String landingPath(SessionAccess access) {
  // Drivers first: a driver's login opens on the screen built for him.
  if (access.isDriver) return '/driver';
  for (final tab in kTabs) {
    if (tab.visibleTo(access)) return tab.path;
  }
  // Unreachable while More stays ungated, which `shell_tabs_test` pins. Here
  // so that making it gated is a wrong landing rather than a crash on `.first`.
  return '/more';
}

class AppShell extends ConsumerWidget {
  const AppShell({super.key, required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final access = ref.watch(accessProvider);

    final visible = <(int, TabSpec)>[];
    for (var i = 0; i < kTabs.length; i++) {
      final t = kTabs[i];
      if (t.visibleTo(access)) {
        visible.add((i, t));
      }
    }

    // Split around the FAB. With four tabs this is 2 | FAB | 2. Computed
    // rather than fixed, because the count is permission-dependent.
    final split = (visible.length / 2).ceil();

    return Scaffold(
      backgroundColor: c.bg,
      body: navigationShell,
      floatingActionButton: FloatingActionButton(
        onPressed: () => showCaptureSheet(context),
        tooltip: 'Add',
        child: const Icon(Icons.add, size: 26),
      ),
      floatingActionButtonLocation: FloatingActionButtonLocation.centerDocked,
      bottomNavigationBar: Container(
        decoration: BoxDecoration(
          color: c.surface1,
          border: Border(top: BorderSide(color: c.border)),
        ),
        child: SafeArea(
          top: false,
          child: SizedBox(
            height: 60,
            child: Row(
              children: [
                for (final (i, t) in visible.take(split))
                  _Tab(
                    spec: t,
                    selected: navigationShell.currentIndex == i,
                    onTap: () => navigationShell.goBranch(
                      i,
                      initialLocation: i == navigationShell.currentIndex,
                    ),
                  ),
                const Expanded(child: SizedBox()),
                for (final (i, t) in visible.skip(split))
                  _Tab(
                    spec: t,
                    selected: navigationShell.currentIndex == i,
                    onTap: () => navigationShell.goBranch(
                      i,
                      initialLocation: i == navigationShell.currentIndex,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Tab extends StatelessWidget {
  const _Tab({required this.spec, required this.selected, required this.onTap});

  final TabSpec spec;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final colour = selected ? c.primary : c.textDim;
    return Expanded(
      child: Semantics(
        selected: selected,
        button: true,
        label: spec.label,
        child: InkWell(
          onTap: onTap,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                selected ? spec.activeIcon : spec.icon,
                size: 22,
                color: colour,
              ),
              const SizedBox(height: 3),
              // The text scaler is allowed up to 1.35, so a label still has
              // to degrade rather than overflow into a stripe.
              Text(
                spec.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: context.text.caption.copyWith(
                  color: colour,
                  fontSize: 10,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Board 16. The real sheet lives with the capture feature; this keeps the
/// shell's FAB pointing at one place.
Future<void> showCaptureSheet(BuildContext context) =>
    CaptureSheet.show(context);
