import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/app_theme.dart';
import '../../core/theme/tokens.dart';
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

    // Split around the FAB. With four tabs this is 2 | FAB | 2.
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
              Icon(selected ? spec.activeIcon : spec.icon, size: 22, color: colour),
              const SizedBox(height: 3),
              Text(
                spec.label,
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

/// Board 16 — the reason the app exists.
///
/// Four targets, ordered by daily frequency rather than module hierarchy: an
/// owner logs several diesel bills a day and creates a trip perhaps twice.
Future<void> showCaptureSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (ctx) {
      final c = ctx.colors;
      final t = ctx.text;

      Widget item({
        required IconData icon,
        required Color fg,
        required Color bg,
        required String title,
        required String subtitle,
        required bool primary,
        required VoidCallback onTap,
      }) {
        return Padding(
          padding: const EdgeInsets.only(bottom: Space.s2 + 2),
          child: Material(
            color: c.bg,
            borderRadius: Radii.cardBorder,
            child: InkWell(
              onTap: onTap,
              borderRadius: Radii.cardBorder,
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  borderRadius: Radii.cardBorder,
                  border: Border.all(
                    color: primary
                        ? c.primary.withValues(alpha: 0.28)
                        : c.border,
                  ),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: bg,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(icon, color: fg, size: 24),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(title, style: t.bodyStrong.copyWith(color: c.text)),
                          const SizedBox(height: 2),
                          Text(subtitle,
                              style: t.caption.copyWith(color: c.textMuted)),
                        ],
                      ),
                    ),
                    Icon(Icons.chevron_right, size: 18, color: c.textDim),
                  ],
                ),
              ),
            ),
          ),
        );
      }

      void soon(String what) {
        Navigator.of(ctx).pop();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('$what is not wired up yet.')),
        );
      }

      return Padding(
        padding: EdgeInsets.fromLTRB(
          Space.gutter,
          0,
          Space.gutter,
          MediaQuery.of(ctx).viewPadding.bottom + Space.s5,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: Space.s4),
              child: Text('What happened?',
                  style: t.titleM.copyWith(color: c.text)),
            ),
            item(
              icon: Icons.receipt_long_outlined,
              fg: c.onPrimary,
              bg: c.primary,
              title: 'Add expense',
              subtitle: 'Diesel, toll, repair, driver advance',
              primary: true,
              onTap: () => soon('Add expense'),
            ),
            item(
              icon: Icons.payments_outlined,
              fg: c.success,
              bg: c.tint(c.success),
              title: 'Record payment',
              subtitle: 'Money received from a party',
              primary: false,
              onTap: () => soon('Record payment'),
            ),
            item(
              icon: Icons.photo_camera_outlined,
              fg: c.info,
              bg: c.tint(c.info),
              title: 'Snap a document',
              subtitle: 'POD, RC, insurance, permit',
              primary: false,
              onTap: () => soon('Document capture'),
            ),
            item(
              icon: Icons.route_outlined,
              fg: c.secondary,
              bg: c.tint(c.secondary),
              title: 'New trip',
              subtitle: 'Three steps, not six',
              primary: false,
              onTap: () => soon('New trip'),
            ),
          ],
        ),
      );
    },
  );
}
