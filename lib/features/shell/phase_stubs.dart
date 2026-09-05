import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/outbox/outbox.dart';
import '../../core/providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/tokens.dart';
import '../../core/time/ist.dart';
import '../../ui/widgets/states.dart';
import '../auth/auth_controller.dart';
import '../auth/session.dart';

/// Phase 0 ships the shell, not the screens. These four stand in for Home,
/// Trips, Money and More until phases 1–7 fill them.
///
/// They are not empty boxes: each one exercises the foundation underneath it —
/// live session, permission gates, connectivity, the outbox queue and the
/// theme — so a regression in Phase 0 is visible the moment you open the app
/// rather than three phases later.
class PhaseStub extends ConsumerWidget {
  const PhaseStub({
    super.key,
    required this.title,
    required this.phase,
    required this.delivers,
    this.showDiagnostics = false,
  });

  final String title;
  final String phase;
  final String delivers;
  final bool showDiagnostics;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = context.text;
    final user = ref.watch(sessionProvider);
    final online = ref.watch(isOnlineProvider);

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(title: Text(title)),
      body: ListView(
        // Extra bottom room: this sits inside the tab shell, and the FAB
        // floats over the last row otherwise -- the permission chips were
        // half hidden behind it.
        padding: const EdgeInsets.fromLTRB(
          Space.gutter,
          0,
          Space.gutter,
          Space.s8 * 2,
        ),
        children: [
          if (user != null && showDiagnostics) ...[
            Card(
              child: Padding(
                padding: const EdgeInsets.all(Space.s4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Signed in',
                      style: t.eyebrow.copyWith(color: c.textDim),
                    ),
                    const SizedBox(height: Space.s2),
                    Text(
                      user.name.isEmpty ? user.email : user.name,
                      style: t.titleM.copyWith(color: c.text),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      [
                        if (user.roleName.isNotEmpty) user.roleName,
                        if (user.permissions.isSuperuser) 'full access',
                      ].join(' · '),
                      style: t.caption.copyWith(color: c.textMuted),
                    ),
                    const SizedBox(height: Space.s3),
                    Row(
                      children: [
                        Icon(
                          online ? Icons.wifi : Icons.wifi_off,
                          size: 14,
                          color: online ? c.success : c.textMuted,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          online ? 'Online' : 'Offline',
                          style: t.caption.copyWith(color: c.textMuted),
                        ),
                        const SizedBox(width: Space.s3),
                        Text(
                          'IST ${timeOfDay(DateTime.now())}',
                          style: t.caption.copyWith(color: c.textDim).tnum,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: Space.s3),
            _QueueCard(tenantId: user.activeTenantId),
            const SizedBox(height: Space.s3),
          ],
          Card(
            child: Padding(
              padding: const EdgeInsets.all(Space.s4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(phase, style: t.eyebrow.copyWith(color: c.primary)),
                  const SizedBox(height: Space.s2),
                  Text('Coming soon', style: t.titleM.copyWith(color: c.text)),
                  const SizedBox(height: Space.s2),
                  Text(
                    delivers,
                    style: t.body.copyWith(color: c.textMuted, height: 1.5),
                  ),
                ],
              ),
            ),
          ),
          if (showDiagnostics) ...[
            const SizedBox(height: Space.s3),
            const _LiveModules(),
            const SizedBox(height: Space.s3),
            const _PermissionsCard(),
            const SizedBox(height: Space.s3),
            const _AccountActions(),
          ],
        ],
      ),
    );
  }
}

class _QueueCard extends ConsumerWidget {
  const _QueueCard({required this.tenantId});

  final String tenantId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = context.text;
    final queue = ref.watch(pendingWritesProvider(tenantId));

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(Space.s4),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Write queue',
                    style: t.eyebrow.copyWith(color: c.textDim),
                  ),
                  const SizedBox(height: Space.s2),
                  queue.when(
                    loading: () => const SkeletonBox(width: 140, height: 15),
                    error: (e, _) => Text(
                      'Queue unavailable',
                      style: t.body.copyWith(color: c.danger),
                    ),
                    data: (rows) => Text(
                      rows.isEmpty
                          ? 'Everything is synced'
                          : '${rows.length} waiting to send',
                      style: t.body.copyWith(color: c.text),
                    ),
                  ),
                ],
              ),
            ),
            queue.maybeWhen(
              data: (rows) => rows.isEmpty
                  ? Icon(Icons.check_circle_outline, color: c.success, size: 22)
                  : QueuedChip(count: rows.length),
              orElse: () => const SizedBox.shrink(),
            ),
          ],
        ),
      ),
    );
  }
}

