import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/money/money.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/time/ist.dart';
import '../../../ui/widgets/states.dart';
import '../../auth/auth_controller.dart';
import '../../auth/session.dart';
import '../../auth/screens/tenant_switcher.dart';
import '../../challan/challan_controller.dart';
import '../../compliance/compliance_controller.dart';
import '../../documents/document_controller.dart';
import '../home_controller.dart';
import '../models/dashboard.dart';
import '../widgets/home_bits.dart';

/// Board 09 — Home / Command Centre. Board 10 when the account is new.
///
/// Three seconds, four questions: is my fleet working, am I making money, who
/// owes me, is anything about to break. Everything below that is history.
class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final state = ref.watch(homeControllerProvider);

    return Scaffold(
      backgroundColor: c.bg,
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          color: c.primary,
          backgroundColor: c.surface2,
          onRefresh: () => ref.read(homeControllerProvider.notifier).refresh(),
          child: _body(context, ref, state),
        ),
      ),
    );
  }

  Widget _body(BuildContext context, WidgetRef ref, HomeState state) {
    final pad = const EdgeInsets.fromLTRB(
      Space.gutter,
      0,
      Space.gutter,
      Space.s8 * 2,
    );

    if (!state.hasData && state.error != null) {
      return ListView(
        children: [
          const _Greeting(),
          SizedBox(
            height: MediaQuery.sizeOf(context).height * 0.55,
            child: ErrorState(
              message: "Couldn't load your dashboard",
              onRetry: () =>
                  ref.read(homeControllerProvider.notifier).refresh(),
            ),
          ),
        ],
      );
    }

    if (!state.hasData) {
      return ListView(
        padding: pad,
        children: const [
          _Greeting(),
          Row(
            children: [
              Expanded(
                child: SkeletonBox(
                  width: double.infinity,
                  height: 96,
                  radius: 12,
                ),
              ),
              SizedBox(width: Space.s3),
              Expanded(
                child: SkeletonBox(
                  width: double.infinity,
                  height: 96,
                  radius: 12,
                ),
              ),
            ],
          ),
          SizedBox(height: Space.s3),
          SkeletonBox(width: double.infinity, height: 108, radius: 12),
          SizedBox(height: Space.s3),
          SkeletonBox(width: double.infinity, height: 150, radius: 12),
        ],
      );
    }

    final d = state.data;
    final summary = d.summary;
    final newAccount = summary != null && summary.isNewAccount;

    return ListView(
      padding: pad,
      children: [
        const _Greeting(),
        if (state.offline && state.fetchedAt != null) ...[
          Align(
            alignment: Alignment.centerLeft,
            child: StaleChip(fetchedAt: state.fetchedAt!),
          ),
          const SizedBox(height: Space.s3),
        ],

        if (newAccount)
          ..._dayOne(context, summary)
        else ...[
          if (summary != null) ...[
            _KpiRow(summary: summary),
            const SizedBox(height: Space.s3),
          ],
          // High on the page, under the headline numbers. These four had no
          // route of their own before — they were reachable only by opening
          // More and reading a list.
          const _QuickActions(),
          // Both cards are the same three figures the Money tab opens on, so
          // they answer to the same rule. `dashboard:read` is what puts this
          // screen in the bar; it is not a claim on the company's cash, and a
          // tenant-defined role can hold one without the other.
          if (d.money != null && ref.watch(accessProvider).canSeeMoney) ...[
            _MoneyCard(money: d.money!, growthPct: summary?.momGrowthPct),
            const SizedBox(height: Space.s3),
          ],
          if (d.receivables != null &&
              !d.receivables!.isEmpty &&
              ref.watch(accessProvider).canSeeMoney) ...[
            _ReceivablesCard(r: d.receivables!),
            const SizedBox(height: Space.s3),
          ],
          const _UrgentAlert(),
          _ActivityFeed(items: d.activity ?? const []),
        ],
      ],
    );
  }

  /// Board 10 — day one is a checklist, not an apology.
  List<Widget> _dayOne(BuildContext context, DashboardSummary s) {
    final c = context.colors;
    final t = context.text;

    // Derived from real counts, never from a stored "onboarding step". If the
    // owner adds a lorry on the web, this screen already knows.
    final steps = <({String title, String body, bool done, String route})>[
      (
        title: 'Add your company details',
        body: 'Name, GST, address',
        done: true,
        route: '/more',
      ),
      (
        title: 'Add your first lorry',
        body: 'RC number, model, ownership',
        done: s.fleet.total > 0,
        route: '/more',
      ),
      (
        title: 'Add a customer',
        body: 'The party you bill',
        done: s.partyCount > 0,
        route: '/more',
      ),
    ];
    final done = steps.where((x) => x.done).length;

    return [
      Container(
        padding: const EdgeInsets.all(Space.s4),
        decoration: BoxDecoration(
          color: c.card,
          borderRadius: Radii.cardBorder,
          border: Border.all(color: c.primary.withValues(alpha: 0.28)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Text("Let's get you running", style: t.titleM)),
                Text(
                  '$done of ${steps.length}',
                  style: t.caption.copyWith(color: c.textDim).tnum,
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'Three things and your first trip is on the road. '
              'Takes about five minutes.',
              style: t.caption.copyWith(color: c.textMuted, height: 1.5),
            ),
            const SizedBox(height: Space.s4),
            Meter(
              segments: [
                (value: done.toDouble(), colour: c.primary),
                (
                  value: (steps.length - done).toDouble(),
                  colour: Colors.transparent,
                ),
              ],
            ),
            const SizedBox(height: Space.s4),
            for (final step in steps)
              _ChecklistRow(
                title: step.title,
                body: step.body,
                done: step.done,
                onTap: step.done ? null : () => context.go(step.route),
              ),
          ],
        ),
      ),
      const SizedBox(height: Space.s5),
      Text('What you\'ll see here', style: t.titleM),
      const SizedBox(height: Space.s2 + 2),
      // The real cards at half opacity with their zero values, so the shape of
      // the screen is learned before there is data and the layout does not
      // rearrange itself the moment the first trip lands.
      Opacity(
        opacity: 0.5,
        child: Column(
          children: [
            _PreviewCard(
              label: 'Owed to you',
              figure: Money.zero.format(),
              body:
                  'Once you invoice a customer, what they owe and how late '
                  'it is shows up here.',
            ),
            const SizedBox(height: Space.s3),
            _PreviewCard(
              label: 'This month',
              figure: '${Money.zero.format()}  ·  ${Money.zero.format()}',
              body:
                  'Every diesel bill and driver advance you log lands in '
                  'this strip.',
            ),
          ],
        ),
      ),
    ];
  }
}

