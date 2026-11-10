import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:uuid/uuid.dart';

import '../../../core/error/api_error.dart';
import '../../../core/money/money.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/time/ist.dart';
import '../../../ui/widgets/states.dart';
import '../../auth/auth_controller.dart';
import '../../auth/session.dart';
import '../../documents/document_controller.dart';
import '../../documents/models/document.dart';
import '../../print/screens/bilty_screen.dart';
import 'fm_screen.dart';
import '../models/trip.dart';
import '../trip_controller.dart';
import '../widgets/trip_bits.dart';
import '../widgets/ewb_card.dart';
import '../widgets/trip_tabs.dart';
import '../widgets/unloading_sheet.dart';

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
      // Whatever just changed (a status, a charge, a payment) can move the
      // profit, and it is cheap to ask again.
      ref.invalidate(tripProfitProvider(widget.id));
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

    final canUpdate = ref.watch(permissionsProvider).can(Res.trips, Act.update);
    final canDelete = ref.watch(permissionsProvider).can(Res.trips, Act.delete);
    final canUndo = canUpdate && trip.status.wire > 0;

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
          trip.referenceLabel,
          style: context.text.titleM.copyWith(fontSize: 15).tnum,
        ),
        actions: [
          // F-150. Freight, advance and expenses are on it, so only for a
          // role that may see money.
          if (ref.watch(accessProvider).canSeeMoney)
            IconButton(
              tooltip: 'Freight memo',
              icon: const Icon(Icons.description_outlined),
              onPressed: () => Navigator.of(context, rootNavigator: true).push(
                MaterialPageRoute<void>(
                  builder: (_) => FreightMemosScreen(trip: trip),
                ),
              ),
            ),
          IconButton(
            tooltip: 'Bilty',
            icon: const Icon(Icons.receipt_long_outlined),
            onPressed: () => Navigator.of(context, rootNavigator: true).push(
              MaterialPageRoute<void>(builder: (_) => BiltyScreen(trip: trip)),
            ),
          ),
          if (canUndo || canDelete)
            PopupMenuButton<String>(
              tooltip: 'More',
              enabled: !_advancing,
              onSelected: (v) {
                if (v == 'undo') _undo(trip);
                if (v == 'delete') _delete(trip);
              },
              itemBuilder: (_) => [
                if (canUndo)
                  PopupMenuItem(
                    value: 'undo',
                    child: Text('Undo "${trip.status.label}"'),
                  ),
                if (canDelete)
                  PopupMenuItem(
                    value: 'delete',
                    child: Text(
                      'Delete trip',
                      style: TextStyle(color: c.danger),
                    ),
                  ),
              ],
            ),
        ],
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
            TripTimeline(
              status: trip.status,
              trip: trip,
              onEditDate: canUpdate && !_advancing
                  ? (rung) => _editDate(trip, rung)
                  : null,
            ),
            if (trip.unloadingException != null) ...[
              const SizedBox(height: Space.s3),
              _ExceptionCard(
                exception: trip.unloadingException!,
                showClaim: ref.watch(accessProvider).canSeeMoney,
              ),
            ],
            const SizedBox(height: Space.s3),
            EwbCard(trip: trip, onChanged: _refresh),
            // Gated on the role, not on the figures. An omitted `amount` and
            // `pnl` decode to a valid zero, so the receipt would otherwise
            // render a complete, confident ₹0 bill.
            if (ref.watch(accessProvider).canSeeMoney) ...[
              const SizedBox(height: Space.s3),
              _MoneyReceipt(trip: trip),
              _ProfitCard(tripId: trip.id),
            ],
            const SizedBox(height: Space.s4),
            TripTabs(
              tripId: trip.id,
              documentCount: trip.documentCount,
              hired: trip.isHired,
              onChanged: _refresh,
            ),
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

  /// F4-07. Forward one step — so it asks first, and names the step it is
  /// about to take. The move to Unloaded asks more: whether anything was
  /// short or damaged.
  Future<void> _advance(Trip trip) async {
    final next = trip.status.next;
    if (next == null || _advancing) return;

    final messenger = ScaffoldMessenger.of(context);
    UnloadingReport? report;
    if (next == TripStatus.unloaded) {
      report = await showModalBottomSheet<UnloadingReport>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (_) => UnloadingSheet(trip: trip),
      );
      if (report == null || !mounted) return;
    } else {
      final confirmed = await showModalBottomSheet<bool>(
        context: context,
        backgroundColor: Colors.transparent,
        builder: (_) => _ConfirmAdvance(trip: trip, next: next),
      );
      if (confirmed != true || !mounted) return;
    }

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
            unloadingException: report?.body,
          );
      if (!mounted) return;
      final queued = await _filePhotos(trip, report?.photos ?? const []);
      if (!mounted) return;
      await _refresh();
      if (!mounted) return;
      final photos = queued == 1 ? '1 photo is' : '$queued photos are';
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            queued == 0
                ? 'Moved to ${next.label}.'
                : 'Moved to ${next.label}. $photos uploading to Docs.',
          ),
        ),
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

  /// Queues the unloading photos as documents on this trip. They go through
  /// the outbox, so a status change made with one bar of signal does not wait
  /// on a few megabytes of pictures. Returns how many were queued.
  Future<int> _filePhotos(Trip trip, List<File> photos) async {
    var queued = 0;
    final docs = ref.read(documentControllerProvider.notifier);
    for (var i = 0; i < photos.length; i++) {
      final err = await docs.upload(
        file: photos[i],
        ownerType: DocOwner.trip,
        ownerId: trip.id,
        displayName: 'Unloading photo ${i + 1} - ${trip.referenceLabel}',
        docType: 'unloading_photo',
        mimeType: 'image/jpeg',
      );
      if (err == null) queued++;
    }
    return queued;
  }

  /// Back one rung, for a status tapped by mistake. The server re-marks the
  /// lorry and driver as on this trip if it lands back on an active rung.
  /// Why the server would refuse to delete [trip], in its own rules, so the
  /// person is told before the round trip rather than after it.
  static String? deleteBlocker(Trip trip) {
    if (trip.status == TripStatus.inTransit ||
        trip.status == TripStatus.unloading) {
      return "A trip that is ${trip.status.label.toLowerCase()} can't be "
          'deleted. Undo the step or finish the trip first.';
    }
    if (trip.invoiced) {
      return "This trip is on an invoice, so it can't be deleted. "
          'Void the invoice first.';
    }
    return null;
  }

  /// Mobile sheet #30 — delete the trip after a confirmation that says what
  /// else goes with it.
  Future<void> _delete(Trip trip) async {
    if (_advancing) return;
    final messenger = ScaffoldMessenger.of(context);
    final blocker = deleteBlocker(trip);
    if (blocker != null) {
      messenger.showSnackBar(SnackBar(content: Text(blocker)));
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete ${trip.referenceLabel}?'),
        content: const Text(
          'The trip is removed together with its charges, payments, '
          'expenses and papers. This cannot be undone from the app.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Keep'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: TextButton.styleFrom(foregroundColor: ctx.colors.danger),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _advancing = true);
    try {
      await ref
          .read(tripRepositoryProvider)
          .deleteTrip(trip.id, idempotencyKey: const Uuid().v4());
      if (!mounted) return;
      unawaited(ref.read(tripListProvider.notifier).refresh(background: true));
      messenger.showSnackBar(
        SnackBar(content: Text('${trip.referenceLabel} deleted.')),
      );
      context.pop();
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() => _advancing = false);
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            e.isTransport
                ? "Couldn't reach the server. The trip has not been deleted."
                : e.message,
          ),
        ),
      );
    }
  }

  Future<void> _undo(Trip trip) async {
    if (trip.status.wire == 0 || _advancing) return;
    final prev = TripStatus.values[trip.status.wire - 1];

    final messenger = ScaffoldMessenger.of(context);
    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => _ConfirmAdvance(trip: trip, next: prev, undo: true),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _advancing = true);
    try {
      await ref
          .read(tripRepositoryProvider)
          .undo(trip.id, idempotencyKey: const Uuid().v4());
      if (!mounted) return;
      await _refresh();
      if (!mounted) return;
      messenger.showSnackBar(SnackBar(content: Text('Back to ${prev.label}.')));
    } on ApiError catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            e.isTransport
                ? "Couldn't reach the server. The trip has not moved."
                : e.message,
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _advancing = false);
    }
  }

  /// Correct when the trip reached [rung]: a move recorded late, or a date
  /// typed wrong. Date then time, both in the phone's clock.
  Future<void> _editDate(Trip trip, TripStatus rung) async {
    final current = trip.milestoneFor(rung)?.at.toLocal() ?? DateTime.now();
    final now = DateTime.now();
    final day = await showDatePicker(
      context: context,
      initialDate: current.isAfter(now) ? now : current,
      firstDate: DateTime(now.year - 2),
      lastDate: now,
      helpText: 'When was it ${rung.label.toLowerCase()}?',
    );
    if (day == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(current),
    );
    if (time == null || !mounted) return;
    final at = DateTime(day.year, day.month, day.day, time.hour, time.minute);

    final messenger = ScaffoldMessenger.of(context);
    setState(() => _advancing = true);
    try {
      await ref
          .read(tripRepositoryProvider)
          .setMilestoneDate(
            trip.id,
            rung,
            at,
            idempotencyKey: const Uuid().v4(),
          );
      if (!mounted) return;
      await _refresh();
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(content: Text('${rung.label} date changed.')),
      );
    } on ApiError catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            e.isTransport
                ? "Couldn't reach the server. Nothing changed."
                : e.message,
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
              // Same one-span treatment as the card, so a route reads the
              // same way in the list and on the screen it opens.
              RouteLine(
                origin: trip.origin,
                destination: trip.destination,
                style: t.titleM,
                iconSize: 15,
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
/// Moving is never done from here: the button at the bottom of the screen
/// goes forward, the ⋮ menu goes back. With [onEditDate], tapping a rung the
/// trip has reached corrects the date it reached it.
class TripTimeline extends StatelessWidget {
  const TripTimeline({
    super.key,
    required this.status,
    this.trip,
    this.onEditDate,
  });

  final TripStatus status;

  /// Optional so the preview harness can draw a bare ladder. With it, each
  /// rung the trip has actually reached carries the day it happened.
  final Trip? trip;

  /// Called with a reached rung when it is tapped. Null for a role that may
  /// not update trips, and then the strip does not react to touch at all.
  final ValueChanged<TripStatus>? onEditDate;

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
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onEditDate != null && trip != null && s.wire <= now
                  ? () => onEditDate!(s)
                  : null,
              child: SizedBox(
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
            if (onEditDate != null)
              Text(
                'Tap a step to fix its date',
                style: t.caption.copyWith(color: c.textDim),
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
      // Free text, shown as the fleet wrote it. "25 MT" and "25" are both
      // ordinary, and inventing a unit for the second would be the app making
      // a claim about the load that nobody entered.
      if (trip.guaranteedWeight != null) ('Weight', trip.guaranteedWeight!),
      // The loading slip's driver, when the fleet's own driver list does not
      // name one; a hired lorry's driver usually is not in it.
      if (trip.slipDriverName != null &&
          trip.slipDriverName != trip.driver?.name)
        ('Driver on slip', trip.slipDriverName!),
      if (trip.slipDriverContact != null)
        ('Driver phone', trip.slipDriverContact!),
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
  const _ConfirmAdvance({
    required this.trip,
    required this.next,
    this.undo = false,
  });

  final Trip trip;
  final TripStatus next;

  /// Going back a rung rather than forward. Same sheet, different words.
  final bool undo;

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
            Text(
              undo ? 'Back to ${next.label}?' : 'Move to ${next.label}?',
              style: t.titleM,
            ),
            const SizedBox(height: Space.s2),
            Text(
              undo
                  ? 'For a step marked by mistake. The date it was marked '
                        '${trip.status.label.toLowerCase()} is removed.'
                  : 'One step at a time. If it was a mistake, undo it from '
                        'the ⋮ menu at the top.',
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
                      undo ? Icons.undo : Icons.arrow_forward,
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
                  undo ? 'Back to ${next.label}' : 'Move to ${next.label}',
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

/// What went wrong at unloading, under the timeline where it explains the
/// Unloaded rung. Amber, not red: it is a claim to follow up, not an error.
class _ExceptionCard extends StatelessWidget {
  const _ExceptionCard({required this.exception, required this.showClaim});

  final UnloadingException exception;

  /// The claim is money, so it follows the same role gate as the receipt.
  final bool showClaim;

  static String _q(num n) =>
      n == n.roundToDouble() ? n.toInt().toString() : n.toString();

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final e = exception;
    final unit = e.unit;

    final rows = <(String, String)>[
      if (e.loadedQty != null) ('Loaded', '${_q(e.loadedQty!)} $unit'),
      if (e.deliveredQty != null) ('Delivered', '${_q(e.deliveredQty!)} $unit'),
      if (e.shortageQty != null) ('Short', '${_q(e.shortageQty!)} $unit'),
      if (e.damageQty != null && e.damageQty! > 0)
        ('Damaged', _q(e.damageQty!)),
      if (showClaim && e.claim != null) ('Claim', e.claim!.format()),
    ];

    return Container(
      padding: const EdgeInsets.all(Space.s4),
      decoration: BoxDecoration(
        color: c.warning.withValues(alpha: 0.08),
        borderRadius: Radii.cardBorder,
        border: Border.all(color: c.warning.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.warning_amber_rounded, size: 18, color: c.warning),
              const SizedBox(width: Space.s2),
              Text(
                '${e.type.label} at unloading',
                style: t.bodyStrong.copyWith(color: c.text),
              ),
            ],
          ),
          for (final r in rows) ...[
            const SizedBox(height: 7),
            Row(
              children: [
                Text(r.$1, style: t.label.copyWith(color: c.textMuted)),
                const Spacer(),
                Text(r.$2, style: t.label.copyWith(color: c.text).tnum),
              ],
            ),
          ],
          if (e.remarks != null) ...[
            const SizedBox(height: Space.s2),
            Text(
              e.remarks!,
              style: t.body.copyWith(color: c.textMuted, height: 1.4),
            ),
          ],
        ],
      ),
    );
  }
}

/// What the trip made, from `GET /trips/:id/pnl`. The receipt above it is
/// what the customer owes; this is what the fleet keeps, after the lorry
/// hire and every expense logged on the trip.
///
/// Fetched, not summed on the phone: expenses can be filed by anyone from
/// anywhere, and only the server sees all of them. With no signal the card
/// simply is not there, while the receipt still is.
class _ProfitCard extends ConsumerWidget {
  const _ProfitCard({required this.tripId});

  final String tripId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = ref.watch(tripProfitProvider(tripId)).valueOrNull;
    if (p == null) return const SizedBox.shrink();

    final c = context.colors;
    final t = context.text;
    final net = p.netProfit;
    final loss = net.paise < 0;
    final top = p.byCategory.take(3).toList();

    return Padding(
      padding: const EdgeInsets.only(top: Space.s3),
      child: Container(
        padding: const EdgeInsets.all(Space.s4),
        decoration: BoxDecoration(
          color: c.card,
          borderRadius: Radii.cardBorder,
          border: Border.all(color: c.border),
        ),
        child: Column(
          children: [
            _Line(label: 'Freight', value: p.freight.format()),
            if (p.chargesToBill.paise != 0) ...[
              const SizedBox(height: 9),
              _Line(
                label: 'Charges billed',
                value: p.chargesToBill.format(signed: true),
              ),
            ],
            if (p.chargesNotToBill.paise != 0) ...[
              const SizedBox(height: 9),
              _Line(
                label: 'Charges deducted',
                value: '−${p.chargesNotToBill.format()}',
                colour: c.textMuted,
              ),
            ],
            if (p.hireCost.paise != 0) ...[
              const SizedBox(height: 9),
              _Line(
                label: 'Lorry hire',
                value: '−${p.hireCost.format()}',
                colour: c.textMuted,
              ),
            ],
            const SizedBox(height: 9),
            _Line(
              label: 'Expenses',
              value: p.expenses.paise == 0 ? '—' : '−${p.expenses.format()}',
              colour: c.textMuted,
            ),
            for (final (name, amount) in top) ...[
              const SizedBox(height: 5),
              Row(
                children: [
                  const SizedBox(width: Space.s3),
                  Expanded(
                    child: Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.caption.copyWith(color: c.textDim),
                    ),
                  ),
                  Text(
                    amount.format(),
                    style: t.caption.copyWith(color: c.textDim).tnum,
                  ),
                ],
              ),
            ],
            if (p.otherIncome.paise != 0) ...[
              const SizedBox(height: 9),
              _Line(
                label: 'Other income',
                value: p.otherIncome.format(signed: true),
                colour: c.success,
              ),
            ],
            const _Rule(),
            Row(
              children: [
                Text(
                  loss ? 'Loss' : 'Profit',
                  style: t.body.copyWith(color: c.text),
                ),
                if (p.freight.paise > 0) ...[
                  const SizedBox(width: 6),
                  Text(
                    '${p.marginPct}%',
                    style: t.caption.copyWith(color: c.textDim).tnum,
                  ),
                ],
                const Spacer(),
                Text(
                  net.format(),
                  style: t.display
                      .copyWith(
                        fontSize: 20,
                        color: loss ? c.danger : c.success,
                      )
                      .tnum,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