/// What is actually built. Grows as phases land; replaced by the real More
/// grid in Phase 2.
class _LiveModules extends ConsumerWidget {
  const _LiveModules();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final perms = ref.watch(permissionsProvider);

    // Challans are read off Truck.data, so the gate is trucks:read — the same
    // one the backend puts on GET /api/compliance/challan/:truckNo.
    if (!perms.canRead(Res.trucks)) return const SizedBox.shrink();

    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: Space.s4),
        child: Column(
          children: [
            _ModuleRow(
              icon: Icons.receipt_long_outlined,
              colour: c.danger,
              title: 'Challans',
              subtitle: 'Pending fines across the fleet',
              path: '/challans',
            ),
            Divider(height: 1, color: c.border),
            _ModuleRow(
              icon: Icons.verified_user_outlined,
              colour: c.warning,
              title: 'Compliance',
              subtitle: 'What expires when, per lorry',
              path: '/compliance',
              // It has its own tab now, so this row switches branch rather
              // than stacking a second copy on top of More.
              tab: true,
            ),
            Divider(height: 1, color: c.border),
            _ModuleRow(
              icon: Icons.folder_outlined,
              colour: c.info,
              title: 'Documents',
              subtitle: 'Every paper, filed by what it belongs to',
              path: '/documents',
            ),
            Divider(height: 1, color: c.border),
            _ModuleRow(
              icon: Icons.people_outline,
              colour: c.secondary,
              title: 'Contacts & fleet',
              subtitle: 'Customers, suppliers, drivers and lorries',
              path: '/contacts',
            ),
          ],
        ),
      ),
    );
  }
}

class _ModuleRow extends StatelessWidget {
  const _ModuleRow({
    required this.icon,
    required this.colour,
    required this.title,
    required this.subtitle,
    required this.path,
    this.tab = false,
  });

  final IconData icon;
  final Color colour;
  final String title;
  final String subtitle;
  final String path;

  /// True when [path] is one of the shell's branches. Those are switched to,
  /// not pushed — pushing a branch route leaves the bar highlighting the tab
  /// you came from.
  final bool tab;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => tab ? context.go(path) : context.push(path),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: Space.s3),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: c.tint(colour),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, size: 18, color: colour),
              ),
              const SizedBox(width: Space.s3),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: t.bodyStrong.copyWith(color: c.text)),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: t.caption.copyWith(color: c.textMuted),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right, size: 18, color: c.textDim),
            ],
          ),
        ),
      ),
    );
  }
}

class _PermissionsCard extends ConsumerWidget {
  const _PermissionsCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = context.text;
    final perms = ref.watch(permissionsProvider);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(Space.s4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'What this role can read',
              style: t.eyebrow.copyWith(color: c.textDim),
            ),
            const SizedBox(height: Space.s3),
            Wrap(
              spacing: Space.s2,
              runSpacing: Space.s2,
              children: [
                for (final r in Res.all)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 9,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: perms.canRead(r)
                          ? c.tint(c.primary)
                          : c.textMuted.withValues(alpha: 0.10),
                      borderRadius: Radii.pillBorder,
                    ),
                    child: Text(
                      r,
                      style: t.caption.copyWith(
                        fontSize: 11,
                        color: perms.canRead(r) ? c.primary : c.textDim,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _AccountActions extends ConsumerWidget {
  const _AccountActions();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    return Column(
      children: [
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: () => ref.read(outboxProvider).drain(),
            icon: const Icon(Icons.sync, size: 18),
            label: const Text('Sync now'),
          ),
        ),
        const SizedBox(height: Space.s2),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: () => ref.read(authControllerProvider.notifier).logout(),
            style: OutlinedButton.styleFrom(
              foregroundColor: c.danger,
              side: BorderSide(color: c.danger.withValues(alpha: 0.40)),
            ),
            icon: const Icon(Icons.logout, size: 18),
            label: const Text('Log out'),
          ),
        ),
      ],
    );
  }
}
