import '../../../core/money/money.dart';

/// The three ledgers behind a trip's tabs, plus the shared row shape they all
/// render as.
///
/// They come from three different collections with three different money
/// types on the wire: `TripCharge.amount` and `PartyPayment.amount` are plain
/// Numbers, `Expense.amount` is a Decimal128 that serialises to a **String**.
/// [Money.from] is the only thing that knows or cares.

/// What every tab row needs to draw. Keeping one shape means the tab body is
/// written once rather than three times with the same layout bugs.
class LedgerEntry {
  const LedgerEntry({
    required this.id,
    required this.title,
    required this.amount,
    this.txnNo,
    this.date,
    this.note,
    this.tag,
    this.signPositive = false,
    this.hasAttachment = false,
  });

  final String id;

  /// The line's own words — the charge type, the payment method, the expense
  /// sub-category. Never a generic "Entry".
  final String title;

  final Money amount;

  /// `txn-00012` on payments and expenses; charges have no such ref.
  final String? txnNo;

  final DateTime? date;
  final String? note;

  /// A short qualifier shown beside the title: "Not billed", "Cash", "Diesel".
  final String? tag;

  /// Money coming in reads with a leading plus and in the success colour.
  final bool signPositive;

  final bool hasAttachment;
}

/// `GET /trips/:id/charges` — a bare array, newest first.
class TripCharges {
  static List<LedgerEntry> decode(Object? data) {
    if (data is! List) return const [];
    final out = <LedgerEntry>[];
    for (final row in data) {
      if (row is! Map) continue;
      final id = row['charge_id']?.toString() ?? row['_id']?.toString() ?? '';
      if (id.isEmpty) continue;
      final type = row['expense_type']?.toString().trim() ?? '';

      // party_bill decides whether this lands on the customer's bill or comes
      // out of the trip. It is the whole point of the row, so it is on the
      // face of it rather than buried in a detail sheet.
      final billed = row['party_bill'] == true;

      out.add(
        LedgerEntry(
          id: id,
          title: type.isEmpty ? 'Charge' : type,
          amount: Money.from(row['amount']),
          date: _date(row['date']),
          note: _str(row['notes']),
          tag: billed ? 'On the bill' : 'Not billed',
          signPositive: billed,
        ),
      );
    }
    return out;
  }
}

/// `GET /trips/:id/payments` — money received from the customer against this
/// trip. Voided rows are excluded server-side.
class TripPayments {
  static List<LedgerEntry> decode(Object? data) {
    if (data is! List) return const [];
    final out = <LedgerEntry>[];
    for (final row in data) {
      if (row is! Map) continue;
      final id = row['payment_id']?.toString() ?? row['_id']?.toString() ?? '';
      if (id.isEmpty) continue;
      final method = _str(row['payment_type']);
      final ref = _str(row['ref_no']);

      out.add(
        LedgerEntry(
          id: id,
          title: method == null ? 'Payment' : _titleCase(method),
          amount: Money.from(row['amount']),
          txnNo: _str(row['txn_no']),
          date: _date(row['date']),
          note: _str(row['notes']),
          tag: ref == null ? null : 'Ref $ref',
          // Received money always reads as an inflow, whatever the method.
          signPositive: true,
        ),
      );
    }
    return out;
  }
}

/// `GET /trips/:id/expenses` — what the trip cost to run. Only submitted and
/// approved rows come back.
class TripExpenses {
  static List<LedgerEntry> decode(Object? data) {
    if (data is! List) return const [];
    final out = <LedgerEntry>[];
    for (final row in data) {
      if (row is! Map) continue;
      final id = row['expense_id']?.toString() ?? row['_id']?.toString() ?? '';
      if (id.isEmpty) continue;

      // sub_category is the useful one — "diesel", "toll", "bhatta". category
      // is the bucket it rolls up into.
      final sub = _str(row['sub_category']);
      final cat = _str(row['category']);

      out.add(
        LedgerEntry(
          id: id,
          title: _titleCase(sub ?? cat ?? 'Expense'),
          // Decimal128 arrives as a String here and nowhere else on this screen.
          amount: Money.from(row['amount']),
          txnNo: _str(row['txn_no']),
          date: _date(row['date']),
          note: _str(row['notes']),
          tag: (sub != null && cat != null) ? _titleCase(cat) : null,
          hasAttachment: _str(row['receipt_url']) != null,
        ),
      );
    }
    return out;
  }
}

/// A ledger's rows plus the one number the tab header shows.
class Ledger {
  const Ledger({required this.entries, required this.total});

  final List<LedgerEntry> entries;
  final Money total;

  static const empty = Ledger(entries: [], total: Money.zero);

  bool get isEmpty => entries.isEmpty;

  factory Ledger.of(List<LedgerEntry> entries) => Ledger(
    entries: entries,
    total: Money.fromPaise(entries.fold(0, (sum, e) => sum + e.amount.paise)),
  );
}

String? _str(Object? v) {
  final s = v?.toString().trim();
  return (s == null || s.isEmpty) ? null : s;
}

DateTime? _date(Object? v) {
  final s = v?.toString();
  return (s == null || s.isEmpty) ? null : DateTime.tryParse(s);
}

/// "bank_transfer" → "Bank transfer". Wire enums are snake_case and lower;
/// nobody wants to read that on a card.
String _titleCase(String raw) {
  final s = raw.replaceAll('_', ' ').trim();
  if (s.isEmpty) return s;
  return s[0].toUpperCase() + s.substring(1);
}
