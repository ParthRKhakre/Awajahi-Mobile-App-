import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../models/report_insights.dart';

/// F-151 — the headline figures in a two-wide grid, then each chart as
/// labelled horizontal bars. Bars rather than a chart package: on a phone a
/// bar with its name and amount beside it is the readable chart, and it
/// needs no axis.
class ReportInsightsView extends StatelessWidget {
  const ReportInsightsView({super.key, required this.insights});

  final ReportInsights insights;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    Color tone(Tone x) => switch (x) {
      Tone.good => c.success,
      Tone.bad => c.danger,
      Tone.warn => c.warning,
      Tone.plain => c.text,
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (insights.headlines.isNotEmpty)
          LayoutBuilder(
            builder: (context, box) {
              final w = (box.maxWidth - Space.s3) / 2;
              return Wrap(
                spacing: Space.s3,
                runSpacing: Space.s3,
                children: [
                  for (final h in insights.headlines)
                    Container(
                      width: w,
                      padding: const EdgeInsets.all(Space.s3),
                      decoration: BoxDecoration(
                        color: c.card,
                        borderRadius: Radii.cardBorder,
                        border: Border.all(color: c.border),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            h.label,
                            style: t.caption.copyWith(color: c.textMuted),
                          ),
                          const SizedBox(height: 2),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              h.value,
                              style: t.titleM
                                  .copyWith(color: tone(h.tone))
                                  .tnum,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              );
            },
          ),
        for (final chart in insights.charts) ...[
          const SizedBox(height: Space.s4),
          Container(
            padding: const EdgeInsets.all(Space.s4),
            decoration: BoxDecoration(
              color: c.card,
              borderRadius: Radii.cardBorder,
              border: Border.all(color: c.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(chart.title, style: t.bodyStrong.copyWith(color: c.text)),
                if (chart.note case final note?)
                  Text(note, style: t.caption.copyWith(color: c.textDim)),
                const SizedBox(height: Space.s3),
                for (final b in chart.bars) _BarRow(bar: b, scale: chart),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _BarRow extends StatelessWidget {
  const _BarRow({required this.bar, required this.scale});

  final Bar bar;
  final BarChart scale;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final max = scale.scale.paise;
    final frac = max == 0 ? 0.0 : bar.value.abs.paise / max;
    final colour = bar.value.isNegative ? c.danger : c.primary;
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  bar.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.caption.copyWith(color: c.textMuted),
                ),
              ),
              Text(
                bar.value.format(),
                style: t.caption.copyWith(color: colour).tnum,
              ),
            ],
          ),
          const SizedBox(height: 3),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              value: frac.clamp(0.0, 1.0),
              minHeight: 6,
              color: colour,
              backgroundColor: c.surface2,
            ),
          ),
        ],
      ),
    );
  }
}
