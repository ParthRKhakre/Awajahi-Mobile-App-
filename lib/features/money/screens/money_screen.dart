import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/money/money.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../ui/widgets/states.dart';
import '../../auth/auth_controller.dart';
import '../../auth/session.dart';
import '../models/money_overview.dart';
import '../money_controller.dart';

/// Board 14 — F6-01.
class MoneyScreen extends ConsumerWidget {
  const MoneyScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final state = ref.watch(moneyControllerProvider);
    final access = ref.watch(accessProvider);

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        title: const Text('Money'),
        actions: [
          if (access.canRead(Res.reports))
            IconButton(
              tooltip: 'Reports',
              icon: const Icon(Icons.assessment_outlined),
              onPressed: () => context.push('/money/reports'),
            ),
        ],
      ),
      // The same rule that decides whether the tab exists, so arriving here by
      // deep link answers the way the bar does. A role without it has no tab
      // to tap, which leaves the link and a stale back stack as the two ways
      // in — and both used to land on the company's cash position.
      body: !access.canSeeMoney
          ? const DeniedState(what: 'the money overview')
          : RefreshIndicator(
              color: c.primary,
              backgroundColor: c.surface2,
              onRefresh: () =>
                  ref.read(moneyControllerProvider.notifier).refresh(),
              child: _body(context, ref, state, access),
            ),
    );
  }

  Widget _body(
    BuildContext context,
    WidgetRef ref,
    MoneyState state,
    SessionAccess access,
  ) {
    final c = context.colors;
    const pad = EdgeInsets.fromLTRB(
      Space.gutter,
      Space.s2,
      Space.gutter,
      Space.s8 * 2,
    );

    if (!state.hasData && state.error != null) {
      return ListView(
        padding: pad,
        children: [
          const _Periods(),
          SizedBox(
            height: MediaQuery.sizeOf(context).height * 0.45,
            child: ErrorState(
              message: "Couldn't load your money",
              onRetry: () =>
                  ref.read(moneyControllerProvider.notifier).refresh(),
            ),
          ),
        ],
      );
    }

    if (!state.hasData) {
      return ListView(
        padding: pad,
        children: const [
          _Periods(),
          SizedBox(height: Space.s3),
          SkeletonBox(width: double.infinity, height: 120, radius: 12),
          SizedBox(height: Space.s3),
          SkeletonBox(width: double.infinity, height: 240, radius: 12),
        ],
      );
    }

    final o = state.overview!;

    return ListView(
      padding: pad,
      children: [
        const _Periods(),
        if (state.offline && state.fetchedAt != null) ...[
          const SizedBox(height: Space.s3),
          Align(
            alignment: Alignment.centerLeft,
            child: StaleChip(fetchedAt: state.fetchedAt!),
          ),
        ],
        const SizedBox(height: Space.s3),
        _Strip(overview: o, access: access),
        const SizedBox(height: Space.s3),
        // Spend by category is expenses, itemised. A role that may not read
        // them may not read the chart of them either.
        if (o.slices.isNotEmpty && access.canRead(Res.expenses))
          _Donut(overview: o),
        const SizedBox(height: Space.s4),
        if (access.canRead(Res.expenses))
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: () => context.push('/money/transactions'),
              icon: const Icon(Icons.list_alt, size: 18),
              label: const Text('All transactions'),
            ),
          ),
        // The books: invoices, vendor bills, and what the AI has read.
        if (access.canRead(Res.invoices)) ...[
          const SizedBox(height: Space.s2),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => context.push('/money/invoices'),
                  icon: const Icon(Icons.request_quote_outlined, size: 18),
                  label: const Text('Invoices'),
                ),
              ),
              const SizedBox(width: Space.s2),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => context.push('/money/bills'),
                  icon: const Icon(Icons.receipt_outlined, size: 18),
                  label: const Text('Vendor bills'),
                ),
              ),
            ],
          ),
        ],
        if (access.can(Res.expenses, Act.update)) ...[
          const SizedBox(height: Space.s2),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => context.push('/money/approvals'),
                  icon: const Icon(Icons.fact_check_outlined, size: 18),
                  label: const Text('To approve'),
                ),
              ),
              const SizedBox(width: Space.s2),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => context.push('/money/ai-inbox'),
                  icon: const Icon(Icons.auto_awesome_outlined, size: 18),
                  label: const Text('AI inbox'),
                ),
              ),
            ],
          ),
        ],
        if (o.isEmpty) ...[
          const SizedBox(height: Space.s6),
          Center(
            child: Text(
              'Nothing recorded in this period.',
              style: context.text.body.copyWith(color: c.textMuted),
            ),
          ),
        ],
      ],
    );
  }
}

class _Periods extends ConsumerWidget {
  const _Periods();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = context.text;
    final current = ref.watch(moneyControllerProvider).period;

