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
import '../company/company_controller.dart';
import '../munshi/munshi_controller.dart';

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
            const _ContactsTile(),
            const _CompanyTile(),
            const _BankAccountsTile(),
            const _ToolsTile(),
            const _TeamTile(),
            const SizedBox(height: Space.s3),
            const _InventoryTile(),
            const SizedBox(height: Space.s3),
            const _KhataTile(),
            const SizedBox(height: Space.s3),
            const _MunshiTile(),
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

/// The way into Contacts: customers, suppliers, drivers and lorries.
///
/// Until 0.16.0 the only door was a tile on Home, shown only to roles that
/// read customers — so a role without the Home tab, or one that reads drivers
/// and lorries but not customers, could not reach the contact book at all.
/// Gated exactly as the `/contacts` route is: any one of the four lists.
class _ContactsTile extends ConsumerWidget {
  const _ContactsTile();

  static bool visibleTo(SessionAccess a) =>
      a.canRead(Res.parties) ||
      a.canRead(Res.suppliers) ||
      a.canRead(Res.drivers) ||
      a.canRead(Res.trucks);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!visibleTo(ref.watch(accessProvider))) return const SizedBox.shrink();

    final c = context.colors;
    final t = context.text;

    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s3),
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => context.push('/contacts'),
          child: Padding(
            padding: const EdgeInsets.all(Space.s4),
            child: Row(
              children: [
                Icon(Icons.people_outline, size: 20, color: c.primary),
                const SizedBox(width: Space.s3),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Contacts',
                        style: t.bodyStrong.copyWith(color: c.text),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Customers, suppliers, drivers and lorries',
                        style: t.caption.copyWith(color: c.textMuted),
                      ),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right, color: c.textDim),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The way into company settings (F-135).
///
/// Shown only in the owner's own company — the server's `/company` is the
/// signed-in user's record, not the active tenant's (see `CompanyAccess`).
/// Carries its own bottom gap so a hidden tile leaves none behind.
class _CompanyTile extends ConsumerWidget {
  const _CompanyTile();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(companyAccessProvider).canView) {
      return const SizedBox.shrink();
    }

    final c = context.colors;
    final t = context.text;

    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s3),
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => context.push('/company'),
          child: Padding(
            padding: const EdgeInsets.all(Space.s4),
            child: Row(
              children: [
                Icon(Icons.business_outlined, size: 20, color: c.primary),
                const SizedBox(width: Space.s3),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Company',
                        style: t.bodyStrong.copyWith(color: c.text),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'GSTIN, address, bank details, logo and stamp',
                        style: t.caption.copyWith(color: c.textMuted),
                      ),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right, size: 20, color: c.textDim),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The way into Phase 10, and the only navigation on this screen.
///
/// Absent without `users:read`, which is the same answer `/team` gives to a
/// deep link — the difference being that a hidden row is not a closed route,
/// which is why the route carries its own guard as well.
class _BankAccountsTile extends ConsumerWidget {
  const _BankAccountsTile();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(accessProvider).canSeeBankDetails) {
      return const SizedBox.shrink();
    }

    final c = context.colors;
    final t = context.text;

    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s3),
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => context.push('/bank-accounts'),
          child: Padding(
            padding: const EdgeInsets.all(Space.s4),
            child: Row(
              children: [
                Icon(
                  Icons.account_balance_outlined,
                  size: 20,
                  color: c.primary,
                ),
                const SizedBox(width: Space.s3),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Bank accounts',
                        style: t.bodyStrong.copyWith(color: c.text),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'The accounts payments and transfers go through',
                        style: t.caption.copyWith(color: c.textMuted),
                      ),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right, size: 20, color: c.textDim),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The way into Phase 10, and the only navigation on this screen.
///
/// Absent without `users:read`, which is the same answer `/team` gives to a
/// deep link — the difference being that a hidden row is not a closed route,
/// which is why the route carries its own guard as well.
class _ToolsTile extends ConsumerWidget {
  const _ToolsTile();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(accessProvider).canRead(Res.tools)) {
      return const SizedBox.shrink();
    }

    final c = context.colors;
    final t = context.text;

    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s3),
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => context.push('/tools'),
          child: Padding(
            padding: const EdgeInsets.all(Space.s4),
            child: Row(
              children: [
                Icon(Icons.calculate_outlined, size: 20, color: c.primary),
                const SizedBox(width: Space.s3),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Tools',
                        style: t.bodyStrong.copyWith(color: c.text),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        "Tolls and diesel for a route, fuel prices, loan EMI",
                        style: t.caption.copyWith(color: c.textMuted),
                      ),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right, size: 20, color: c.textDim),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The way into Phase 10, and the only navigation on this screen.
///
/// Absent without `users:read`, which is the same answer `/team` gives to a
/// deep link — the difference being that a hidden row is not a closed route,
/// which is why the route carries its own guard as well.
class _TeamTile extends ConsumerWidget {
  const _TeamTile();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(accessProvider).canRead(Res.users)) {
      return const SizedBox.shrink();
    }

    final c = context.colors;
    final t = context.text;

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => context.push('/team'),
        child: Padding(
          padding: const EdgeInsets.all(Space.s4),
          child: Row(
            children: [
              Icon(Icons.group_outlined, size: 20, color: c.primary),
              const SizedBox(width: Space.s3),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Team', style: t.bodyStrong.copyWith(color: c.text)),
                    const SizedBox(height: 2),
                    Text(
                      'Who has access, and as what',
                      style: t.caption.copyWith(color: c.textMuted),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right, size: 20, color: c.textDim),
            ],
          ),
        ),
      ),
    );
  }
}

