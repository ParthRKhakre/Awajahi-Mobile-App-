/// F0-13 — the one money type.
///
/// The API returns the same concept in two shapes (plan §3.4): Decimal128 is
/// globally serialised to a **String** (`"1500.00"`) for `Expense.amount`,
/// `Driver.current_balance` and every Invoice field, but arrives as a plain
/// **number** for `Trip.amount`, `TripCharge.amount`, `PartyPayment.amount` and
/// `ShopKhataAccount.credit`.
///
/// So there is exactly one place that decodes money, and `double.parse` never
/// appears at a call site. Values are held as integer paise — no binary
/// floating point touches a rupee amount at any point.
library;

class Money implements Comparable<Money> {
  const Money._(this.paise);

  /// The amount in integer paise. 1 rupee == 100 paise.
  final int paise;

  static const zero = Money._(0);

  factory Money.fromPaise(int paise) => Money._(paise);
  factory Money.fromRupees(int rupees) => Money._(rupees * 100);

  static final _digits = RegExp(r'^\d+$');

  /// Decodes either API representation, plus `null`.
  ///
  /// Throws [FormatException] on anything else — a silently-zeroed amount is
  /// far worse than a crash in a debug build.
  factory Money.from(Object? value) {
    if (value == null) return zero;
    if (value is Money) return value;
    if (value is int) return Money._(value * 100);
    if (value is double) return Money._((value * 100).round());
    if (value is String) return Money._(_parse(value));
    // Decimal128 sometimes rides in as {"$numberDecimal": "1500.00"}.
    if (value is Map && value[r'$numberDecimal'] != null) {
      return Money._(_parse(value[r'$numberDecimal'].toString()));
    }
    throw FormatException('Not a money value: ${value.runtimeType} — $value');
  }

  /// Lenient parse for text the user typed. Returns null rather than throwing.
  static Money? tryParse(String input) {
    try {
      return Money._(_parse(input));
    } on FormatException {
      return null;
    }
  }

  static int _parse(String raw) {
    var s = raw.trim().replaceAll('₹', '').replaceAll(',', '').trim();
    if (s.isEmpty) throw FormatException('Empty money string: "$raw"');

    var negative = false;
    if (s.startsWith('-')) {
      negative = true;
      s = s.substring(1);
    } else if (s.startsWith('+')) {
      s = s.substring(1);
    }

    final dot = s.indexOf('.');
    var whole = dot < 0 ? s : s.substring(0, dot);
    final frac = dot < 0 ? '' : s.substring(dot + 1);
    if (whole.isEmpty) whole = '0';

    if (!_digits.hasMatch(whole) ||
        (frac.isNotEmpty && !_digits.hasMatch(frac))) {
      throw FormatException('Not a money string: "$raw"');
    }

    // Keep three decimal places so the third can round the second.
    final f = frac.padRight(3, '0').substring(0, 3);
    var p = int.parse(whole) * 100 + int.parse(f.substring(0, 2));
    if (int.parse(f[2]) >= 5) p += 1;
    return negative ? -p : p;
  }

  bool get isZero => paise == 0;
  bool get isNegative => paise < 0;
  Money get abs => Money._(paise.abs());

  Money operator +(Money other) => Money._(paise + other.paise);
  Money operator -(Money other) => Money._(paise - other.paise);
  Money operator -() => Money._(-paise);
  Money operator *(int factor) => Money._(paise * factor);

  bool operator >(Money other) => paise > other.paise;
  bool operator <(Money other) => paise < other.paise;
  bool operator >=(Money other) => paise >= other.paise;
  bool operator <=(Money other) => paise <= other.paise;

  static Money sum(Iterable<Money> values) =>
      values.fold(zero, (a, b) => a + b);

  /// Indian digit grouping — 2,2,3, never Western.
  ///
  /// Implemented here rather than via `NumberFormat('en_IN')` deliberately: the
  /// grouping is the single most visible "does this app know its users" tell in
  /// the whole product, and it is not worth leaving to whether a given intl
  /// release ships the right CLDR pattern.
  static String _group(String digits) {
    if (digits.length <= 3) return digits;
    final last3 = digits.substring(digits.length - 3);
    var rest = digits.substring(0, digits.length - 3);
    final parts = <String>[];
    while (rest.length > 2) {
      parts.insert(0, rest.substring(rest.length - 2));
      rest = rest.substring(0, rest.length - 2);
    }
    if (rest.isNotEmpty) parts.insert(0, rest);
    return '${parts.join(',')},$last3';
  }

  /// `₹1,23,456` — decimals only when they are non-zero.
  ///
  /// [signed] forces a leading `+` on positive values, for money-in rows where
  /// direction is part of the reading.
  String format({bool symbol = true, bool signed = false}) {
    final neg = paise < 0;
    final v = paise.abs();
    final rupees = _group((v ~/ 100).toString());
    final p = v % 100;
    final body = p == 0 ? rupees : '$rupees.${p.toString().padLeft(2, '0')}';
    final sign = neg ? '−' : (signed ? '+' : '');
    return '$sign${symbol ? '₹' : ''}$body';
  }

  /// Two decimal places of [paise] divided by [unitInPaise], rounded with
  /// integer arithmetic.
  ///
  /// Float division gets this wrong at exactly the values that matter:
  /// `1196500 / 100000` is 11.9649999… in binary, so `toStringAsFixed(2)`
  /// yields "11.96" where the correct answer is 11.97.
  static String _scaled(int paise, int unitInPaise) {
    final hundredths = (paise * 100 + unitInPaise ~/ 2) ~/ unitInPaise;
    final whole = hundredths ~/ 100;
    final frac = hundredths % 100;
    return frac == 0 ? '$whole' : '$whole.${frac.toString().padLeft(2, '0')}';
  }

  /// `₹11.97L` — for the one or two places a full figure will not fit.
  ///
  /// Only legitimate when the exact value appears elsewhere on the same screen.
  String compact({bool symbol = true}) {
    final v = paise.abs();
    final sign = paise < 0 ? '−' : '';
    final sym = symbol ? '₹' : '';

    const crore = 1000000000; // 1,00,00,000 rupees in paise
    const lakh = 10000000; //       1,00,000 rupees in paise

    if (v >= crore) return '$sign$sym${_scaled(v, crore)}Cr';
    if (v >= lakh) return '$sign$sym${_scaled(v, lakh)}L';
    return format(symbol: symbol);
  }

  /// The wire format for a POST body. Always a plain decimal string with two
  /// places — never a locale-formatted one.
  String toJson() {
    final neg = paise < 0;
    final v = paise.abs();
    return '${neg ? '-' : ''}${v ~/ 100}.${(v % 100).toString().padLeft(2, '0')}';
  }

  @override
  int compareTo(Money other) => paise.compareTo(other.paise);

  @override
  bool operator ==(Object other) => other is Money && other.paise == paise;

  @override
  int get hashCode => paise.hashCode;

  @override
  String toString() => format();
}
