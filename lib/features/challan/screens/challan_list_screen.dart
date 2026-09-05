import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/money/money.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/time/ist.dart';
import '../../../ui/widgets/states.dart';
import '../challan_controller.dart';
import '../models/challan.dart';
import '../widgets/challan_bits.dart';
import 'challan_detail_sheet.dart';

/// Boards 24, 25, 27 and 31 — F1-01, 02, 03, 09, 10, 11, 12.
class ChallanListScreen extends ConsumerStatefulWidget {
  const ChallanListScreen({super.key});

  @override
  ConsumerState<ChallanListScreen> createState() => _ChallanListScreenState();
}

class _ChallanListScreenState extends ConsumerState<ChallanListScreen> {
  bool _paidTab = false;
  bool _searching = false;
  String _query = '';
  final _searchCtrl = TextEditingController();

  // One per tab, because their sensible defaults differ: what is outstanding
  // is read worst-first, what has been paid is read as history.
  ChallanSort _unpaidSort = ChallanSort.amount;
  ChallanSort _paidSort = ChallanSort.newest;

  ChallanSort get _sort => _paidTab ? _paidSort : _unpaidSort;

  void _setSort(ChallanSort v) => setState(() {
    if (_paidTab) {
      _paidSort = v;
    } else {
      _unpaidSort = v;
    }
  });

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  bool _matches(String truckNo) {
    if (_query.trim().isEmpty) return true;
    final q = _query.replaceAll(RegExp(r'\s+'), '').toLowerCase();
    return truckNo.replaceAll(RegExp(r'\s+'), '').toLowerCase().contains(q);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final state = ref.watch(challanControllerProvider);
    final summary = state.summary;

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.pop(),
        ),
        title: _searching
            ? TextField(
                controller: _searchCtrl,
                autofocus: true,
                onChanged: (v) => setState(() => _query = v),
                style: context.text.body.copyWith(color: c.text),
                decoration: const InputDecoration(
                  hintText: 'Lorry number',
                  filled: false,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  contentPadding: EdgeInsets.zero,
                ),
              )
            : const Text('Challans'),
        actions: [
          IconButton(
            tooltip: _searching ? 'Close search' : 'Search',
            icon: Icon(_searching ? Icons.close : Icons.search),
            onPressed: () => setState(() {
              _searching = !_searching;
              if (!_searching) {
                _query = '';
                _searchCtrl.clear();
              }
            }),
          ),
          if (!_searching)
            IconButton(
              tooltip: 'Check challans',
              icon: const Icon(Icons.refresh),
              onPressed: () => context.push('/challans/sync'),
            ),
        ],
      ),
      body: RefreshIndicator(
        color: c.primary,
        backgroundColor: c.surface2,
        onRefresh: () => ref.read(challanControllerProvider.notifier).refresh(),
        child: _body(context, state, summary),
      ),
    );
  }

  Widget _body(
    BuildContext context,
    ChallanState state,
    FleetChallanSummary? s,
  ) {
    // Only a cold start with nothing cached gets an error screen. With data in
    // hand, a failed refresh is a staleness note — see the offline chip.
    if (s == null && state.error != null) {
      return ListView(
        children: [
          SizedBox(
            height: MediaQuery.sizeOf(context).height * 0.7,
            child: ErrorState(
              message: "Couldn't load challans",
              detail: state.error!.status == null
                  ? null
                  : 'Error ${state.error!.status} · ${timeOfDay(DateTime.now())} IST',
              onRetry: () =>
                  ref.read(challanControllerProvider.notifier).refresh(),
            ),
          ),
        ],
      );
    }

    if (s == null) return const _LoadingSkeleton();

    return ListView(
      padding: const EdgeInsets.fromLTRB(
        Space.gutter,
        0,
        Space.gutter,
        Space.s8 * 2,
      ),
      children: [
        if (state.offline && state.fetchedAt != null) ...[
          Align(
            alignment: Alignment.centerLeft,
            child: StaleChip(fetchedAt: state.fetchedAt!),
          ),
          const SizedBox(height: Space.s3),
        ],
        ..._content(context, state, s),
      ],
    );
  }

  List<Widget> _content(
    BuildContext context,
    ChallanState state,
    FleetChallanSummary s,
  ) {
    // F1-12 — the two states that are not "no results".
    if (s.nothingChecked) return [_NothingChecked(summary: s)];
    if (s.allClear && !_paidTab) {
      return [
        _AllClear(summary: s),
        const SizedBox(height: Space.s6),
        _Tabs(
          paid: _paidTab,
          unpaidCount: s.pendingCount,
          paidCount: s.allPaid.length,
          onChanged: (v) => setState(() => _paidTab = v),
        ),
      ];
    }

    return [
      _paidTab ? _PaidSummaryCard(summary: s) : _PendingSummaryCard(summary: s),
      const SizedBox(height: Space.s4 - 2),
      _Tabs(
        paid: _paidTab,
        unpaidCount: s.pendingCount,
        paidCount: s.allPaid.length,
        onChanged: (v) => setState(() => _paidTab = v),
      ),
      const SizedBox(height: Space.s3),
      _SortBar(sort: _sort, onChanged: _setSort),
      const SizedBox(height: Space.s2),
      if (_paidTab)
        ..._paidList(context, s)
      else
        ..._unpaidList(context, state, s),
    ];
  }

  List<Widget> _unpaidList(
    BuildContext context,
    ChallanState state,
    FleetChallanSummary s,
  ) {
    final groups = s
        .withPendingSorted(_unpaidSort)
        .where((t) => _matches(t.truckNo))
        .toList();
    if (groups.isEmpty) {
      return [
        SizedBox(
          height: 320,
          child: EmptyState(
            icon: Icons.search_off,
            title: _query.isEmpty ? 'No unpaid challans' : 'No lorry matches',
            body: _query.isEmpty
                ? 'Nothing outstanding across the lorries you have checked.'
                : 'Nothing in your fleet matches "$_query".',
            action: _query.isEmpty
                ? null
                : OutlinedButton(
                    onPressed: () => setState(() {
                      _query = '';
                      _searchCtrl.clear();
                    }),
                    child: const Text('Clear search'),
                  ),
          ),
        ),
      ];
    }

    final c = context.colors;
    final t = context.text;
    final out = <Widget>[];

    for (final truck in groups) {
      out.add(
        Padding(
          padding: const EdgeInsets.only(top: Space.s5, bottom: Space.s2),
          child: Row(
            children: [
              Text(truck.truckNo, style: t.plate.copyWith(color: c.text)),
              const SizedBox(width: Space.s2),
              FreshnessChip(
                truck: truck,
                syncing: state.syncing.contains(truck.truckNo),
              ),
              const Spacer(),
              Text(
                truck.pendingAmount.format(),
                style: t.label
                    .copyWith(color: c.danger, fontWeight: FontWeight.w600)
                    .tnum,
              ),
            ],
          ),
        ),
      );

      for (final challan in truck.unpaid) {
        out.add(
          Padding(
            padding: const EdgeInsets.only(bottom: Space.s2),
            child: ChallanCard(
              challan: challan,
              onTap: () =>
                  showChallanDetail(context, truck: truck, challan: challan),
            ),
          ),
        );
      }
    }
    return out;
  }

  List<Widget> _paidList(BuildContext context, FleetChallanSummary s) {
    final rows = s
        .allPaidSorted(_paidSort)
        .where((r) => _matches(r.$1.truckNo))
        .toList();
    if (rows.isEmpty) {
      return [
        const SizedBox(
          height: 320,
          // Deliberately not celebratory. Unlike All Clear, an empty paid list
          // is not good news — it is simply no record.
          child: EmptyState(
            icon: Icons.description_outlined,
            title: 'No paid challan history',
            body: 'Your fleet has no previous paid challans on record.',
          ),
        ),
      ];
    }
    return [
      for (final (truck, challan) in rows)
        Padding(
          padding: const EdgeInsets.only(bottom: Space.s2 + 2),
          child: ChallanCard(
            challan: challan,
            truckNo: truck.truckNo,
            dimmed: true,
            onTap: () =>
                showChallanDetail(context, truck: truck, challan: challan),
          ),
        ),
    ];
  }
}

