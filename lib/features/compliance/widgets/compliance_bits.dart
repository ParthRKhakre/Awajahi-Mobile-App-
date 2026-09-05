import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/time/ist.dart';
import '../models/compliance.dart';

/// F2-02 — the colour rule, in exactly one place.
///
/// Expired is red, within 30 days is amber, valid is green. This is the screen
/// red exists for; because every other screen refuses to spend it on
/// decoration, a red badge here reads as "a checkpoint will stop this lorry
/// today" rather than as styling.
Color expiryColour(BuildContext context, ExpiryState? state) {
  final c = context.colors;
  return switch (state) {
    ExpiryState.expired => c.danger,
    ExpiryState.soon => c.warning,
    ExpiryState.valid => c.success,
    null => c.textDim,
  };
}

class ExpiryBadge extends StatelessWidget {
  const ExpiryBadge({super.key, required this.entry, this.compact = false});

  final ComplianceDate entry;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final colour = expiryColour(context, entry.state);

    return Container(
      height: compact ? 18 : 22,
      padding: EdgeInsets.symmetric(horizontal: compact ? 7 : 9),
      decoration: BoxDecoration(
        color: entry.isRecorded
            ? c.tint(colour)
            : c.textMuted.withValues(alpha: 0.10),
        borderRadius: Radii.pillBorder,
      ),
      // A Row with mainAxisSize.min, not `alignment` — an unconstrained
      // Container with an alignment expands to fill, which stretched every
      // badge across the full card width inside a Wrap.
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            compact
                ? '${entry.doc.label} ${entry.isRecorded ? shortDate(entry.date!) : '—'}'
                : entry.label,
            style: t.caption
                .copyWith(
                  color: colour,
                  fontSize: compact ? 10 : 11,
                  fontWeight: FontWeight.w600,
                )
                .tnum,
          ),
        ],
      ),
    );
  }
}

/// Where a date came from. Not a warning — a note about provenance. When the
/// API and a typed value disagree, this is how you know which to doubt.
class SourceChip extends StatelessWidget {
  const SourceChip({super.key, required this.source});

  final DateSource source;

  @override
  Widget build(BuildContext context) {
    if (source == DateSource.unknown) return const SizedBox.shrink();
    final c = context.colors;
    final manual = source == DateSource.manual;
    final colour = manual ? c.warning : c.textMuted;

    return Container(
      height: 16,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      decoration: BoxDecoration(
        color: c.tint(colour),
        borderRadius: Radii.pillBorder,
      ),
      alignment: Alignment.center,
      child: Text(
        manual ? 'TYPED IN' : 'API',
        style: context.text.caption.copyWith(
          color: colour,
          fontSize: 9.5,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.4,
        ),
      ),
    );
  }
}

/// F2-05 — the only thing on the screen that stops the lorry today, so it goes
/// first and it is not a chip.
class BlacklistCard extends StatelessWidget {
  const BlacklistCard({super.key, required this.reasons});

  final List<String> reasons;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return Container(
      padding: const EdgeInsets.all(Space.s4),
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: Radii.cardBorder,
        border: Border.all(color: c.danger.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: c.tint(c.danger),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(Icons.warning_amber_rounded, size: 20, color: c.danger),
          ),
          const SizedBox(width: Space.s3 - 1),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Blacklisted by the RTO',
                  style: t.bodyStrong.copyWith(color: c.danger),
                ),
                const SizedBox(height: 5),
                // The RTO's own wording, rendered verbatim — not paraphrased.
                if (reasons.isEmpty)
                  Text(
                    'No reason given.',
                    style: t.caption.copyWith(color: c.textMuted, height: 1.55),
                  )
                else
                  ...reasons.map(
                    (r) => Padding(
                      padding: const EdgeInsets.only(bottom: 2),
                      child: Text(
                        '· $r',
                        style: t.caption.copyWith(
                          color: c.textMuted,
                          height: 1.55,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Three counters. "Unknown" is deliberately separate from "valid" — a lorry
/// with nothing on record is not compliant, it is unmeasured.
class ComplianceCounters extends StatelessWidget {
  const ComplianceCounters({super.key, required this.fleet});

  final FleetCompliance fleet;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;

    Widget cell(int n, String label, Color colour, {bool outline = false}) {
      return Expanded(
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 11),
          decoration: BoxDecoration(
            color: c.card,
            borderRadius: Radii.cardBorder,
            border: Border.all(
              color: outline ? colour.withValues(alpha: 0.30) : c.border,
            ),
          ),
          child: Column(
            children: [
              Text('$n', style: t.titleL.copyWith(color: colour).tnum),
              const SizedBox(height: 2),
              Text(
                label,
                style: t.caption.copyWith(color: c.textMuted),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
    }

    return Row(
      children: [
        cell(
          fleet.expiredCount,
          'Expired',
          c.danger,
          outline: fleet.expiredCount > 0,
        ),
        const SizedBox(width: Space.s2 + 2),
        cell(
          fleet.soonCount,
          'Next 30 days',
          c.warning,
          outline: fleet.soonCount > 0,
        ),
        const SizedBox(width: Space.s2 + 2),
        cell(fleet.validCount, 'All valid', c.success),
        if (fleet.unknownCount > 0) ...[
          const SizedBox(width: Space.s2 + 2),
          cell(fleet.unknownCount, 'Not checked', c.textDim),
        ],
      ],
    );
  }
}
