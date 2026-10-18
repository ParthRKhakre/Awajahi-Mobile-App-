import '../../../core/money/money.dart';
import 'report.dart';

/// F-151 — what sits above a report's rows: headline figures and bar
/// charts, as the web's Receivables and Trip P&L pages show them.
///
/// Headline figures come from what covers the whole period — the server's
/// `summary` for receivables, the `totals` row for the rest — never from
/// the one page of rows on screen. Charts are of the rows on that page and
/// say so.

enum Tone { plain, good, bad, warn }

class Headline {
  const Headline(this.label, this.value, {this.tone = Tone.plain});

  final String label;
  final String value;
  final Tone tone;
}

class Bar {
  const Bar(this.label, this.value);

  final String label;
  final Money value;
}

class BarChart {
  const BarChart(this.title, this.bars, {this.note});

  final String title;
  final List<Bar> bars;

  /// "Top 8 on this page" and the like.
  final String? note;

  /// Positive and negative bars share one scale: the largest magnitude.
  Money get scale =>
      bars.fold(Money.zero, (m, b) => b.value.abs > m ? b.value.abs : m);
}

class ReportInsights {
  const ReportInsights({this.headlines = const [], this.charts = const []});

  final List<Headline> headlines;
  final List<BarChart> charts;

  bool get isEmpty => headlines.isEmpty && charts.isEmpty;
}

Money _m(Object? v) {
  try {
    return v == null ? Money.zero : Money.from(v);
  } on FormatException {
    return Money.zero;
  }
}

/// The receivables page: four figures, ageing, the biggest debtors.
ReportInsights? _receivables(Map<String, Object?> s) {
  if (!s.containsKey('total_receivable')) return null;
  final overdue = _m(s['overdue_amount']);
  return ReportInsights(
    headlines: [
      Headline('Total receivable', _m(s['total_receivable']).format()),
      Headline(
        'Overdue',
        overdue.format(),
        tone: overdue.paise > 0 ? Tone.bad : Tone.plain,
      ),
      Headline('Not yet due', _m(s['current_outstanding']).format()),
      Headline(
        'Received this period',
        _m(s['amount_received']).format(),
        tone: Tone.good,
      ),
    ],
    charts: [
      if (s['ageing_buckets'] case final List buckets)
        if (buckets.any((b) => b is Map && _m(b['amount']).paise > 0))
          BarChart('Ageing (days outstanding)', [
            for (final b in buckets)
              if (b is Map) Bar('${b['bucket']} days', _m(b['amount'])),
          ]),
      if (s['top_customers'] case final List top)
        if (top.isNotEmpty)
          BarChart('Who owes the most', [
            for (final c in top)
              if (c is Map)
                Bar(
                  c['customer_name']?.toString() ?? 'Unknown',
                  _m(c['amount']),
                ),
          ]),
    ],
  );
}

String _pct(Money part, Money whole) {
  if (whole.paise == 0) return '—';
  final tenths = (part.paise * 1000 / whole.paise).round();
  final a = tenths.abs();
  return '${tenths < 0 ? '−' : ''}${a ~/ 10}.${a % 10}%';
}

/// Headlines for a report without a summary, from its totals row.
List<Headline> _fromTotals(ReportResult r) {
  final t = r.totals;
  if (t == null || t.isEmpty) return const [];
  Money v(String k) => _m(t[k]);
  switch (r.key) {
    case 'trip_pl':
      final pl = v('pl');
      return [
        Headline('Revenue', v('revenue').format()),
        Headline('Expenses', v('expenses').format()),
        Headline(
          'Net P&L',
          pl.format(),
          tone: pl.isNegative ? Tone.bad : Tone.good,
        ),
        Headline(
          'Margin',
          _pct(pl, v('revenue')),
          tone: pl.isNegative ? Tone.bad : Tone.plain,
        ),
        if (r.totalRows > 0)
          Headline(
            'Average per trip',
            Money.fromPaise(pl.paise ~/ r.totalRows).format(),
          ),
      ];
    case 'advances':
      final out = v('advance_issued') - v('advance_settled');
      return [
        Headline('Issued', v('advance_issued').format()),
        Headline('Settled', v('advance_settled').format(), tone: Tone.good),
        Headline(
          'Still with drivers',
          out.format(),
          tone: out.paise > 0 ? Tone.warn : Tone.plain,
        ),
      ];
  }
  // Any other report: each money total it declares, under its own label.
  return [
    for (final c in r.visibleColumns)
      if (c.type == ColumnType.money && t.containsKey(c.key))
        Headline('Total ${c.label.toLowerCase()}', v(c.key).format()),
  ];
}

/// Which column a report charts, and by what. A report not listed charts
/// its first money column against its first text column.
const _chartOf = {
  'trip_pl': ('pl', 'P&L by trip'),
  'truck_costs': ('total_cost', 'Cost by lorry'),
  'advances': ('balance', 'Balance with each driver'),
};

const chartBars = 8;

BarChart? _rowsChart(ReportResult r) {
  final cols = r.visibleColumns;
  final text = cols.where((c) => c.type == ColumnType.text).toList();
  if (text.isEmpty || r.rows.length < 2) return null;
  final pick = _chartOf[r.key];
  final money = cols.where((c) => c.type == ColumnType.money).toList();
  final col = pick == null
      ? (money.isEmpty ? null : money.first)
      : money.where((c) => c.key == pick.$1).firstOrNull;
  if (col == null) return null;

  final bars = [
    for (final row in r.rows)
      Bar(text.first.format(row[text.first.key]), _m(row[col.key])),
  ]..sort((a, b) => b.value.abs.compareTo(a.value.abs));
  final shown = bars.take(chartBars).where((b) => b.value.paise != 0).toList();
  if (shown.length < 2) return null;
  return BarChart(
    pick?.$2 ?? '${col.label} by ${text.first.label.toLowerCase()}',
    shown,
    note: r.hasMore || bars.length > shown.length
        ? 'The biggest ${shown.length} on this page'
        : null,
  );
}

ReportInsights reportInsights(ReportResult r) {
  final fromSummary = r.summary == null ? null : _receivables(r.summary!);
  if (fromSummary != null) return fromSummary;
  final chart = _rowsChart(r);
  return ReportInsights(headlines: _fromTotals(r), charts: [?chart]);
}

/// The web's period presets, minus "custom", in its order.
const reportPeriods = <(String, String)>[
  ('thisMonth', 'This month'),
  ('lastMonth', 'Last month'),
  ('last3Months', 'Last 3 months'),
  ('thisFY', 'This FY'),
  ('thisWeek', 'This week'),
  ('today', 'Today'),
];