/// The order, stated and tappable. Same shape as the documents list, so the
/// two screens teach each other.
class _SortBar extends StatelessWidget {
  const _SortBar({required this.sort, required this.onChanged});

  final ChallanSort sort;
  final ValueChanged<ChallanSort> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return Row(
      children: [
        PopupMenuButton<ChallanSort>(
          initialValue: sort,
          tooltip: 'Sort',
          position: PopupMenuPosition.under,
          color: c.surface3,
          onSelected: onChanged,
          itemBuilder: (_) => [
            for (final o in ChallanSort.values)
              PopupMenuItem(
                value: o,
                child: Text(
                  o.label,
                  style: t.body.copyWith(color: o == sort ? c.primary : c.text),
                ),
              ),
          ],
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(sort.label, style: t.caption.copyWith(color: c.textDim)),
              const SizedBox(width: 3),
              Icon(Icons.unfold_more, size: 13, color: c.textDim),
            ],
          ),
        ),
      ],
    );
  }
}

class _Tabs extends StatelessWidget {
  const _Tabs({
    required this.paid,
    required this.unpaidCount,
    required this.paidCount,
    required this.onChanged,
  });

  final bool paid;
  final int unpaidCount;
  final int paidCount;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;

    Widget seg(bool isPaid, String label, int count) {
      final on = isPaid == paid;
      return Expanded(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => onChanged(isPaid),
          child: Container(
            height: 38,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: on
                  ? (c.isLight ? c.surface1 : c.surface3)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              '$label  $count',
              style: t.label
                  .copyWith(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: on ? c.text : c.textMuted,
                  )
                  .tnum,
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: c.surface2,
        borderRadius: Radii.controlBorder,
      ),
      child: Row(
        children: [
          seg(false, 'Unpaid', unpaidCount),
          seg(true, 'Paid', paidCount),
        ],
      ),
    );
  }
}

