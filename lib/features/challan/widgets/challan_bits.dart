import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/time/ist.dart';
import '../models/challan.dart';

/// Freshness, as an age rather than a timestamp.
///
/// "34 days ago" tells you it is stale; "24 Jul" makes you do the arithmetic.
/// Past the 30-day server cache the chip goes amber, because the figure beside
/// it may already be wrong.
class FreshnessChip extends StatelessWidget {
  const FreshnessChip({super.key, required this.truck, this.syncing = false});

  final TruckChallans truck;
  final bool syncing;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;

    late final Color fg;
    late final Color bg;
    late final String label;
    late final IconData icon;

    if (syncing) {
      fg = c.info;
      bg = c.tint(c.info);
      label = 'Checking…';
      icon = Icons.refresh;
    } else if (truck.needsIdentity) {
      fg = c.textDim;
      bg = c.textMuted.withValues(alpha: 0.12);
      label = "Can't check";
      icon = Icons.block;
    } else if (truck.neverChecked) {
      fg = c.textDim;
      bg = c.textMuted.withValues(alpha: 0.12);
      label = 'Never checked';
      icon = Icons.schedule;
    } else {
      final days = DateTime.now().toUtc().difference(truck.lastChecked!).inDays;
      final stale = truck.isStale;
      fg = stale ? c.warning : c.textMuted;
      bg = stale ? c.tint(c.warning) : c.textMuted.withValues(alpha: 0.12);
      label = days <= 0 ? 'Today' : '$days ${days == 1 ? 'day' : 'days'}';
      icon = Icons.schedule;
    }

    return Container(
      height: 24,
      padding: const EdgeInsets.symmetric(horizontal: 9),
      decoration: BoxDecoration(color: bg, borderRadius: Radii.pillBorder),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: fg),
          const SizedBox(width: 5),
          Text(
            label,
            style: t.caption.copyWith(
              color: fg,
              fontSize: 11,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}

/// One challan.
///
/// Neutral card, plain amount. The fleet total above carries the red — nine
/// red cards would kill red by the third one.
class ChallanCard extends StatelessWidget {
  const ChallanCard({
    super.key,
    required this.challan,
    this.onTap,
    this.truckNo,
    this.dimmed = false,
    this.footnote,
  });

  final Challan challan;
  final VoidCallback? onTap;

  /// Shown only in the paid list, where rows are not grouped by lorry.
  final String? truckNo;

  final bool dimmed;
  final Widget? footnote;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;

    final bits = <String>[
      if (challan.date != null) shortDate(challan.date!),
      if ((challan.state ?? '').isNotEmpty) challan.state!,
      if ((challan.number ?? '').isNotEmpty) challan.number!,
    ];

    return Opacity(
      opacity: dimmed ? 0.78 : 1,
      child: Material(
        color: c.card,
        borderRadius: Radii.cardBorder,
        child: InkWell(
          onTap: onTap,
          borderRadius: Radii.cardBorder,
          child: Container(
            padding: const EdgeInsets.all(Space.s3),
            decoration: BoxDecoration(
              borderRadius: Radii.cardBorder,
              border: Border.all(color: c.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (truckNo != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: Space.s2),
                    child: Row(
                      children: [
                        if (challan.isPaid)
                          _Badge(
                            label: 'Paid',
                            icon: Icons.check,
                            fg: c.success,
                            bg: c.tint(c.success),
                          ),
                        const SizedBox(width: Space.s2),
                        Text(
                          truckNo!,
                          style: t.caption.copyWith(color: c.textMuted).tnum,
                        ),
                      ],
                    ),
                  ),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        challan.offence ?? 'Offence not recorded',
                        style: t.bodyStrong.copyWith(
                          color: challan.offence == null ? c.textDim : c.text,
                        ),
                      ),
                    ),
                    const SizedBox(width: Space.s3),
                    Text(
                      challan.amount.format(),
                      style: t.bodyStrong.copyWith(color: c.text).tnum,
                    ),
                  ],
                ),
                if (bits.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 5),
                    child: Text(
                      bits.join('  ·  '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.caption.copyWith(color: c.textDim).tnum,
                    ),
                  ),
                if (footnote != null)
                  Padding(
                    padding: const EdgeInsets.only(top: Space.s2 + 1),
                    child: Column(
                      children: [
                        Divider(height: 1, color: c.border),
                        const SizedBox(height: Space.s2),
                        footnote!,
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({
    required this.label,
    required this.icon,
    required this.fg,
    required this.bg,
  });

  final String label;
  final IconData icon;
  final Color fg;
  final Color bg;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 22,
      padding: const EdgeInsets.symmetric(horizontal: 9),
      decoration: BoxDecoration(color: bg, borderRadius: Radii.pillBorder),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: fg),
          const SizedBox(width: 5),
          Text(
            label,
            style: context.text.caption.copyWith(
              color: fg,
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

/// A row of stat, hairline-separated, under a headline figure.
class StatRow extends StatelessWidget {
  const StatRow({super.key, required this.items});

  final List<(String, String)> items;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        for (final (value, label) in items)
          Flexible(
            child: Text.rich(
              TextSpan(
                style: t.caption.copyWith(color: c.textMuted),
                children: [
                  TextSpan(
                    text: value,
                    style: t.caption.copyWith(color: c.text).tnum,
                  ),
                  TextSpan(text: ' $label'),
                ],
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
      ],
    );
  }
}
