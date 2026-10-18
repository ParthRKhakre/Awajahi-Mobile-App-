import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/time/ist.dart';
import '../../../ui/widgets/states.dart';
import '../inventory_actions.dart';
import '../inventory_controller.dart';
import '../models/inventory.dart';
import '../widgets/inventory_bits.dart';
import 'inventory_extra_screens.dart';

/// Phase 11 — the register, the checks and the handovers, behind one screen.
///
/// Three tabs rather than three entries on More, because they are three views
/// of one question: is what should be on the lorry actually on the lorry. The
/// register is first because it is the one that tells somebody what to do next.
class InventoryScreen extends ConsumerStatefulWidget {
  const InventoryScreen({super.key});

  @override
  ConsumerState<InventoryScreen> createState() => _InventoryScreenState();
}

class _InventoryScreenState extends ConsumerState<InventoryScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 3, vsync: this);
  final _search = TextEditingController();

  @override
  void dispose() {
    _tabs.dispose();
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final state = ref.watch(inventoryProvider);

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.pop(),
        ),
        title: const Text('Inventory'),
        // F-161.
        actions: [
          IconButton(
            tooltip: 'Checklists',
            icon: const Icon(Icons.checklist),
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute(builder: (_) => const ChecklistsScreen()),
            ),
          ),
          IconButton(
            tooltip: 'History',
            icon: const Icon(Icons.history),
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute(builder: (_) => const InventoryHistoryScreen()),
            ),
          ),
        ],
        bottom: TabBar(
          controller: _tabs,
          tabs: [
            const Tab(text: 'Lorries'),
            Tab(text: 'Checks (${state.audits.length})'),
            Tab(text: 'Handovers (${state.handovers.length})'),
          ],
        ),
      ),
      body: RefreshIndicator(
        color: c.primary,
        backgroundColor: c.surface2,
        onRefresh: () => ref.read(inventoryProvider.notifier).refresh(),
        child: _body(state),
      ),
    );
  }

  Widget _body(InventoryState state) {
    const pad = EdgeInsets.fromLTRB(
      Space.gutter,
      Space.s3,
      Space.gutter,
      Space.s8,
    );

    if (state.loading && !state.hasData) {
      return ListView(
        padding: pad,
        children: const [
          SkeletonBox(width: double.infinity, height: 92, radius: 12),
          SizedBox(height: Space.s2),
          SkeletonBox(width: double.infinity, height: 72, radius: 12),
          SizedBox(height: Space.s2),
          SkeletonBox(width: double.infinity, height: 72, radius: 12),
        ],
      );
    }

    if (state.failed && !state.hasData) {
      return ListView(
        padding: pad,
        children: [
          SizedBox(
            height: MediaQuery.sizeOf(context).height * 0.5,
            child: ErrorState(
              message: "Couldn't load the inventory",
              onRetry: () => ref.read(inventoryProvider.notifier).refresh(),
            ),
          ),
        ],
      );
    }

    return TabBarView(
      controller: _tabs,
      children: [
        _VehiclesTab(state: state, search: _search, padding: pad),
        _ChecksTab(state: state, padding: pad),
        _HandoversTab(state: state, padding: pad),
      ],
    );
  }
}

class _StaleHeader extends StatelessWidget {
  const _StaleHeader({required this.state});

  final InventoryState state;

  @override
  Widget build(BuildContext context) {
    if (!state.offline || state.fetchedAt == null) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s3),
      child: Align(
        alignment: Alignment.centerLeft,
        child: StaleChip(fetchedAt: state.fetchedAt!),
      ),
    );
  }
}

// ── lorries ─────────────────────────────────────────────────────────────────

class _VehiclesTab extends ConsumerStatefulWidget {
  const _VehiclesTab({
    required this.state,
    required this.search,
    required this.padding,
  });

  final InventoryState state;
  final TextEditingController search;
  final EdgeInsets padding;

  @override
  ConsumerState<_VehiclesTab> createState() => _VehiclesTabState();
}

class _VehiclesTabState extends ConsumerState<_VehiclesTab> {
  InventoryState get state => widget.state;
  TextEditingController get search => widget.search;
  EdgeInsets get padding => widget.padding;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;

    if (state.vehicles.isEmpty) {
      return ListView(
        padding: padding,
        children: [
          SizedBox(
            height: MediaQuery.sizeOf(context).height * 0.5,
            child: const EmptyState(
              icon: Icons.local_shipping_outlined,
              title: 'No lorries of your own',
              // The filter, said plainly. An owner running twelve hired
              // lorries and one of their own would otherwise read an empty
              // register as the screen being broken.
              body:
                  'This register covers lorries the company owns. Hired and '
                  'market lorries are not listed, because their kit is not '
                  "the company's to count.",
            ),
          ),
        ],
      );
    }