/// F1-03. The one place red is spent at size.
class _PendingSummaryCard extends StatelessWidget {
  const _PendingSummaryCard({required this.summary});

  final FleetChallanSummary summary;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return Container(
      padding: const EdgeInsets.all(Space.s4),
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: Radii.cardBorder,
        border: Border.all(color: c.danger.withValues(alpha: 0.26)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Pending across the fleet',
                  style: t.label.copyWith(color: c.textMuted),
                ),
              ),
              Icon(Icons.warning_amber_rounded, size: 18, color: c.danger),
            ],
          ),
          const SizedBox(height: 5),
          Text(
            summary.totalPending.format(),
            style: t.display.copyWith(color: c.danger).tnum,
          ),
          const SizedBox(height: Space.s3 + 1),
          Divider(height: 1, color: c.border),
          const SizedBox(height: Space.s3 - 2),
          StatRow(
            items: [
              ('${summary.pendingCount}', 'challans'),
              ('${summary.affectedCount} of ${summary.fleetSize}', 'lorries'),
              if (summary.oldest != null)
                (shortDate(summary.oldest!), 'oldest'),
            ],
          ),
        ],
      ),
    );
  }
}

class _PaidSummaryCard extends StatelessWidget {
  const _PaidSummaryCard({required this.summary});

  final FleetChallanSummary summary;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final rows = summary.allPaid;
    final total = Money.sum(rows.map((r) => r.$2.amount));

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
          Row(
            children: [
              Expanded(
                child: Text(
                  'Paid, on record',
                  style: t.label.copyWith(color: c.textMuted),
                ),
              ),
              Icon(Icons.check_circle_outline, size: 18, color: c.success),
            ],
          ),
          const SizedBox(height: 5),
          Text(total.format(), style: t.display.copyWith(color: c.text).tnum),
          const SizedBox(height: Space.s3 + 1),
          Divider(height: 1, color: c.border),
          const SizedBox(height: Space.s3 - 2),
          StatRow(items: [('${rows.length}', 'challans')]),
        ],
      ),
    );
  }
}

/// Good news shown as good news, matching the web page's tone.
class _AllClear extends StatelessWidget {
  const _AllClear({required this.summary});

  final FleetChallanSummary summary;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return Padding(
      padding: const EdgeInsets.only(top: 56),
      child: Column(
        children: [
          Container(
            width: 104,
            height: 104,
            decoration: BoxDecoration(
              color: c.tint(c.primary),
              shape: BoxShape.circle,
              border: Border.all(color: c.primary.withValues(alpha: 0.28)),
            ),
            child: Icon(Icons.check_circle_outline, size: 46, color: c.primary),
          ),
          const SizedBox(height: Space.s6),
          Text('All clear', style: t.titleL.copyWith(color: c.text)),
          const SizedBox(height: Space.s2 + 2),
          Text(
            'No pending challans across your entire fleet.',
            textAlign: TextAlign.center,
            style: t.body.copyWith(color: c.textMuted, height: 1.55),
          ),
          const SizedBox(height: Space.s6),
          Container(
            height: 30,
            padding: const EdgeInsets.symmetric(horizontal: 15),
            decoration: BoxDecoration(
              color: c.tint(c.success),
              borderRadius: Radii.pillBorder,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.verified_user_outlined, size: 13, color: c.success),
                const SizedBox(width: 7),
                Text(
                  'FLEET CHALLAN COMPLIANT',
                  style: t.caption.copyWith(
                    color: c.success,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.9,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: Space.s6 + 4),
          Text(
            'All ${summary.checkedCount} lorries checked in the last 30 days',
            style: t.caption.copyWith(color: c.textDim),
          ),
        ],
      ),
    );
  }
}

/// Not empty — blocked, and it says by what. Telling the user "no challans"
/// when the lookup has never been able to run would be a lie.
class _NothingChecked extends ConsumerWidget {
  const _NothingChecked({required this.summary});

