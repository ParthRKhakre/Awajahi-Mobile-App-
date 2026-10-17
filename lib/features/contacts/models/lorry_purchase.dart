/// F-139 — what a lorry cost and when it was bought.
///
/// `Truck.purchase_value` (a plain Number of rupees, null when unknown) and
/// `Truck.purchase_date`, added to the backend in PR #72 (17 Oct 2026).
library;

import '../../../core/money/money.dart';

class LorryPurchase {
  const LorryPurchase({this.value, this.date});

  final Money? value;
  final DateTime? date;

  bool get isEmpty => value == null && date == null;

  static LorryPurchase of(Map<dynamic, dynamic> raw) {
    final v = raw['purchase_value'];
    final d = DateTime.tryParse(raw['purchase_date']?.toString() ?? '');
    return LorryPurchase(
      value: v == null || v.toString().trim().isEmpty || v.toString() == 'null'
          ? null
          : Money.from(v),
      date: d?.toLocal(),
    );
  }

  /// The value as the form shows it: rupees, no grouping, no ".0".
  String get typed {
    final m = value;
    if (m == null) return '';
    final rupees = m.paise ~/ 100;
    final p = m.paise % 100;
    return p == 0 ? '$rupees' : '$rupees.${p.toString().padLeft(2, '0')}';
  }
}

/// What `PUT /trucks/:no` is sent for the typed value: rupees as a number,
/// a whole number when there are no paise, null when the box is empty (which
/// clears it, as the web's form does).
///
/// Throws [FormatException] for something that is not an amount, which the
/// form's validator catches first.
num? purchaseValueBody(String typed) {
  final t = typed.trim().replaceAll(',', '');
  if (t.isEmpty) return null;
  final m = Money.tryParse(t);
  if (m == null || m.paise < 0) throw FormatException('Not an amount', typed);
  return m.paise % 100 == 0 ? m.paise ~/ 100 : m.paise / 100;
}

/// `yyyy-MM-dd` of the picked day, as the web's date input sends it.
String? purchaseDateBody(DateTime? d) => d == null
    ? null
    : '${d.year}-${d.month.toString().padLeft(2, '0')}-'
          '${d.day.toString().padLeft(2, '0')}';