class _Greeting extends ConsumerWidget {
  const _Greeting();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = context.text;
    final user = ref.watch(sessionProvider);

    // Board 09 puts the *company* here. `/auth/me` does not carry one —
    // `tenant_memberships` holds ids, roles and statuses and no company name —
    // so this shows the person and falls back to the role only when the role
    // says something. For an owner it does not; for an accountant looking at
    // someone else's books it very much does.
    final membership = user?.memberships
        .where((m) => m.ownerId == user.activeTenantId)
        .firstOrNull;
    final multi = user?.hasMultipleTenants ?? false;

    // The company where the server names it, the person otherwise. Board 09
    // puts the company here; until the switcher had somewhere to go, the name
    // was not worth fetching.
    final title = membership?.companyName?.trim().isNotEmpty == true
        ? membership!.companyName!.trim()
        : (user?.name.isNotEmpty == true ? user!.name : 'Awajahi');

    final role = membership?.roleName;
    final tenant = (role == null || role.toLowerCase() == 'owner')
        ? null
        : role;

    return Padding(
      padding: const EdgeInsets.fromLTRB(0, Space.s3, 0, Space.s4),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  longDate(nowIst()),
                  style: t.caption.copyWith(color: c.textDim).tnum,
                ),
                const SizedBox(height: 1),
                // Tappable only when there is somewhere to go: a chevron on
                // a single-company account is a control that does nothing.
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: multi ? () => TenantSwitcher.show(context) : null,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: t.titleM,
                        ),
                      ),
                      if (multi) ...[
                        const SizedBox(width: 5),
                        Icon(Icons.expand_more, size: 17, color: c.textDim),
                      ],
                    ],
                  ),
                ),
                if (tenant != null && tenant.isNotEmpty)
                  Text(tenant, style: t.caption.copyWith(color: c.textDim)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _KpiRow extends StatelessWidget {
  const _KpiRow({required this.summary});

  final DashboardSummary summary;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final f = summary.fleet;
    final tr = summary.trips;

    // IntrinsicHeight, not a bare `crossAxisAlignment: stretch`. Inside a
    // ListView the Row's height is unbounded, and stretch resolves that to
    // infinity — which throws in debug and, in release, silently aborts the
    // sliver's layout pass so every card *below* this one never draws.
    // IntrinsicHeight gives the Row a real height first, so the two cards
    // still match when one footnote wraps to a second line.
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: KpiCard(
              icon: Icons.local_shipping_outlined,
              iconColour: c.primary,
              label: 'Fleet',
              figure: '${f.onTrip}',
              unit: 'on trip',
              // Reads the whole fleet, not two thirds of it. on_trip plus
              // available does not have to equal total — a lorry in the
              // workshop is neither.
              footnote: '${f.available} available · ${f.total} total',
              // Pushed rather than switched to a branch: the lorry list lives
              // outside the tab shell, and Back must come home.
              onTap: () => context.push('/contacts?kind=lorries'),
            ),
          ),
          const SizedBox(width: Space.s3),
          Expanded(
            child: KpiCard(
              icon: Icons.route_outlined,
              iconColour: c.secondary,
              label: 'Active trips',
              figure: '${tr.active}',
              unit: 'running',
              footnote:
                  '${tr.inTransit} in transit · '
                  '${tr.completedThisMonth} done this month',
              // `go`, not `push`: Trips is a tab, and pushing it over Home
              // would leave the bar highlighting Home while Trips is on screen.
              // The list already opens on the Active filter.
              onTap: () => context.go('/trips'),
            ),
          ),
        ],
      ),
    );
  }
}

