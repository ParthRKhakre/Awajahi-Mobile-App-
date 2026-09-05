import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/time/ist.dart';
import '../../../ui/widgets/states.dart';
import '../compliance_controller.dart';
import '../models/compliance.dart';
import '../widgets/compliance_bits.dart';

/// Board 22 — F2-01, F2-02.
///
/// Sorted by consequence, not by plate: expired first, then soonest expiry,
/// then everything else. The extra line on an expired lorry — "currently on
/// trip AWJ-2026-0182" — is what turns a list into an action.
class ComplianceDashboardScreen extends ConsumerWidget {
  const ComplianceDashboardScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final state = ref.watch(complianceControllerProvider);
    final fleet = state.fleet;

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        // This is a tab root now, so there is usually nothing behind it. The
        // arrow survives for the case where a drill-down pushed it.
        leading: context.canPop()
            ? IconButton(
                tooltip: 'Back',
                icon: const Icon(Icons.arrow_back),
                onPressed: () => context.pop(),
              )
            : null,
        title: const Text('Compliance'),
        actions: [
          IconButton(
            tooltip: 'Expiring soon',
            icon: const Icon(Icons.notifications_none),
            onPressed: () => context.push('/compliance/expiring'),
          ),
        ],
      ),
      body: RefreshIndicator(
        color: c.primary,
        backgroundColor: c.surface2,
        onRefresh: () =>
            ref.read(complianceControllerProvider.notifier).refresh(),
        child: _body(context, ref, state, fleet),
      ),
    );
  }

  Widget _body(
    BuildContext context,
    WidgetRef ref,
    ComplianceState state,
    FleetCompliance? fleet,
  ) {
    if (fleet == null && state.error != null) {
      return ListView(
        children: [
          SizedBox(
            height: MediaQuery.sizeOf(context).height * 0.7,
            child: ErrorState(
              message: "Couldn't load compliance",
              onRetry: () =>
                  ref.read(complianceControllerProvider.notifier).refresh(),
            ),
          ),
        ],
      );
    }

    if (fleet == null) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(
          Space.gutter,
          0,
          Space.gutter,
          Space.s8 * 2,
        ),
        children: const [
          SkeletonBox(width: double.infinity, height: 70, radius: 12),
          SizedBox(height: Space.s4),
          SkeletonBox(width: double.infinity, height: 110, radius: 12),
          SizedBox(height: Space.s3),
          SkeletonBox(width: double.infinity, height: 110, radius: 12),
        ],
      );
    }

    if (fleet.trucks.isEmpty) {
      return ListView(
        children: const [
          SizedBox(
            height: 480,
            child: EmptyState(
              icon: Icons.local_shipping_outlined,
              title: 'No lorries yet',
              body: 'Add a lorry and its paperwork will be tracked here.',
            ),
          ),
        ],
      );
    }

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
        ComplianceCounters(fleet: fleet),
        const SizedBox(height: Space.s4 - 2),
        for (final truck in fleet.sorted) ...[
          _TruckCard(truck: truck),
          const SizedBox(height: Space.s2 + 2),
        ],
      ],
    );
  }
}

class _TruckCard extends StatelessWidget {
  const _TruckCard({required this.truck});

  final TruckCompliance truck;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final worst = truck.worst;
    final colour = expiryColour(context, worst);
    final urgent = truck.mostUrgent;

    // Only expired and expiring lorries earn a coloured border. A green
    // outline on every valid lorry would make the two that matter invisible.
    final outlined = worst == ExpiryState.expired || worst == ExpiryState.soon;

    return Material(
      color: c.card,
      borderRadius: Radii.cardBorder,
      child: InkWell(
        onTap: () =>
            context.push('/compliance/${Uri.encodeComponent(truck.truckNo)}'),
        borderRadius: Radii.cardBorder,
        child: Container(
          padding: const EdgeInsets.all(Space.s3 + 1),
          decoration: BoxDecoration(
            borderRadius: Radii.cardBorder,
            border: Border.all(
              color: outlined ? colour.withValues(alpha: 0.30) : c.border,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(truck.truckNo, style: t.plate.copyWith(color: c.text)),
                  const Spacer(),
                  _WorstBadge(truck: truck),
                ],
              ),
              const SizedBox(height: Space.s3 - 1),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final d in truck.dates.where((d) => d.isRecorded))
                    ExpiryBadge(entry: d, compact: true),
                  if (truck.recorded.isEmpty)
                    Text(
                      'Nothing on record yet',
                      style: t.caption.copyWith(color: c.textDim),
                    ),
                ],
              ),
              if (truck.blacklisted || urgent != null) ...[
                const SizedBox(height: Space.s3 - 1),
                Divider(height: 1, color: c.border),
                const SizedBox(height: Space.s2 + 2),
                Row(
                  children: [
                    Icon(
                      truck.blacklisted
                          ? Icons.block
                          : Icons.warning_amber_rounded,
                      size: 14,
                      color: truck.blacklisted ? c.danger : colour,
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        truck.blacklisted
                            ? 'Blacklisted by the RTO'
                            : '${urgent!.doc.label} · ${urgent.label}',
                        style: t.caption
                            .copyWith(
                              color: truck.blacklisted ? c.danger : colour,
                            )
                            .tnum,
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _WorstBadge extends StatelessWidget {
  const _WorstBadge({required this.truck});

  final TruckCompliance truck;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final worst = truck.worst;
    final colour = expiryColour(context, worst);

    final (label, icon) = switch (worst) {
      ExpiryState.expired => ('Expired', Icons.warning_amber_rounded),
      ExpiryState.soon => (truck.mostUrgent!.label, Icons.schedule),
      ExpiryState.valid => ('All valid', Icons.check),
      // Not "valid" — unmeasured. Saying "all valid" about a lorry nobody has
      // checked is the one lie this screen must never tell.
      null => ('Not checked', Icons.help_outline),
    };

    return Container(
      height: 22,
      padding: const EdgeInsets.symmetric(horizontal: 9),
      decoration: BoxDecoration(
        color: c.tint(colour),
        borderRadius: Radii.pillBorder,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: colour),
          const SizedBox(width: 5),
          Text(
            label,
            style: t.caption
                .copyWith(
                  color: colour,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                )
                .tnum,
          ),
        ],
      ),
    );
  }
}
