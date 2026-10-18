import '../../../core/money/money.dart';
import 'books.dart';
import 'money_overview.dart';

/// F-148 — what hangs off a vendor bill: the expenses that paid it, the
/// hired-lorry trips it is for, and the bill it might be a copy of.

String? _str(Object? v) {
  final s = v?.toString().trim();
  return s == null || s.isEmpty ? null : s;
}

Money _money(Object? v) {
  if (v is Map && v[r'$numberDecimal'] != null) v = v[r'$numberDecimal'];
  try {
    return v == null ? Money.zero : Money.from(v);
  } on FormatException {
    return Money.zero;
  }
}

/// `GET /purchase-invoices/check-duplicate` — an earlier bill with the same
/// number from a vendor whose name starts the same way.
class BillDuplicate {
  const BillDuplicate({
    required this.id,
    required this.number,
    required this.vendor,
    required this.total,
    this.date,
  });

  final String id;
  final String number;
  final String vendor;
  final Money total;
  final DateTime? date;

  /// Null when the server says it is not a duplicate.
  static BillDuplicate? fromJson(Object? data) {
    if (data is! Map || data['is_duplicate'] != true) return null;
    final m = data['existing_invoice'];
    if (m is! Map) return null;
    return BillDuplicate(
      id: _str(m['purchase_invoice_id']) ?? '',
      number: _str(m['invoice_no']) ?? '',
      vendor: _str(m['vendor_name']) ?? '',
      total: _money(m['total_amount']),
      date: DateTime.tryParse(m['invoice_date']?.toString() ?? ''),
    );
  }
}

/// One of `linked_expenses` on `GET /purchase-invoices/:id`.
class LinkedExpense {
  const LinkedExpense({
    required this.id,
    required this.amount,
    this.txnNo,
    this.date,
    this.title,
    this.voided = false,
  });

  final String id;
  final Money amount;
  final String? txnNo;
  final DateTime? date;
  final String? title;

  /// Still listed, but the server leaves it out of what the bill counts as
  /// paid.
  final bool voided;

  static List<LinkedExpense> decodeAll(Object? data) => [
    if (data is List)
      for (final e in data)
        if (e is Map && _str(e['expense_id']) != null)
          LinkedExpense(
            id: _str(e['expense_id'])!,
            amount: _money(e['amount']),
            txnNo: _str(e['txn_no']) ?? _str(e['expense_no']),
            date: DateTime.tryParse(e['date']?.toString() ?? ''),
            title: _str(e['sub_category']) ?? _str(e['category']),
            voided: _str(e['status']) == 'voided',
          ),
  ];
}

/// The parts of `GET /purchase-invoices/:id` the bill sheet adds to the
/// list row.
class BillLinks {
  const BillLinks({this.expenses = const [], this.tripIds = const []});

  final List<LinkedExpense> expenses;
  final List<String> tripIds;

  static BillLinks fromJson(Object? data) {
    if (data is! Map) return const BillLinks();
    return BillLinks(
      expenses: LinkedExpense.decodeAll(data['linked_expenses']),
      tripIds: [
        if (data['trip_ids'] case final List ids)
          for (final id in ids) ?_str(id),
      ],
    );
  }
}

/// One of `GET /purchase-invoices/market-trips` — a trip run on a hired
/// lorry, which is what a truck-hire bill is for.
class MarketTrip {
  const MarketTrip({
    required this.id,
    this.number,
    this.truckNo,
    this.route,
    this.date,
    this.hireCost = Money.zero,
  });

  final String id;
  final String? number;
  final String? truckNo;
  final String? route;
  final DateTime? date;
  final Money hireCost;

  static String? _place(Object? v) {
    final s = _str(v);
    return s?.split(',').first.trim();
  }

  static List<MarketTrip> decodeAll(Object? data) => [
    if (data is List)
      for (final t in data)
        if (t is Map && _str(t['trip_id']) != null)
          MarketTrip(
            id: _str(t['trip_id'])!,
            number: _str(t['trip_number']),
            truckNo: _str(t['truck_no']),
            route: switch (t['route']) {
              final Map r when _place(r['origin']) != null => [
                _place(r['origin']),
                ?_place(r['destination']),
              ].join(' → '),
              _ => null,
            },
            date: DateTime.tryParse(t['start_date']?.toString() ?? ''),
            hireCost: _money(t['truck_hire_cost']),
          ),
  ];
}

/// The bill-payment modes the sheet offers, as the expense they become
/// spells them. "Other" has no expense equivalent, so it cannot be logged.
String? expenseModeFor(String billMode) => switch (billMode) {
  'bank_transfer' => 'bank',
  'upi' => 'upi',
  'cash' => 'cash',
  'cheque' => 'cheque',
  _ => null,
};

/// Expenses in the order the link picker shows them: the bill's vendor
/// first, then those for exactly what is still owed, then the rest — each
/// group newest first, as the server sent them.
List<Transaction> rankForBill(List<Transaction> rows, VendorBill bill) {
  final vendor = bill.vendor.trim().toLowerCase();
  int rank(Transaction t) {
    final v = t.vendor?.trim().toLowerCase();
    if (v != null &&
        vendor.isNotEmpty &&
        (v.startsWith(vendor) || vendor.startsWith(v))) {
      return 0;
    }
    return t.amount == bill.balance ? 1 : 2;
  }

  final indexed = [for (var i = 0; i < rows.length; i++) (i, rows[i])];
  indexed.sort((a, b) {
    final r = rank(a.$2).compareTo(rank(b.$2));
    return r != 0 ? r : a.$1.compareTo(b.$1);
  });
  return [for (final (_, t) in indexed) t];
}