/// The way into Phase 11.
///
/// Same shape and same reasoning as [_TeamTile]: hidden without
/// `inventory:read`, which is also what `/inventory` answers to a deep link —
/// a hidden row is not a closed route, so the route carries its own guard too.
class _InventoryTile extends ConsumerWidget {
  const _InventoryTile();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(accessProvider).canRead(Res.inventory)) {
      return const SizedBox.shrink();
    }

    final c = context.colors;
    final t = context.text;

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => context.push('/inventory'),
        child: Padding(
          padding: const EdgeInsets.all(Space.s4),
          child: Row(
            children: [
              Icon(Icons.inventory_2_outlined, size: 20, color: c.primary),
              const SizedBox(width: Space.s3),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Inventory',
                      style: t.bodyStrong.copyWith(color: c.text),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      "What is on each lorry, and who signed for it",
                      style: t.caption.copyWith(color: c.textMuted),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right, size: 20, color: c.textDim),
            ],
          ),
        ),
      ),
    );
  }
}

/// The way into Phase 12.
class _KhataTile extends ConsumerWidget {
  const _KhataTile();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(accessProvider).canRead(Res.shopKhata)) {
      return const SizedBox.shrink();
    }

    final c = context.colors;
    final t = context.text;

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => context.push('/khata'),
        child: Padding(
          padding: const EdgeInsets.all(Space.s4),
          child: Row(
            children: [
              Icon(Icons.storefront_outlined, size: 20, color: c.primary),
              const SizedBox(width: Space.s3),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Shop khata',
                      style: t.bodyStrong.copyWith(color: c.text),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'What you owe the pump, the tyre shop, the dhaba',
                      style: t.caption.copyWith(color: c.textMuted),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right, size: 20, color: c.textDim),
            ],
          ),
        ),
      ),
    );
  }
}

/// The way into Phase 13.
///
/// Gated on [canUseMunshi] rather than on a resource: `/munshi` carries no
/// `authorise` of its own, and what it will happily discuss includes the
/// freight and net profit of every running trip.
class _MunshiTile extends ConsumerWidget {
  const _MunshiTile();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(canUseMunshiProvider)) return const SizedBox.shrink();

    final c = context.colors;
    final t = context.text;

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => context.push('/munshi'),
        child: Padding(
          padding: const EdgeInsets.all(Space.s4),
          child: Row(
            children: [
              Icon(Icons.auto_awesome_outlined, size: 20, color: c.primary),
              const SizedBox(width: Space.s3),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Munshi', style: t.bodyStrong.copyWith(color: c.text)),
                    const SizedBox(height: 2),
                    Text(
                      'Ask about your books, or photograph a bill',
                      style: t.caption.copyWith(color: c.textMuted),
                    ),
                  ],
                ),
              ),
              Icon(Icons.chevron_right, size: 20, color: c.textDim),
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
