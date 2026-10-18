import '../../../core/money/money.dart';
import '../../../core/time/ist.dart';

/// F6-04, 05, 06 — one renderer for every report.
///
/// `GET /reports` lists what exists and `GET /reports/:key` answers with a
/// self-describing envelope: the columns declare their own labels and types,
/// so the app never needs to know what a report *is*. A report added on the
/// server appears here without an app release.
///
/// Note this endpoint answers at the top level rather than under `data`.

/// What a column holds, which is all the renderer needs to format it.
enum ColumnType {
  money,
  number,
  date,
  text;

  static ColumnType from(Object? raw) => switch (raw?.toString()) {
    'money' => ColumnType.money,
    'number' => ColumnType.number,
    'date' => ColumnType.date,
    // An unrecognised type renders as text rather than being dropped: a
    // column the server added is still worth showing.
    _ => ColumnType.text,
  };
}

class ReportColumn {
  const ReportColumn({
    required this.key,
    required this.label,
    required this.type,
    this.views = const [],
  });

  final String key;
  final String label;
  final ColumnType type;

  /// Which views this column belongs to. Empty means every view.
  final List<String> views;

  bool showsIn(String view) => views.isEmpty || views.contains(view);

  /// Right-aligned, tabular, and the widest — the columns people compare
  /// down rather than read across.
  bool get isNumeric => type == ColumnType.money || type == ColumnType.number;

  static List<ReportColumn> decode(Object? raw) {
    if (raw is! List) return const [];
    final out = <ReportColumn>[];
    for (final c in raw) {
      if (c is! Map) continue;
      final key = c['key']?.toString();
      if (key == null || key.isEmpty) continue;
      out.add(
        ReportColumn(
          key: key,
          label: c['label']?.toString() ?? key,
          type: ColumnType.from(c['type']),
          views: [
            if (c['views'] is List)
              for (final v in c['views'] as List) v.toString(),
          ],
        ),
      );
    }
    return out;
  }

  /// Formats one cell. Money is the reason this exists: every report ships
  /// its amounts in rupees, and half of them as Decimal128 strings.
  String format(Object? value) {
    if (value == null) return '—';
    switch (type) {
      case ColumnType.money:
        return Money.from(value).format();
      case ColumnType.number:
        final n = value is num ? value : num.tryParse(value.toString());
        if (n == null) return value.toString();
        return n == n.roundToDouble()
            ? n.toInt().toString()
            : n.toStringAsFixed(2);
      case ColumnType.date:
        final d = DateTime.tryParse(value.toString());
        return d == null ? value.toString() : shortDate(d);
      case ColumnType.text:
        final s = value.toString().trim();
        return s.isEmpty ? '—' : s;
    }
  }
}

/// One entry in `GET /reports`.
class ReportMeta {
  const ReportMeta({
    required this.key,
    required this.label,
    this.views = const [],
    this.defaultView,
  });

  final String key;
  final String label;
  final List<String> views;
  final String? defaultView;

  static List<ReportMeta> decode(Object? raw) {
    if (raw is! List) return const [];
    final out = <ReportMeta>[];
    for (final r in raw) {
      if (r is! Map) continue;
      final key = r['key']?.toString();
      if (key == null || key.isEmpty) continue;
      out.add(
        ReportMeta(
          key: key,
          label: r['label']?.toString() ?? key,
          views: [
            if (r['views'] is List)
              for (final v in r['views'] as List) v.toString(),
          ],
          defaultView: r['defaultView']?.toString(),
        ),
      );
    }
    return out;
  }
}

/// A rendered report: its columns, its rows, and whatever it totals.
class ReportResult {
  const ReportResult({
    required this.key,
    required this.label,
    required this.view,
    required this.views,
    required this.columns,
    required this.rows,
    this.totals,
    this.summary,
    this.period,
    this.page = 1,
    this.totalPages = 1,
    this.totalRows = 0,
  });

  final String key;
  final String label;
  final String view;
  final List<String> views;
  final List<ReportColumn> columns;
  final List<Map<String, Object?>> rows;

  /// The totals row, when the report declares one. Keyed by column.
  final Map<String, Object?>? totals;

  /// What a report's own `summary()` adds — receivables has one, the others
  /// do not. Kept raw; report_insights.dart reads it.
  final Map<String, Object?>? summary;

  /// The preset the server applied (`thisFY`, `lastMonth`…), or null for a
  /// report with no period.
  final String? period;

  final int page;
  final int totalPages;
  final int totalRows;

  bool get isEmpty => rows.isEmpty;
  bool get hasMore => page < totalPages;

  /// Only the columns this view actually uses. A report can declare columns
  /// for a "compare" view and a "detail" view in one list.
  List<ReportColumn> get visibleColumns =>
      columns.where((c) => c.showsIn(view)).toList();

  static int _int(Object? v, int fallback) =>
      v is num ? v.toInt() : (int.tryParse('$v') ?? fallback);

  factory ReportResult.fromJson(Map<dynamic, dynamic> res) {
    final report = res['report'] is Map ? res['report'] as Map : const {};
    final pagination = res['pagination'] is Map
        ? res['pagination'] as Map
        : const {};
    final rawRows = res['rows'];

    return ReportResult(
      key: report['key']?.toString() ?? '',
      label: report['label']?.toString() ?? 'Report',
      view: res['view']?.toString() ?? '',
      views: [
        if (res['views'] is List)
          for (final v in res['views'] as List) v.toString(),
      ],
      columns: ReportColumn.decode(res['columns']),
      rows: [
        if (rawRows is List)
          for (final r in rawRows)
            if (r is Map) r.map((k, v) => MapEntry(k.toString(), v)),
      ],
      totals: res['totals'] is Map
          ? (res['totals'] as Map).map((k, v) => MapEntry(k.toString(), v))
          : null,
      summary: res['summary'] is Map
          ? (res['summary'] as Map).map((k, v) => MapEntry(k.toString(), v))
          : null,
      period: res['period'] is Map
          ? (res['period'] as Map)['preset']?.toString()
          : null,
      page: _int(pagination['page'], 1),
      totalPages: _int(pagination['totalPages'], 1),
      totalRows: _int(pagination['total'], 0),
    );
  }
}
