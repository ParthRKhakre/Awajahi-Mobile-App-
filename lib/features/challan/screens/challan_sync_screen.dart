import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/time/ist.dart';
import '../challan_controller.dart';
import '../models/challan.dart';

/// Board 28 — F1-05, F1-08, F1-09.
///
/// Every provider call costs money, so nothing here spends one without saying
/// so first. Two separate server limits are at work and they are not the same
/// thing: `COMPLIANCE_CHALLAN_CACHE_DAYS` (30) decides when a normal check
/// re-fetches, and `COMPLIANCE_CHALLAN_FORCE_MIN_HRS` (24) caps how often
/// `?force=true` may override it.
class ChallanSyncScreen extends ConsumerWidget {
  const ChallanSyncScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = context.text;
    final state = ref.watch(challanControllerProvider);
    final summary = state.summary;

    final trucks = summary?.trucks ?? const <TruckChallans>[];
    final due = trucks
        .where((x) => !x.needsIdentity && (x.neverChecked || x.isStale))
        .toList();

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.pop(),
        ),
        title: const Text('Check challans'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          Space.gutter,
          0,
          Space.gutter,
          Space.s8,
        ),
        children: [
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: Space.s3,
              vertical: 11,
            ),
            decoration: BoxDecoration(
              color: c.surface1,
              borderRadius: Radii.controlBorder,
              border: Border.all(color: c.border),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.schedule, size: 18, color: c.textDim),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                    'Results are cached for 30 days. Re-checking sooner costs '
                    'a paid lookup.',
                    style: t.caption.copyWith(color: c.textMuted, height: 1.5),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: Space.s4),
          Container(
            decoration: BoxDecoration(
              color: c.card,
              borderRadius: Radii.cardBorder,
              border: Border.all(color: c.border),
            ),
            padding: const EdgeInsets.symmetric(horizontal: Space.s3 + 2),
            child: Column(
              children: [
                for (var i = 0; i < trucks.length; i++)
                  _TruckRow(
                    truck: trucks[i],
                    syncing: state.syncing.contains(trucks[i].truckNo),
                    last: i == trucks.length - 1,
                  ),
                if (trucks.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: Space.s6),
                    child: Text(
                      'No lorries in your fleet yet.',
                      style: t.body.copyWith(color: c.textMuted),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
      bottomNavigationBar: due.isEmpty
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(
                  Space.gutter,
                  0,
                  Space.gutter,
                  Space.s3,
                ),
                child: FilledButton(
                  // Counts what it will actually do. A "Sync All" that quietly
                  // re-checks fresh lorries is how an API bill gets discovered.
                  onPressed: state.syncing.isNotEmpty
                      ? null
                      : () => _syncDue(context, ref, due.length),
                  child: Text(
                    'Check ${due.length} out-of-date '
                    '${due.length == 1 ? 'lorry' : 'lorries'}',
                  ),
                ),
              ),
            ),
    );
  }

  Future<void> _syncDue(BuildContext context, WidgetRef ref, int count) async {
    final messenger = ScaffoldMessenger.of(context);
    final result = await ref
        .read(challanControllerProvider.notifier)
        .syncStale();
    if (!context.mounted) return;

    final err = result.error;
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          err != null
              ? (result.done == 0
                    ? "Couldn't reach the server. Nothing was checked."
                    : 'Checked ${result.done} of $count, then lost the connection.')
              : 'Checked ${result.done} '
                    '${result.done == 1 ? 'lorry' : 'lorries'}.',
        ),
      ),
    );
  }
}

class _TruckRow extends ConsumerWidget {
  const _TruckRow({
    required this.truck,
    required this.syncing,
    required this.last,
  });

  final TruckChallans truck;
  final bool syncing;
  final bool last;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = context.text;

    final blocked = truck.needsIdentity;

    late final String subtitle;
    if (blocked) {
      subtitle = "No chassis number — can't check";
    } else if (syncing) {
      subtitle = 'Checking now…';
    } else if (truck.neverChecked) {
      subtitle = 'Never checked';
    } else {
      final days = DateTime.now().toUtc().difference(truck.lastChecked!).inDays;
      subtitle = truck.isStale
          ? 'Checked $days days ago · out of date'
          : 'Checked ${relativePhrase(truck.lastChecked!)}';
    }

    final leadColour = blocked
        ? c.textDim
        : syncing
        ? c.info
        : truck.isStale && !truck.neverChecked
        ? c.warning
        : c.textMuted;

