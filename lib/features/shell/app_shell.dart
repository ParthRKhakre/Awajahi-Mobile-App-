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
    this.resource,
  });

  final String path;
  final IconData icon;
  final IconData activeIcon;
  final String label;

  /// null means always visible.
  final String? resource;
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
    resource: Res.dashboard,
  ),
  TabSpec(
    path: '/trips',
    icon: Icons.route_outlined,
    activeIcon: Icons.route_rounded,
    label: 'Trips',
    resource: Res.trips,
  ),
  TabSpec(
    path: '/money',
    icon: Icons.account_balance_wallet_outlined,
    activeIcon: Icons.account_balance_wallet_rounded,
    label: 'Money',
    resource: Res.expenses,
  ),
  TabSpec(
    path: '/more',
    icon: Icons.grid_view_outlined,
    activeIcon: Icons.grid_view_rounded,
    label: 'More',
  ),
];

class AppShell extends ConsumerWidget {
  const AppShell({super.key, required this.navigationShell});

  final StatefulNavigationShell navigationShell;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final perms = ref.watch(permissionsProvider);

    final visible = <(int, TabSpec)>[];
    for (var i = 0; i < kTabs.length; i++) {
      final t = kTabs[i];
      if (t.resource == null || perms.canRead(t.resource!)) {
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