    final query = search.text.trim().toLowerCase();
    final rows = state.sortedVehicles
        .where((v) => query.isEmpty || v.truckNo.toLowerCase().contains(query))
        .toList();

    return ListView(
      padding: padding,
      children: [
        _StaleHeader(state: state),
        if (state.dashboard != null) ...[
          _KpiCard(dashboard: state.dashboard!),
          const SizedBox(height: Space.s3),
        ],
        TextField(
          controller: search,
          onChanged: (_) => setState(() {}),
          textCapitalization: TextCapitalization.characters,
          decoration: InputDecoration(
            hintText: 'Find a lorry',
            prefixIcon: const Icon(Icons.search, size: 20),
            isDense: true,
            filled: true,
            fillColor: c.surface2,
            border: const OutlineInputBorder(
              borderRadius: Radii.controlBorder,
              borderSide: BorderSide.none,
            ),
          ),
        ),
        const SizedBox(height: Space.s3),
        if (rows.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: Space.s6),
            child: Text(
              'No lorry matches "${search.text.trim()}".',
              style: t.body.copyWith(color: c.textMuted),
              textAlign: TextAlign.center,
            ),
          ),
        for (final v in rows) ...[
          _VehicleRow(vehicle: v),
          const SizedBox(height: Space.s2),
        ],
        const SizedBox(height: Space.s2),
        Text(
          'Lorries the company owns. Hired and market lorries are not counted '
          'here.',
          style: t.caption.copyWith(color: c.textDim),
        ),
      ],
    );
  }
}

class _KpiCard extends StatelessWidget {
  const _KpiCard({required this.dashboard});

  final InventoryDashboard dashboard;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final k = dashboard.kpis;

    return InventoryCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: InventoryStat(
                  value: '${k.auditedThisMonth}/${k.totalVehicles}',
                  label: 'Checked this month',
                  // The honest headline. The server's compliance_pct divides
                  // by the whole fleet, so it reads as condition and is
                  // really coverage — which this figure says outright.
                  footnote: k.pendingAudits > 0
                      ? '${k.pendingAudits} still to walk round'
                      : 'All done',
                ),
              ),
              Expanded(
                child: InventoryStat(
                  value: '${k.missingItemsCount}',
                  label: 'Items missing',
                  colour: k.missingItemsCount > 0 ? c.danger : null,
                ),
              ),
              Expanded(
                child: InventoryStat(
                  value: '${k.damagedItemsCount}',
                  label: 'Items damaged',
                  colour: k.damagedItemsCount > 0 ? c.warning : null,
                ),
              ),
            ],
          ),
          if (k.pctIsMeaningful) ...[
            const SizedBox(height: Space.s3),
            Text(
              '${k.compliancePct}% of the fleet came through its last check '
              'clean.',
              style: t.caption.copyWith(color: c.textMuted),
            ),
          ],
          if (dashboard.frequentlyMissing.isNotEmpty) ...[
            const SizedBox(height: Space.s3),
            Text(
              'Most often short',
              style: t.eyebrow.copyWith(color: c.textDim),
            ),
            const SizedBox(height: Space.s2),
            Wrap(
              spacing: Space.s2,
              runSpacing: Space.s2,
              children: [
                for (final m in dashboard.frequentlyMissing.take(5))
                  InventoryPill(
                    label: '${m.name} · ${m.count}',
                    colour: c.danger,
                  ),
              ],
            ),
          ],
          if (dashboard.repeatDefaulters.isNotEmpty) ...[
            const SizedBox(height: Space.s3),
            Text(
              // What the server means by it, since "repeat defaulter" on its
              // own invites the reader to guess.
              'Flagged in two of their last three checks: '
              '${dashboard.repeatDefaulters.map((d) => d.truckNo).join(', ')}.',
              style: t.caption.copyWith(color: c.warning),
            ),
          ],
        ],
      ),
    );
  }
}

class _VehicleRow extends ConsumerWidget {
  const _VehicleRow({required this.vehicle});

  final VehicleRegisterRow vehicle;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = context.text;
    final colour = ratingColour(context, vehicle.compliance);

