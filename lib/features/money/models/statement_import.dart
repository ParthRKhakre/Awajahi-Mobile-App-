import '../../../core/money/money.dart';

/// F-157 — one line read out of a bank statement by
/// `POST /expenses/parse-statement`, before anything is saved.
///
/// Kept as the server sent it, with only `included` changed, because
/// `confirm-import` takes the same list back — date, description, amount,
/// type, category — and books every ticked line as a draft.
class StatementLine {
  const StatementLine(this.raw, {this.included = true});

  final Map<String, Object?> raw;
  final bool included;

  String get description => raw['description']?.toString().trim() ?? '';
  DateTime? get date => DateTime.tryParse(raw['date']?.toString() ?? '');

  /// Money out becomes a draft expense; money in a draft payment from an
  /// "Unassigned" customer, sorted out when it is approved.
  bool get incoming => raw['type']?.toString() == 'credit';

  Money get amount {
    try {
      return Money.from(raw['amount'] ?? 0).abs;
    } on FormatException {
      return Money.zero;
    }
  }

  StatementLine toggled() => StatementLine(raw, included: !included);

  Map<String, Object?> toJson() => {...raw, 'included': included};

  static List<StatementLine> decodeAll(Object? data) => [
    if (data is List)
      for (final r in data)
        if (r is Map)
          StatementLine({
            for (final e in r.entries) e.key.toString(): e.value,
          }, included: r['included'] != false),
  ];
}

/// The server reads CSV, Excel and PDF statements, up to 10 MB and 2,000
/// lines.
const statementExtensions = ['csv', 'xls', 'xlsx', 'pdf'];
const statementMaxBytes = 10 * 1024 * 1024;

String statementMime(String path) {
  final ext = path.split('.').last.toLowerCase();
  return switch (ext) {
    'csv' => 'text/csv',
    'xls' => 'application/vnd.ms-excel',
    'xlsx' =>
      'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    _ => 'application/pdf',
  };
}

({int count, Money out, Money inc}) statementTotals(
  Iterable<StatementLine> lines,
) {
  final ticked = lines.where((l) => l.included).toList();
  return (
    count: ticked.length,
    out: Money.sum(ticked.where((l) => !l.incoming).map((l) => l.amount)),
    inc: Money.sum(ticked.where((l) => l.incoming).map((l) => l.amount)),
  );
}
