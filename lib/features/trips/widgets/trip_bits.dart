import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../auth/auth_controller.dart';
import '../models/trip.dart';

/// The status pill. Colour comes from the ramp indexed by the rung, so a
/// badge, a chip and a timeline pip for the same status always agree.
///
/// The ramp has no red in it on purpose: a trip's status is never a failure.
class TripStatusBadge extends StatelessWidget {
  const TripStatusBadge({
    super.key,
    required this.status,
    this.compact = false,
  });

  final TripStatus status;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final colour = c.status[status.wire];

    return Container(
      height: compact ? 20 : 22,
      padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 9),
      decoration: BoxDecoration(
        color: c.tint(colour),
        borderRadius: Radii.pillBorder,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 5,
            height: 5,
            decoration: BoxDecoration(color: colour, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Text(
            status.label,
            style: context.text.caption.copyWith(
              color: colour,
              fontSize: compact ? 10.5 : 11,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

/// One chip in the filter row. Takes its hue from the rung it stands for, so
/// the row reads as the same ramp as the badges below it.
class FilterChipPill extends StatelessWidget {
  const FilterChipPill({
    super.key,
    required this.label,
    required this.colour,
    required this.selected,
    required this.onTap,
    this.count,
  });

  final String label;
  final Color colour;
  final bool selected;
  final VoidCallback onTap;
  final int? count;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        height: 34,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: selected ? c.tint(colour) : Colors.transparent,
          borderRadius: Radii.pillBorder,
          border: Border.all(
            color: selected ? colour.withValues(alpha: 0.45) : c.border,
          ),
        ),
        // A min-sized Row, never `alignment:` — these sit in a horizontal
        // list today but the pattern has stretched to full width every time
        // it has been dropped into a Wrap.
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: t.label.copyWith(
                color: selected ? colour : c.textMuted,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              ),
            ),
            if (count != null) ...[
              const SizedBox(width: 6),
              Text(
                '$count',
                style: t.label
                    .copyWith(
                      color: selected ? colour : c.textDim,
                      fontWeight: FontWeight.w600,
                    )
                    .tnum,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Board 11's list card.
///
/// Reads the money gate itself rather than taking it as a parameter, so a new
/// call site cannot forget to pass it and quietly show a driver the freight.
class TripCard extends ConsumerWidget {
  const TripCard({super.key, required this.trip, required this.onTap});

  final Trip trip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = context.text;
    final showMoney = ref.watch(accessProvider).canSeeMoney;

    return InkWell(
      onTap: onTap,
      borderRadius: Radii.cardBorder,
      child: Container(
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
                // The freight memo number, which is what is written on the
                // paper in the driver's hand. `FM` is prefixed only when the
                // server actually sent one — labelling a fallback trip number
                // "FM" would be a claim about a document that does not exist.
                Expanded(
                  child: Text(
                    trip.referenceLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.label.copyWith(color: c.textMuted).tnum,
                  ),
                ),
                const SizedBox(width: Space.s2),
                TripStatusBadge(status: trip.status),
              ],
            ),
            const SizedBox(height: 9),

            // The route, which is what the eye goes to second.
            RouteLine(
              origin: trip.origin,
              destination: trip.destination,
              style: t.body.copyWith(color: c.text),
            ),
            const SizedBox(height: 4),

            Row(
              children: [
                if (trip.truckNo != null) ...[
                  Text(
                    trip.truckNo!,
                    style: t.plate.copyWith(color: c.textMuted, fontSize: 12),
                  ),
                  if (trip.party != null)
                    Text('  ·  ', style: t.caption.copyWith(color: c.textDim)),
                ],
                if (trip.party != null)
                  Expanded(
                    child: Text(
                      trip.party!.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.caption.copyWith(color: c.textMuted),
                    ),
                  ),
                if (trip.isHired) ...[
                  const SizedBox(width: Space.s2),
                  Text('Hired', style: t.caption.copyWith(color: c.textDim)),
                ],
              ],
            ),

            // Freight and balance answer a different question from the route,
            // which is why they sit under a hairline. Both go, and the
            // hairline with them, for a role that cannot see what the trip is
            // worth — a rule about the role, not about the figures being zero.
            if (showMoney) ...[
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 11),
                child: Divider(height: 1, color: c.border),
              ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _Figure(label: 'Freight', value: trip.freight.format()),
                  // Mobile sheet #26. Green when it made money, red when it
                  // lost; absent when the server sent no figure.
                  if (trip.pnl.netProfit case final profit?) ...[
                    const Spacer(),
                    _Figure(
                      label: profit.isNegative ? 'Loss' : 'Profit',
                      value: (profit.isNegative ? -profit : profit).format(),
                      colour: profit.isNegative
                          ? c.danger
                          : (profit.isZero ? c.textMuted : c.success),
                    ),
                  ],
                  const Spacer(),
                  _Figure(
                    label: 'Balance',
                    value: trip.pnl.balance.format(),
                    // Amber whenever it is non-zero: money still out there.
                    colour: trip.hasBalance ? c.warning : c.textMuted,
                    alignRight: true,
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _Figure extends StatelessWidget {
  const _Figure({
    required this.label,
    required this.value,
    this.colour,
    this.alignRight = false,
  });

  final String label;
  final String value;
  final Color? colour;
  final bool alignRight;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return Column(
      crossAxisAlignment: alignRight
          ? CrossAxisAlignment.end
          : CrossAxisAlignment.start,
      children: [
        Text(label, style: t.caption.copyWith(color: c.textDim)),
        const SizedBox(height: 1),
        Text(value, style: t.body.copyWith(color: colour ?? c.text).tnum),
      ],
    );
  }
}

/// `Nagpur → Raipur` on one line.
///
/// Deliberately one piece of text rather than two Flexibles either side of an
/// icon. Two Flexibles with equal flex each get exactly half the row as their
/// maximum, so "Visakhapatnam → Pune" truncated the origin to "Visakhapat…"
/// while half the destination's share sat empty — the long name cut for no
/// reason, and the line visibly lopsided.
///
/// As one span the whole width is shared, each end takes what it needs, and
/// the ellipsis appears only when the route genuinely does not fit.
class RouteLine extends StatelessWidget {
  const RouteLine({
    super.key,
    required this.origin,
    required this.destination,
    required this.style,
    this.iconSize = 13,
  });

  final String origin;
  final String destination;
  final TextStyle style;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(text: origin),
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 7),
              child: Icon(
                Icons.arrow_forward,
                size: iconSize,
                color: c.textDim,
              ),
            ),
          ),
          TextSpan(text: destination),
        ],
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: style,
    );
  }
}