    return InventoryCard(
      onTap: () => showVehicleActions(context, ref, vehicle),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  vehicle.truckNo,
                  style: t.bodyStrong.copyWith(color: c.text).tnum,
                ),
                const SizedBox(height: 2),
                Text(
                  vehicle.lastAuditLabel,
                  style: t.caption.copyWith(color: c.textMuted),
                ),
                const SizedBox(height: 2),
                Text(
                  vehicle.hasTemplate
                      ? '${vehicle.templateName} · '
                            '${vehicle.templateItems} items'
                      : 'No checklist assigned',
                  style: t.caption.copyWith(
                    color: vehicle.hasTemplate ? c.textDim : c.warning,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          const SizedBox(width: Space.s2),
          InventoryPill(label: vehicle.compliance.label, colour: colour),
        ],
      ),
    );
  }
}

// ── checks ──────────────────────────────────────────────────────────────────

class _ChecksTab extends ConsumerWidget {
  const _ChecksTab({required this.state, required this.padding});

  final InventoryState state;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (state.audits.isEmpty) {
      return ListView(
        padding: padding,
        children: [
          SizedBox(
            height: MediaQuery.sizeOf(context).height * 0.5,
            child: const EmptyState(
              icon: Icons.checklist_outlined,
              title: 'No checks yet',
              body:
                  'Open a lorry from the Lorries tab and start a check. It '
                  'works with no signal and sends itself when you have one.',
            ),
          ),
        ],
      );
    }

    return ListView(
      padding: padding,
      children: [
        _StaleHeader(state: state),
        for (final a in state.audits) ...[
          _AuditRow(audit: a),
          const SizedBox(height: Space.s2),
        ],
      ],
    );
  }
}

class _AuditRow extends StatelessWidget {
  const _AuditRow({required this.audit});

  final InventoryAudit audit;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;

    return InventoryCard(
      onTap: () => context.push('/inventory/audit/${audit.auditId}'),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        audit.truckNo,
                        style: t.bodyStrong.copyWith(color: c.text).tnum,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (audit.isDraft) ...[
                      const SizedBox(width: Space.s2),
                      InventoryPill(label: 'Draft', colour: c.textDim),
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  audit.auditDate == null
                      ? 'No date'
                      : shortDate(audit.auditDate!),
                  style: t.caption.copyWith(color: c.textMuted),
                ),
                const SizedBox(height: 2),
                Text(
                  // Items, not units — the server's totals count lines. The
                  // units figure is on the detail screen, where there is room
                  // to say which line they came off.
                  audit.exceptionCount == 0
                      ? 'Everything present'
                      : '${audit.exceptionCount} of ${audit.items.length} '
                            'items need attention',
                  style: t.caption.copyWith(
                    color: audit.exceptionCount == 0 ? c.textDim : c.warning,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: Space.s2),
          InventoryPill(
            label: audit.compliance.label,
            colour: ratingColour(context, audit.compliance),
          ),
        ],
      ),
    );
  }
}

// ── handovers ───────────────────────────────────────────────────────────────

class _HandoversTab extends ConsumerWidget {
  const _HandoversTab({required this.state, required this.padding});

  final InventoryState state;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (state.handovers.isEmpty) {
      return ListView(
        padding: padding,
        children: [
          SizedBox(
            height: MediaQuery.sizeOf(context).height * 0.5,
            child: const EmptyState(
              icon: Icons.swap_horiz,
              title: 'No handovers yet',
              body:
                  'When a lorry changes driver, record what went across with '
                  'it. Both drivers sign on the phone.',
            ),
          ),
        ],
      );
    }

    return ListView(
      padding: padding,
      children: [
        _StaleHeader(state: state),
        for (final h in state.handovers) ...[
          _HandoverRow(handover: h),
          const SizedBox(height: Space.s2),
        ],
      ],
    );
  }
}

class _HandoverRow extends StatelessWidget {
  const _HandoverRow({required this.handover});

  final DriverHandover handover;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;

    final colour = handover.isClosed
        ? c.success
        : handover.outgoingSigned
        ? c.warning
        : c.textDim;

    return InventoryCard(
      onTap: () => context.push('/inventory/handover/${handover.handoverId}'),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  handover.truckNo,
                  style: t.bodyStrong.copyWith(color: c.text).tnum,
                ),
                const SizedBox(height: 2),
                Text(
                  '${handover.outgoingLabel} → ${handover.incomingLabel}',
                  style: t.caption.copyWith(color: c.textMuted),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(
                  handover.handoverDate == null
                      ? handover.statusLabel
                      : '${shortDate(handover.handoverDate!)} · '
                            '${handover.statusLabel}',
                  style: t.caption.copyWith(color: c.textDim),
                ),
              ],
            ),
          ),
          const SizedBox(width: Space.s2),
          if (handover.missingItemsCount > 0)
            InventoryPill(
              label: '${handover.missingItemsCount} missing',
              colour: c.danger,
            )
          else
            InventoryPill(label: handover.statusLabel, colour: colour),
        ],
      ),
    );
  }
}