    return Column(
      children: [
        InkWell(
          onTap: blocked
              ? () => context.push(
                  '/challans/identity/${Uri.encodeComponent(truck.truckNo)}',
                )
              : syncing
              ? null
              : () => _tap(context, ref),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: Space.s3),
            child: Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: leadColour.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: syncing
                      ? Padding(
                          padding: const EdgeInsets.all(10),
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: c.info,
                          ),
                        )
                      : Icon(
                          Icons.local_shipping_outlined,
                          size: 18,
                          color: leadColour,
                        ),
                ),
                const SizedBox(width: Space.s3),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        truck.truckNo,
                        style: t.plate.copyWith(
                          color: blocked ? c.textMuted : c.text,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: t.caption.copyWith(
                          color: syncing
                              ? c.info
                              : (truck.isStale &&
                                    !truck.neverChecked &&
                                    !blocked)
                              ? c.warning
                              : c.textDim,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: Space.s2),
                if (blocked)
                  Text(
                    'Add',
                    style: t.label.copyWith(
                      color: c.primary,
                      fontWeight: FontWeight.w600,
                    ),
                  )
                else if (syncing)
                  const SizedBox.shrink()
                else if (truck.pendingCount > 0)
                  Text(
                    truck.pendingAmount.format(),
                    style: t.label
                        .copyWith(color: c.danger, fontWeight: FontWeight.w600)
                        .tnum,
                  )
                else if (!truck.neverChecked)
                  Text('Clear', style: t.label.copyWith(color: c.success))
                else
                  Icon(Icons.chevron_right, size: 18, color: c.textDim),
              ],
            ),
          ),
        ),
        if (!last) Divider(height: 1, color: c.border),
      ],
    );
  }

  Future<void> _tap(BuildContext context, WidgetRef ref) async {
    // Still inside the 30-day window: a normal check would return the cached
    // result for free, so the only reason to be here is a forced re-check —
    // and that costs money and is capped at once per 24 hours.
    if (!truck.neverChecked && !truck.isStale) {
      final confirmed = await _confirmForce(context);
      if (confirmed != true || !context.mounted) return;
      await _run(context, ref, force: true);
      return;
    }
    await _run(context, ref, force: false);
  }

  Future<void> _run(
    BuildContext context,
    WidgetRef ref, {
    required bool force,
  }) async {
    final messenger = ScaffoldMessenger.of(context);
    final err = await ref
        .read(challanControllerProvider.notifier)
        .syncTruck(truck.truckNo, force: force);
    if (!context.mounted) return;
    if (err != null) {
      messenger.showSnackBar(SnackBar(content: Text(err.message)));
    }
  }

  Future<bool?> _confirmForce(BuildContext context) {
    return showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) {
        final c = ctx.colors;
        final t = ctx.text;
        return SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              Space.gutter,
              0,
              Space.gutter,
              Space.s4,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Check again already?',
                  style: t.titleM.copyWith(color: c.text),
                ),
                const SizedBox(height: 6),
                Text(
                  'This lorry was checked '
                  '${relativePhrase(truck.lastChecked!)} and the '
                  'result is still good for '
                  '${30 - DateTime.now().toUtc().difference(truck.lastChecked!).inDays} '
                  'more days.',
                  style: t.body.copyWith(color: c.textMuted, height: 1.55),
                ),
                const SizedBox(height: Space.s4 + 2),
                Container(
                  padding: const EdgeInsets.all(Space.s4),
                  decoration: BoxDecoration(
                    color: c.bg,
                    borderRadius: Radii.cardBorder,
                    border: Border.all(color: c.border),
                  ),
                  child: Column(
                    children: [
                      _kv(ctx, 'Lorry', truck.truckNo),
                      _kv(ctx, 'Last checked', longDate(truck.lastChecked!)),
                      _kv(
                        ctx,
                        'Found then',
                        truck.pendingCount == 0
                            ? 'Nothing pending'
                            : '${truck.pendingCount} challans · '
                                  '${truck.pendingAmount.format()}',
                        danger: truck.pendingCount > 0,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: Space.s3 + 2),
                Container(
                  padding: const EdgeInsets.all(Space.s3),
                  decoration: BoxDecoration(
                    color: c.tint(c.warning),
                    borderRadius: Radii.controlBorder,
                    border: Border.all(
                      color: c.warning.withValues(alpha: 0.30),
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.warning_amber_rounded,
                        size: 18,
                        color: c.warning,
                      ),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Text(
                          'A forced re-check spends a paid lookup, and you can '
                          'only do it once every 24 hours per lorry.',
                          style: t.caption.copyWith(
                            color: c.warning,
                            height: 1.5,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: Space.s5),
                FilledButton(
                  onPressed: () => Navigator.of(ctx).pop(true),
                  child: const Text('Check anyway'),
                ),
                const SizedBox(height: Space.s2 + 2),
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(false),
                  child: Text(
                    'Keep the cached result',
                    style: t.label.copyWith(color: c.textMuted),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _kv(BuildContext ctx, String k, String v, {bool danger = false}) {
    final c = ctx.colors;
    final t = ctx.text;
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s2 + 2),
      child: Row(
        children: [
          Text(k, style: t.label.copyWith(color: c.textMuted)),
          const Spacer(),
          Text(
            v,
            style: t.label.copyWith(color: danger ? c.danger : c.text).tnum,
          ),
        ],
      ),
    );
  }
}
