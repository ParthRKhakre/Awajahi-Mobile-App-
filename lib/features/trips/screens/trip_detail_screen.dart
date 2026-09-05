import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:uuid/uuid.dart';

import '../../../core/money/money.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/time/ist.dart';
import '../../../ui/widgets/states.dart';
import '../../auth/auth_controller.dart';
import '../../auth/session.dart';
import '../models/trip.dart';
import '../trip_controller.dart';
import '../widgets/trip_bits.dart';
import '../widgets/trip_tabs.dart';

/// Boards 12 and 13 — F4-04, 05, 07.
class TripDetailScreen extends ConsumerStatefulWidget {
  const TripDetailScreen({super.key, required this.id});

  final String id;

  @override
  ConsumerState<TripDetailScreen> createState() => _TripDetailScreenState();
}

class _TripDetailScreenState extends ConsumerState<TripDetailScreen> {
  Trip? _fetched;
  bool _loading = false;
  bool _advancing = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(_refresh);
  }

  /// The list already holds this trip, so the screen opens instantly on that
  /// copy and this only replaces it once the server answers.
  Future<void> _refresh() async {
    if (_loading) return;
    setState(() => _loading = true);
    try {
      final t = await ref.read(tripRepositoryProvider).fetchOne(widget.id);
      if (!mounted) return;
      if (t != null) {
        setState(() => _fetched = t);
        ref.read(tripListProvider.notifier).patch(t);
      }
    } catch (_) {
      // Offline or a bad response. The cached row from the list still shows.
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final trip = _fetched ?? ref.watch(tripByIdProvider(widget.id));

    if (trip == null) {
      return Scaffold(
        backgroundColor: c.bg,
        appBar: AppBar(
          leading: IconButton(
            tooltip: 'Back',
            icon: const Icon(Icons.arrow_back),
            onPressed: () => context.pop(),
          ),
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : Center(
                child: Padding(
                  padding: const EdgeInsets.all(Space.s6),
                  child: ErrorState(
                    message: "Couldn't load this trip",
                    onRetry: _refresh,
                  ),
                ),
              ),
      );
    }

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.pop(),
        ),
        // Matches the card that was tapped to get here. Landing on a
        // different number than the one just tapped reads as the wrong trip.
        title: Text(
          trip.hasFmNo ? 'FM ${trip.reference}' : trip.reference,
          style: context.text.titleM.copyWith(fontSize: 15).tnum,
        ),
      ),
      body: RefreshIndicator(
        color: c.primary,
        backgroundColor: c.surface2,
        onRefresh: _refresh,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
            Space.gutter,
            0,
            Space.gutter,
            Space.s8,
          ),
          children: [
            _Header(trip: trip),
            const SizedBox(height: Space.s3 + 2),
            TripTimeline(status: trip.status, trip: trip),
            const SizedBox(height: Space.s3),
            _MoneyReceipt(trip: trip),
            const SizedBox(height: Space.s4),
            TripTabs(tripId: trip.id),
            const SizedBox(height: Space.s5),
            _Details(trip: trip),
          ],
        ),
      ),
      bottomNavigationBar: _AdvanceBar(
        trip: trip,
        busy: _advancing,
        onAdvance: () => _advance(trip),
      ),
    );
  }

  /// F4-07. Strictly forward, exactly one step, irreversible — so it asks
  /// first, and names the step it is about to take.
  Future<void> _advance(Trip trip) async {
    final next = trip.status.next;
    if (next == null || _advancing) return;

    final messenger = ScaffoldMessenger.of(context);
    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => _ConfirmAdvance(trip: trip, next: next),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _advancing = true);
    try {
      await ref
          .read(tripRepositoryProvider)
          .advance(
            trip.id,
            next,
            // Minted here, before the request. A retry of the same tap must
            // carry the same key or the server treats it as a second move.
            idempotencyKey: const Uuid().v4(),
          );
      if (!mounted) return;
      await _refresh();
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(content: Text('Moved to ${next.label}.')),
      );
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            e.toString().contains('Couldn')
                ? "Couldn't reach the server. The trip has not moved."
                : "Couldn't move this trip.",
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _advancing = false);
    }
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.trip});

  final Trip trip;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;

    return Row(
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
                      trip.origin,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.titleM,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 7),
                    child: Icon(
                      Icons.arrow_forward,
                      size: 15,
                      color: c.textDim,
                    ),
                  ),
                  Flexible(
                    child: Text(
                      trip.destination,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.titleM,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 5),
              Row(
                children: [
                  if (trip.truckNo != null) ...[
                    Text(
                      trip.truckNo!,
                      style: t.plate.copyWith(color: c.textMuted, fontSize: 12),
                    ),
                    if (trip.driver != null)
                      Text(
                        '  ·  ',
                        style: t.caption.copyWith(color: c.textDim),
                      ),
                  ],
                  if (trip.driver != null)
                    Flexible(
                      child: Text(
                        trip.driver!.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: t.caption.copyWith(color: c.textMuted),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(width: Space.s2),
        Padding(
          padding: const EdgeInsets.only(top: 3),
          child: TripStatusBadge(status: trip.status),
        ),
      ],
    );
  }
}

/// The whole status model in one strip: where the trip is, what is behind it,
/// what is next.
///
/// Read-only on purpose. `PATCH /trips/:id/status` is strictly forward,
/// exactly one step and irreversible, so tapping a future pip does nothing —
/// the only way to move is the button at the bottom of the screen.
class TripTimeline extends StatelessWidget {
  const TripTimeline({super.key, required this.status, this.trip});

  final TripStatus status;

  /// Optional so the preview harness can draw a bare ladder. With it, each
  /// rung the trip has actually reached carries the day it happened.
  final Trip? trip;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final now = status.wire;

    DateTime? reached(TripStatus rung) =>
        rung.wire <= now ? trip?.milestoneFor(rung)?.at : null;

    final strip = Container(
      padding: const EdgeInsets.fromLTRB(8, 14, 8, 12),
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: Radii.cardBorder,
        border: Border.all(color: c.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final s in TripStatus.values) ...[
            if (s.wire != 0)
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(top: 5),
                  child: Container(
                    height: 2,
                    color: s.wire <= now
                        ? c.status[now].withValues(alpha: 0.55)
                        : c.border,
                  ),
                ),
              ),
            SizedBox(
              width: 44,
              child: Column(
                children: [
                  _Pip(
                    done: s.wire < now,
                    current: s.wire == now,
                    colour: c.status[now],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    s.pipLabel,
                    textAlign: TextAlign.center,
                    style: t.caption.copyWith(
                      fontSize: 9.5,
                      height: 1.25,
                      color: s.wire == now
                          ? c.status[now]
                          : (s.wire < now ? c.textMuted : c.textDim),
                      fontWeight: s.wire == now
                          ? FontWeight.w600
                          : FontWeight.w500,
                    ),
                  ),
                  // Day only. A 44dp column has no room for a time, and the
                  // full stamp for the rung the trip is on is spelled out
                  // under the strip anyway.
                  if (reached(s) != null) ...[
                    const SizedBox(height: 3),
                    Text(
                      shortDate(reached(s)!),
                      textAlign: TextAlign.center,
                      style: t.caption
                          .copyWith(
                            fontSize: 8.5,
                            height: 1.2,
                            color: c.textDim,
                          )
                          .tnum,
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );

    final changedAt = trip?.statusChangedAt;
    if (changedAt == null) return strip;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        strip,
        const SizedBox(height: Space.s2),
        Row(
          children: [
            Icon(Icons.schedule, size: 12, color: c.textDim),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                // "In-Transit since 24 Aug, 04:08 pm" — the answer to the
                // question a timeline always raises and rarely answers.
                '${status.label} since ${shortDate(changedAt)}, '
                '${timeOfDay(changedAt)}',
                style: t.caption.copyWith(color: c.textDim).tnum,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _Pip extends StatelessWidget {
  const _Pip({required this.done, required this.current, required this.colour});

  final bool done;
  final bool current;
  final Color colour;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    if (current) {
      return Container(
        width: 12,
        height: 12,
        decoration: BoxDecoration(
          color: colour,
          shape: BoxShape.circle,
          boxShadow: [
            BoxShadow(color: colour.withValues(alpha: 0.35), blurRadius: 6),
          ],
        ),
      );
    }
    return Container(
      width: 10,
      height: 10,
      decoration: BoxDecoration(
        color: done ? colour.withValues(alpha: 0.55) : Colors.transparent,
        shape: BoxShape.circle,
        border: done ? null : Border.all(color: c.borderStrong, width: 1.5),
      ),
    );
  }
}

/// Money as a receipt, top to bottom, ending on the number the owner came for.
///
/// Every line is summed from what is on this screen rather than read from
/// `/pnl`, so the arithmetic the reader can do with their eyes always agrees
/// with the total — and it stays truthful with no signal.
class _MoneyReceipt extends StatelessWidget {
  const _MoneyReceipt({required this.trip});

  final Trip trip;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;

    final billable = Money.fromPaise(
      trip.freight.paise + trip.pnl.chargesToBill.paise,
    );
    final due = Money.fromPaise(
      billable.paise -
          trip.pnl.payments.paise -
          trip.pnl.chargesNotToBill.paise,
    );

    return Container(
      padding: const EdgeInsets.all(Space.s4),
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: Radii.cardBorder,
        border: Border.all(color: c.border),
      ),
      child: Column(
        children: [
          _Line(label: 'Freight', value: trip.freight.format()),
          if (trip.pnl.chargesToBill.paise != 0) ...[
            const SizedBox(height: 9),
            _Line(
              label: 'Charges',
              value: trip.pnl.chargesToBill.format(signed: true),
            ),
          ],
          const _Rule(),
          _Line(
            label: 'Total billable',
            value: billable.format(),
            strong: true,
          ),
          if (trip.pnl.payments.paise != 0) ...[
            const SizedBox(height: 9),
            _Line(
              label: 'Received',
              value: '−${trip.pnl.payments.format()}',
              colour: c.success,
            ),
          ],
          if (trip.pnl.chargesNotToBill.paise != 0) ...[
            const SizedBox(height: 9),
            // Deducted charges never appear on the customer's bill, so a
            // receipt that omitted them would not add up on screen.
            _Line(
              label: 'Deducted',
              value: '−${trip.pnl.chargesNotToBill.format()}',
              colour: c.textMuted,
            ),
          ],
          const _Rule(),
          Row(
            children: [
              Text('Balance due', style: t.body.copyWith(color: c.text)),
              const Spacer(),
              Text(
                due.format(),
                style: t.display
                    .copyWith(
                      fontSize: 22,
                      color: due.paise == 0 ? c.success : c.warning,
                    )
                    .tnum,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Line extends StatelessWidget {
  const _Line({
    required this.label,
    required this.value,
    this.colour,
    this.strong = false,
  });

  final String label;
  final String value;
  final Color? colour;
  final bool strong;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return Row(
      children: [
        Text(
          label,
          style: t.label.copyWith(color: strong ? c.text : c.textMuted),
        ),
        const Spacer(),
        Text(
          value,
          style: (strong ? t.body : t.body)
              .copyWith(color: colour ?? c.text)
              .tnum,
        ),
      ],
    );
  }
}

class _Rule extends StatelessWidget {
  const _Rule();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 11),
    child: Divider(height: 1, color: context.colors.border),
  );
}

class _Details extends StatelessWidget {
  const _Details({required this.trip});

  final Trip trip;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;

    final rows = <(String, String)>[
      if (trip.lr != null) ('LR number', trip.lr!),
      if (trip.party != null) ('Customer', trip.party!.name),
      if (trip.supplier != null) ('Supplier', trip.supplier!.name),
      if (trip.startDate != null) ('Started', longDate(trip.startDate!)),
      if (trip.endDate != null) ('Ended', longDate(trip.endDate!)),
      ('Lorry', trip.isHired ? 'Hired' : 'Own'),
      if (trip.invoiced) ('Invoice', 'Generated'),
    ];
    if (rows.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 2, bottom: Space.s2),
          child: Text('Details', style: t.titleM),
        ),
        Container(
          padding: const EdgeInsets.all(Space.s4),
          decoration: BoxDecoration(
            color: c.card,
            borderRadius: Radii.cardBorder,
            border: Border.all(color: c.border),
          ),
          child: Column(
            children: [
              for (var i = 0; i < rows.length; i++) ...[
                if (i != 0) const SizedBox(height: Space.s3 - 1),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      rows[i].$1,
                      style: t.label.copyWith(color: c.textMuted),
                    ),
                    const SizedBox(width: Space.s4),
                    Expanded(
                      child: Text(
                        rows[i].$2,
                        textAlign: TextAlign.right,
                        style: t.label.copyWith(color: c.text).tnum,
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _AdvanceBar extends ConsumerWidget {
  const _AdvanceBar({
    required this.trip,
    required this.busy,
    required this.onAdvance,
  });

  final Trip trip;
  final bool busy;
  final VoidCallback onAdvance;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = context.text;
    final next = trip.status.next;
    final canUpdate = ref.watch(permissionsProvider).can(Res.trips, Act.update);

    // Nothing left to do, or nothing this role may do. Either way, no bar —
    // a permanently disabled button is worse than no button.
    if (next == null || !canUpdate) return const SizedBox.shrink();

    return SafeArea(
      child: Container(
        decoration: BoxDecoration(
          color: c.bg,
          border: Border(top: BorderSide(color: c.border)),
        ),
        padding: const EdgeInsets.fromLTRB(
          Space.gutter,
          Space.s3,
          Space.gutter,
          Space.s3,
        ),
        child: FilledButton(
          onPressed: busy ? null : onAdvance,
          child: busy
              ? SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: c.onPrimary,
                  ),
                )
              : Text(
                  trip.status.advanceLabel,
                  style: t.bodyStrong.copyWith(color: c.onPrimary),
                ),
        ),
      ),
    );
  }
}

/// Board 13 — the confirm sheet. The move cannot be undone from here, so it
/// says which step it is taking and what that leaves behind.
class _ConfirmAdvance extends StatelessWidget {
  const _ConfirmAdvance({required this.trip, required this.next});

  final Trip trip;
  final TripStatus next;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;

    return Container(
      decoration: BoxDecoration(
        color: c.surface3,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      ),
      padding: const EdgeInsets.fromLTRB(
        Space.gutter,
        Space.s3,
        Space.gutter,
        Space.s5,
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: c.textMuted.withValues(alpha: 0.4),
                  borderRadius: Radii.pillBorder,
                ),
              ),
            ),
            const SizedBox(height: Space.s5),
            Text('Move to ${next.label}?', style: t.titleM),
            const SizedBox(height: Space.s2),
            Text(
              'A trip only moves forward, one step at a time. This cannot be '
              'undone from the app.',
              style: t.body.copyWith(color: c.textMuted, height: 1.5),
            ),
            const SizedBox(height: Space.s4),
            Container(
              padding: const EdgeInsets.all(Space.s3 + 1),
              decoration: BoxDecoration(
                color: c.card,
                borderRadius: Radii.controlBorder,
                border: Border.all(color: c.border),
              ),
              child: Row(
                children: [
                  TripStatusBadge(status: trip.status, compact: true),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: Icon(
                      Icons.arrow_forward,
                      size: 15,
                      color: c.textDim,
                    ),
                  ),
                  TripStatusBadge(status: next, compact: true),
                ],
              ),
            ),
            const SizedBox(height: Space.s5),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: Text(
                  'Move to ${next.label}',
                  style: t.bodyStrong.copyWith(color: c.onPrimary),
                ),
              ),
            ),
            const SizedBox(height: Space.s2),
            SizedBox(
              width: double.infinity,
              child: TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('Not yet'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
