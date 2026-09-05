import 'package:flutter/material.dart';

import '../../../core/money/money.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/time/ist.dart';
import '../models/dashboard.dart';

/// One of the two numbers at the top of Home. Board 09.
class KpiCard extends StatelessWidget {
  const KpiCard({
    super.key,
    required this.icon,
    required this.iconColour,
    required this.label,
    required this.figure,
    required this.unit,
    required this.footnote,
    this.onTap,
  });

  final IconData icon;
  final Color iconColour;
  final String label;
  final String figure;
  final String unit;
  final String footnote;

  /// Null leaves the card inert, exactly as it was before it could be tapped.
  /// The figure is the headline, so the whole card is the target rather than
  /// a chevron nobody's thumb can find.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;

    // Material carries the fill so the ink splash draws above it; a Container
    // with its own opaque colour would swallow the ripple entirely.
    return Material(
      color: c.card,
      borderRadius: Radii.cardBorder,
      child: InkWell(
        onTap: onTap,
        borderRadius: Radii.cardBorder,
        child: Container(
          padding: const EdgeInsets.all(13),
          decoration: BoxDecoration(
            borderRadius: Radii.cardBorder,
            border: Border.all(color: c.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(icon, size: 16, color: iconColour),
                  const SizedBox(width: 7),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.caption.copyWith(color: c.textMuted),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(
                    figure,
                    style: t.display.copyWith(fontSize: 32, height: 1).tnum,
                  ),
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(
                      unit,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.label.copyWith(color: c.textMuted),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 5),
              Text(
                footnote,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: t.caption.copyWith(color: c.textDim).tnum,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One third of the in / out / net strip.
class MoneyCell extends StatelessWidget {
  const MoneyCell({
    super.key,
    required this.value,
    required this.label,
    this.colour,
  });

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
          // Three lakh-scale figures across a 360dp screen is tight. Compact
          // is legitimate here because the full number lives one tap away on
          // the Money tab; scaleDown then guarantees it never clips.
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

/// A stacked proportion bar. Segment values are weights, not percentages —
/// they are normalised here so a caller never has to make them sum to 1.
class Meter extends StatelessWidget {
  const Meter({super.key, required this.segments, this.height = 8});

  final List<({double value, Color colour})> segments;
  final double height;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final total = segments.fold<double>(
      0,
      (a, s) => a + (s.value <= 0 ? 0 : s.value),
    );

    return ClipRRect(
      borderRadius: BorderRadius.circular(height / 2),
      child: SizedBox(
        height: height,
        child: total <= 0
            ? ColoredBox(color: c.surface2, child: const SizedBox.expand())
            : Row(
                // A ColoredBox with no child has no intrinsic height, and the
                // default centre alignment lets it collapse to zero — a bar
                // that occupies its row and paints nothing. The SizedBox above
                // bounds the height, so stretching into it is safe.
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final s in segments)
                    if (s.value > 0)
                      Expanded(
                        flex: (s.value / total * 10000).round().clamp(1, 10000),
                        child: ColoredBox(color: s.colour),
                      ),
                ],
              ),
      ),
    );
  }
}

/// One line of the recent-activity feed.
class ActivityRow extends StatelessWidget {
  const ActivityRow({super.key, required this.item});

  final ActivityItem item;

  static ({IconData icon, Color Function(AppColors) colour}) _look(
    ActivityKind kind,
  ) {
    switch (kind) {
      case ActivityKind.paid:
        return (icon: Icons.south_west, colour: (c) => c.success);
      case ActivityKind.created:
        return (icon: Icons.note_add_outlined, colour: (c) => c.primary);
      case ActivityKind.approved:
        return (icon: Icons.check_circle_outline, colour: (c) => c.success);
      case ActivityKind.voided:
        return (icon: Icons.block, colour: (c) => c.warning);
      case ActivityKind.deleted:
        return (icon: Icons.delete_outline, colour: (c) => c.danger);
      case ActivityKind.other:
        // Anything the backend starts writing that this build has never seen
        // still gets a row, a neutral mark and the server's own wording.
        return (icon: Icons.circle_outlined, colour: (c) => c.textMuted);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final look = _look(item.kind);
    final colour = look.colour(c);

    final when = item.at;
    final trailing = [
      // Not lowercased. Past a week `relative` returns an absolute date, and
      // folding that gives "9 aug" — the same bug the compliance screens had.
      // This line stands alone rather than sitting mid-sentence, so it wants
      // `relative` as-is, not `relativePhrase`.
      if (when != null) relative(when),
      if (item.hasActor) item.actorName,
    ].join('  ·  ');

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: Space.s3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: c.tint(colour),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(look.icon, size: 16, color: colour),
          ),
          const SizedBox(width: Space.s3),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.summary,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: t.label.copyWith(
                    color: c.text,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                if (trailing.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(trailing, style: t.caption.copyWith(color: c.textDim)),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