class _MoneyCard extends StatelessWidget {
  const _MoneyCard({required this.money, this.growthPct});

  final MoneyStrip money;
  final double? growthPct;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final g = growthPct;

    return Container(
      padding: const EdgeInsets.fromLTRB(
        Space.s3,
        Space.s4,
        Space.s3,
        Space.s4,
      ),
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: Radii.cardBorder,
        border: Border.all(color: c.border),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, Space.s3),
            child: Row(
              children: [
                Text(
                  'This month',
                  style: t.eyebrow.copyWith(color: c.textMuted),
                ),
                const Spacer(),
                // Nothing at all when the server sent null. Last month was zero,
                // so there is no comparison to make — and "0%" would read as
                // "flat", which is a different and untrue claim.
                if (g != null)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        g >= 0 ? Icons.trending_up : Icons.trending_down,
                        size: 12,
                        color: g >= 0 ? c.success : c.danger,
                      ),
                      const SizedBox(width: 3),
                      Text(
                        '${g.abs().toStringAsFixed(1)}%',
                        style: t.caption
                            .copyWith(color: g >= 0 ? c.success : c.danger)
                            .tnum,
                      ),
                    ],
                  ),
              ],
            ),
          ),
          Row(
            children: [
              Expanded(
                child: MoneyCell(
                  value: money.moneyIn,
                  label: 'In',
                  colour: c.success,
                ),
              ),
              Expanded(
                child: MoneyCell(value: money.moneyOut, label: 'Out'),
              ),
              Expanded(
                child: MoneyCell(
                  value: money.net,
                  label: 'Net',
                  colour: money.net.paise >= 0 ? c.primary : c.danger,
                ),
              ),
            ],
          ),
          // The same caveat the Money tab carries. Showing it there and not
          // here would let one screen quietly contradict the other.
          if (!money.exact) ...[
            const SizedBox(height: Space.s3),
            Row(
              children: [
                Icon(Icons.info_outline, size: 12, color: c.textDim),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Indicative — settled freight is counted twice.',
                    style: t.caption.copyWith(color: c.textDim),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _ReceivablesCard extends StatelessWidget {
  const _ReceivablesCard({required this.r});

  final Receivables r;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final total = r.total.paise;

    double share(Money m) => total <= 0 ? 0 : m.paise / total;

    return Container(
      padding: const EdgeInsets.all(Space.s4),
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: Radii.cardBorder,
        border: Border.all(color: c.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Owed to you', style: t.label.copyWith(color: c.textMuted)),
          const SizedBox(height: 5),
          Text(r.total.format(), style: t.display.tnum),
          const SizedBox(height: Space.s4),
          Meter(
            segments: [
              (value: share(r.current), colour: c.success),
              (value: share(r.b31_60), colour: c.warning),
              (value: share(r.b61_90), colour: c.danger),
              (value: share(r.b91plus), colour: const Color(0xFF8F2A45)),
            ],
          ),
          const SizedBox(height: Space.s3),
          Row(
            children: [
              _Legend(colour: c.success, label: 'Current', value: r.current),
              const Spacer(),
              if (r.overdue.paise > 0)
                _Legend(colour: c.danger, label: 'Overdue', value: r.overdue),
            ],
          ),
        ],
      ),
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend({
    required this.colour,
    required this.label,
    required this.value,
  });

  final Color colour;
  final String label;
  final Money value;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(
            color: colour,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(width: 6),
        Text(label, style: t.caption.copyWith(color: c.textMuted)),
        const SizedBox(width: 5),
        Text(
          value.compact(),
          style: t.caption
              .copyWith(
                color: label == 'Overdue' ? c.danger : c.text,
                fontWeight: FontWeight.w600,
              )
              .tnum,
        ),
      ],
    );
  }
}

/// The four sections that have no tab of their own, as a row of targets.
///
/// They used to be a list inside More, which meant two taps and a screen of
/// reading to reach a lorry's papers. A grid puts them one tap from the
/// screen the app opens on.
///
/// Each tile carries a count when there is something to answer for, so the
/// row doubles as the "is anything about to break" glance rather than being
/// four inert shortcuts. Counts come from caches the app already holds — the
/// fleet payload and the document library — so the row costs no request and
/// fills in offline.
class _QuickActions extends ConsumerWidget {
  const _QuickActions();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final perms = ref.watch(permissionsProvider);

    final fleet = ref.watch(complianceControllerProvider).fleet;
    final challans = ref.watch(challanControllerProvider).summary;
    final docs = ref.watch(documentControllerProvider).library;

    final c = context.colors;

    // Challans and Compliance both read GET /api/trucks, so trucks:read is
    // the honest gate for each — the same one the backend enforces.
    final tiles = <_Action>[
      if (perms.canRead(Res.trucks))
        _Action(
          icon: Icons.receipt_long_outlined,
          colour: c.danger,
          label: 'Challans',
          path: '/challans',
          badge: challans?.pendingCount ?? 0,
        ),
      if (perms.canRead(Res.trucks))
        _Action(
          icon: Icons.verified_user_outlined,
          colour: c.warning,
          label: 'Compliance',
          path: '/compliance',
          badge: (fleet?.expiredCount ?? 0) + (fleet?.soonCount ?? 0),
        ),
      if (perms.canRead(Res.documents))
        _Action(
          icon: Icons.folder_outlined,
          colour: c.info,
          label: 'Documents',
          path: '/documents',
          badge: (docs?.expiredCount ?? 0) + (docs?.expiringCount ?? 0),
        ),
      if (perms.canRead(Res.parties))
        _Action(
          icon: Icons.people_outline,
          colour: c.secondary,
          label: 'Contacts',
          path: '/contacts',
        ),
    ];

    if (tiles.isEmpty) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final a in tiles) Expanded(child: _ActionTile(action: a)),
          // Keeps four columns when a role can see fewer, so the tiles stay
          // the size a thumb expects instead of stretching to fill the row.
          for (var i = tiles.length; i < 4; i++) const Spacer(),
        ],
      ),
    );
  }
}