    return SizedBox(
      height: 34,
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          for (final p in MoneyPeriod.values)
            Padding(
              padding: const EdgeInsets.only(right: Space.s2),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () =>
                    ref.read(moneyControllerProvider.notifier).setPeriod(p),
                child: Container(
                  height: 34,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  decoration: BoxDecoration(
                    color: p == current
                        ? c.tint(c.primary)
                        : Colors.transparent,
                    borderRadius: Radii.pillBorder,
                    border: Border.all(
                      color: p == current
                          ? c.primary.withValues(alpha: 0.45)
                          : c.border,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        p.label,
                        style: t.label.copyWith(
                          color: p == current ? c.primary : c.textMuted,
                          fontWeight: p == current
                              ? FontWeight.w600
                              : FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// The three figures, each behind the resource that produces it.
///
/// `cash_in` is money received from customers, which is `party_payments`;
/// `money_out` is the expense total. Net is the difference, so it needs both
/// — a role shown Net without one of its terms is being handed the figure it
/// was not allowed to read, by subtraction.
class _Strip extends StatelessWidget {
  const _Strip({required this.overview, required this.access});

  final MoneyOverview overview;
  final SessionAccess access;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final net = overview.net;

    final showIn = access.canRead(Res.partyPayments);
    final showOut = access.canRead(Res.expenses);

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
          Row(
            children: [
              if (showIn)
                Expanded(
                  child: _Cell(
                    value: overview.moneyIn,
                    label: 'In',
                    colour: c.success,
                  ),
                ),
              if (showOut)
                Expanded(
                  child: _Cell(value: overview.moneyOut, label: 'Out'),
                ),
              if (showIn && showOut)
                Expanded(
                  child: _Cell(
                    value: net,
                    label: 'Net',
                    colour: net.paise >= 0 ? c.primary : c.danger,
                  ),
                ),
            ],
          ),
          // Board 14 carried this caveat permanently, because the only figure
          // the server offered folded trip freight in alongside the payments
          // that collect it. It now returns the honest one, so this shows only
          // against a server old enough to lack it.
          if (!overview.exact && showIn && showOut) ...[
            const SizedBox(height: Space.s3),
            Row(
              children: [
                Icon(Icons.info_outline, size: 13, color: c.textDim),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Indicative — this server counts settled freight twice.',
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

class _Cell extends StatelessWidget {
  const _Cell({required this.value, required this.label, this.colour});

  final Money value;
  final String label;
  final Color? colour;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return Column(
      children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          // Lakh shorthand only because three of these share one row; the exact
          // figures are on the transactions list one tap away.
          child: Text(
            value.compact(),
            maxLines: 1,
            style: t.titleM.copyWith(color: colour ?? c.text).tnum,
          ),
        ),
        const SizedBox(height: 3),
        Text(label, style: t.caption.copyWith(color: c.textDim)),
      ],
    );
  }
}

/// Spend by category.
///
/// Categorical colours, never semantic ones: the ramp deliberately skips
/// amber and red so a large slice can never be misread as a warning. Slate is
/// always "other" and always last.
class _Donut extends StatelessWidget {
  const _Donut({required this.overview});

  final MoneyOverview overview;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final total = overview.totalSpend;
    final slices = overview.slices;

    Color colourFor(int i, SpendSlice s) =>
        s.key == 'other' ? c.textDim : c.categorical[i % c.categorical.length];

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
          Text('Where it went', style: t.titleM),
          const SizedBox(height: Space.s4),
          Center(
            child: SizedBox(
              width: 172,
              height: 172,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  CustomPaint(
                    size: const Size(172, 172),
                    painter: _DonutPainter(
                      slices: [
                        for (var i = 0; i < slices.length; i++)
                          (
                            slices[i].amount.paise / math.max(total.paise, 1),
                            colourFor(i, slices[i]),
                          ),
                      ],
                      track: c.surface2,
                    ),
                  ),
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        total.compact(),
                        style: t.titleM.copyWith(color: c.text).tnum,
                      ),
                      Text(
                        'spent',
                        style: t.caption.copyWith(color: c.textDim),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: Space.s5),
          for (var i = 0; i < slices.length; i++) ...[
            if (i != 0) const SizedBox(height: Space.s3 - 2),
            Row(
              children: [
                Container(
                  width: 9,
                  height: 9,
                  decoration: BoxDecoration(
                    color: colourFor(i, slices[i]),
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                    slices[i].label,
                    style: t.label.copyWith(color: c.textMuted),
                  ),
                ),
                Text(
                  slices[i].amount.format(),
                  style: t.label.copyWith(color: c.text).tnum,
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _DonutPainter extends CustomPainter {
  _DonutPainter({required this.slices, required this.track});

  /// (fraction of the whole, colour), already ordered.
  final List<(double, Color)> slices;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 26.0;
    final rect = Rect.fromLTWH(
      stroke / 2,
      stroke / 2,
      size.width - stroke,
      size.height - stroke,
    );

    final base = Paint()
      ..color = track
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke;
    canvas.drawArc(rect, 0, math.pi * 2, false, base);

    // A hair of separation between slices, so two adjacent colours of similar
    // weight still read as two.
    const gap = 0.012;
    var start = -math.pi / 2;
    for (final (fraction, colour) in slices) {
      if (fraction <= 0) continue;
      final sweep = math.pi * 2 * fraction;
      final paint = Paint()
        ..color = colour
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.butt;
      canvas.drawArc(
        rect,
        start + gap,
        math.max(sweep - gap * 2, 0.001),
        false,
        paint,
      );
      start += sweep;
    }
  }

  @override
  bool shouldRepaint(_DonutPainter old) =>
      old.slices != slices || old.track != track;
}