  final FleetChallanSummary summary;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = context.text;
    final blocked = summary.needIdentityCount;
    final ready = summary.fleetSize - blocked;

    // "We haven't looked up challans for any of your lorries" is the wrong
    // sentence when there are no lorries, and the button under it starts a
    // fleet-wide lookup that bills per vehicle -- against a fleet of nothing.
    final noFleet = summary.fleetSize == 0;

    return Padding(
      padding: const EdgeInsets.only(top: 44),
      child: Column(
        children: [
          Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              color: c.surface2,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Icon(
              noFleet
                  ? Icons.local_shipping_outlined
                  : Icons.receipt_long_outlined,
              size: 32,
              color: c.textDim,
            ),
          ),
          const SizedBox(height: Space.s5),
          Text(
            noFleet ? 'No lorries yet' : 'Nothing checked yet',
            style: t.titleM.copyWith(color: c.text),
          ),
          const SizedBox(height: Space.s2),
          Text(
            noFleet
                ? 'Add a lorry and its challans will be checked here.'
                : "We haven't looked up challans for any of your lorries.",
            textAlign: TextAlign.center,
            style: t.body.copyWith(color: c.textMuted, height: 1.55),
          ),
          if (!noFleet) const SizedBox(height: Space.s6 - 2),
          if (blocked > 0)
            Container(
              padding: const EdgeInsets.all(Space.s4),
              decoration: BoxDecoration(
                color: c.card,
                borderRadius: Radii.cardBorder,
                border: Border.all(color: c.warning.withValues(alpha: 0.28)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.warning_amber_rounded, size: 18, color: c.warning),
                  const SizedBox(width: Space.s2 + 2),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '$blocked ${blocked == 1 ? 'lorry needs' : 'lorries need'} a detail first',
                          style: t.bodyStrong.copyWith(color: c.text),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'A challan lookup needs the chassis and engine number. '
                          'An RC sync fills both in.',
                          style: t.caption.copyWith(
                            color: c.textMuted,
                            height: 1.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          if (!noFleet) ...[
            const SizedBox(height: Space.s3 + 2),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: () => context.push('/challans/sync'),
                child: Text(
                  blocked > 0
                      ? 'Set up $blocked ${blocked == 1 ? 'lorry' : 'lorries'}'
                      : 'Check all lorries',
                ),
              ),
            ),
          ],
          if (ready > 0) ...[
            const SizedBox(height: Space.s3),
            Text(
              '$ready ${ready == 1 ? 'lorry already has' : 'lorries already have'} '
              'theirs and can be checked now.',
              textAlign: TextAlign.center,
              style: t.caption.copyWith(color: c.textDim, height: 1.5),
            ),
          ],
        ],
      ),
    );
  }
}

class _LoadingSkeleton extends StatelessWidget {
  const _LoadingSkeleton();

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        Space.gutter,
        0,
        Space.gutter,
        Space.s8,
      ),
      children: [
        const SkeletonBox(width: double.infinity, height: 132, radius: 12),
        const SizedBox(height: Space.s4),
        const SkeletonBox(width: double.infinity, height: 44, radius: 10),
        const SizedBox(height: Space.s5),
        for (var i = 0; i < 4; i++) ...[
          Row(
            children: const [
              SkeletonBox(width: 116, height: 15),
              Spacer(),
              SkeletonBox(width: 68, height: 15),
            ],
          ),
          const SizedBox(height: Space.s2 + 2),
          const SkeletonBox(width: double.infinity, height: 74, radius: 12),
          const SizedBox(height: Space.s4),
        ],
      ],
    );
  }
}