class _Action {
  const _Action({
    required this.icon,
    required this.colour,
    required this.label,
    required this.path,
    this.badge = 0,
  });

  final IconData icon;
  final Color colour;
  final String label;
  final String path;

  /// Zero draws nothing. A badge reading 0 is worse than no badge — it looks
  /// like a number that failed to load.
  final int badge;
}

class _ActionTile extends StatelessWidget {
  const _ActionTile({required this.action});

  final _Action action;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;

    return Semantics(
      button: true,
      label: action.badge > 0
          ? '${action.label}, ${action.badge} needing attention'
          : action.label,
      child: InkWell(
        onTap: () => context.push(action.path),
        borderRadius: Radii.cardBorder,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: Space.s2),
          child: Column(
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Container(
                    width: 50,
                    height: 50,
                    decoration: BoxDecoration(
                      color: c.tint(action.colour),
                      borderRadius: BorderRadius.circular(15),
                    ),
                    child: Icon(action.icon, size: 23, color: action.colour),
                  ),
                  if (action.badge > 0)
                    Positioned(
                      top: -4,
                      right: -4,
                      child: Container(
                        constraints: const BoxConstraints(minWidth: 19),
                        height: 19,
                        padding: const EdgeInsets.symmetric(horizontal: 5),
                        decoration: BoxDecoration(
                          color: c.danger,
                          borderRadius: Radii.pillBorder,
                          // Sits against the page, not the tile, so it needs
                          // its own edge to read as a badge rather than a blob.
                          border: Border.all(color: c.bg, width: 2),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          action.badge > 99 ? '99+' : '${action.badge}',
                          style: t.caption
                              .copyWith(
                                color: Colors.white,
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                height: 1,
                              )
                              .tnum,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 7),
              Text(
                action.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: t.caption.copyWith(color: c.textMuted, fontSize: 11),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The single most urgent thing, named.
///
/// The quick-action tiles above carry the counts; this carries the sentence a
/// badge cannot — which lorry, which paper, how long ago. One row, not two:
/// with the tiles already saying how many, a second full listing of the same
/// two sections would be the same news twice.
///
/// Silent when there is nothing wrong. An always-present "all clear" row
/// trains people to stop reading the place where the bad news appears.
///
/// Compliance outranks challans deliberately. An expired paper stops the
/// lorry at a checkpoint today; an unpaid fine is money, and money waits.
class _UrgentAlert extends ConsumerWidget {
  const _UrgentAlert();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final perms = ref.watch(permissionsProvider);
    if (!perms.canRead(Res.trucks)) return const SizedBox.shrink();

    final fleet = ref.watch(complianceControllerProvider).fleet;
    final challans = ref.watch(challanControllerProvider).summary;

    final expired = fleet?.expiredCount ?? 0;
    final soon = fleet?.soonCount ?? 0;

    if (expired > 0 || soon > 0) {
      final worst = fleet!.sorted.firstOrNull;
      final urgent = worst?.mostUrgent;
      final colour = expired > 0 ? c.danger : c.warning;
      return _pad(
        _HealthRow(
          icon: Icons.shield_outlined,
          colour: colour,
          title: [
            if (expired > 0) '$expired expired',
            if (soon > 0) '$soon expiring soon',
          ].join(', '),
          subtitle: urgent?.date == null
              ? 'Tap to see which lorries'
              : '${urgent!.doc.label} on ${worst!.truckNo} '
                    '${expiryLabel(urgent.date!).toLowerCase()}',
          onTap: () => context.push('/compliance'),
        ),
      );
    }

    final pending = challans?.pendingCount ?? 0;
    if (pending > 0) {
      final n = challans!.affectedCount;
      return _pad(
        _HealthRow(
          icon: Icons.receipt_long_outlined,
          colour: c.danger,
          title: '${challans.totalPending.format()} in unpaid challans',
          subtitle: '$pending on $n ${n == 1 ? 'lorry' : 'lorries'}',
          onTap: () => context.push('/challans'),
        ),
      );
    }

    return const SizedBox.shrink();
  }

  /// The activity feed follows immediately, so the row brings its own gap.
  static Widget _pad(Widget child) => Padding(
    padding: const EdgeInsets.only(bottom: Space.s3),
    child: child,
  );
}

class _HealthRow extends StatelessWidget {
  const _HealthRow({
    required this.icon,
    required this.colour,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final Color colour;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return Material(
      color: c.card,
      borderRadius: Radii.cardBorder,
      child: InkWell(
        onTap: onTap,
        borderRadius: Radii.cardBorder,
        child: Container(
          decoration: BoxDecoration(
            borderRadius: Radii.cardBorder,
            border: Border.all(color: colour.withValues(alpha: 0.26)),
          ),
          padding: const EdgeInsets.symmetric(
            horizontal: Space.s3 + 2,
            vertical: Space.s3,
          ),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: c.tint(colour),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, size: 19, color: colour),
              ),
              const SizedBox(width: Space.s3),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.bodyStrong.copyWith(color: c.text).tnum,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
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

class _ActivityFeed extends StatelessWidget {
  const _ActivityFeed({required this.items});

  final List<ActivityItem> items;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;

    if (items.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(2, Space.s5, 2, Space.s2),
          child: Row(
            children: [
              Expanded(child: Text('Recent activity', style: t.titleM)),
              // F-153. The feed shows the latest few; the log has them all.
              TextButton(
                onPressed: () => context.push('/activity'),
                child: const Text('See all'),
              ),
            ],
          ),
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: Space.s4),
          decoration: BoxDecoration(
            color: c.card,
            borderRadius: Radii.cardBorder,
            border: Border.all(color: c.border),
          ),
          child: Column(
            children: [
              for (var i = 0; i < items.length; i++) ...[
                ActivityRow(item: items[i]),
                if (i != items.length - 1) Divider(height: 1, color: c.border),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _ChecklistRow extends StatelessWidget {
  const _ChecklistRow({
    required this.title,
    required this.body,
    required this.done,
    this.onTap,
  });

  final String title;
  final String body;
  final bool done;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 11),
        child: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: done ? c.primary : c.tint(c.primary),
                borderRadius: BorderRadius.circular(9),
              ),
              child: Icon(
                done ? Icons.check : Icons.add,
                size: 17,
                color: done ? c.onPrimary : c.primary,
              ),
            ),
            const SizedBox(width: Space.s3),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: t.body.copyWith(
                      color: done ? c.textMuted : c.text,
                      decoration: done ? TextDecoration.lineThrough : null,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    done ? 'Done' : body,
                    style: t.caption.copyWith(color: c.textDim),
                  ),
                ],
              ),
            ),
            if (!done) Icon(Icons.chevron_right, size: 18, color: c.primary),
          ],
        ),
      ),
    );
  }
}

class _PreviewCard extends StatelessWidget {
  const _PreviewCard({
    required this.label,
    required this.figure,
    required this.body,
  });

  final String label;
  final String figure;
  final String body;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(Space.s4),
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: Radii.cardBorder,
        border: Border.all(color: c.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: t.label.copyWith(color: c.textMuted)),
          const SizedBox(height: 5),
          Text(figure, style: t.display.copyWith(color: c.textDim).tnum),
          const SizedBox(height: Space.s2 + 2),
          Text(body, style: t.caption.copyWith(color: c.textDim, height: 1.5)),
        ],
      ),
    );
  }
}
