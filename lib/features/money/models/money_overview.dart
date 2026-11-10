import '../../../core/money/money.dart';
import '../../../core/time/ist.dart';

/// Phase 6 — Money & Reports. Boards 14 and 15.

/// The period chips. Ranges are computed in IST, because a fleet's "this
/// month" ends at midnight in India, not at UTC midnight.
enum MoneyPeriod {
  thisMonth('This month'),
  lastMonth('Last month'),
  last30('Last 30 days'),
  thisYear('This year');

  const MoneyPeriod(this.label);

  final String label;

  /// Inclusive from/to as `YYYY-MM-DD`, which is what the endpoint's
  /// `start_date` / `end_date` take.
  ({String from, String to}) range({DateTime? now}) {
    final today = istStartOfDay(now ?? DateTime.now().toUtc());
    switch (this) {
      case MoneyPeriod.thisMonth:
        final first = DateTime.utc(today.year, today.month, 1);
        return (from: apiDate(first), to: apiDate(today));
      case MoneyPeriod.lastMonth:
        final first = DateTime.utc(today.year, today.month - 1, 1);
        final last = DateTime.utc(
          today.year,
          today.month,
          1,
        ).subtract(const Duration(days: 1));
        return (from: apiDate(first), to: apiDate(last));
      case MoneyPeriod.last30:
        return (
          from: apiDate(today.subtract(const Duration(days: 29))),
          to: apiDate(today),
        );
      case MoneyPeriod.thisYear:
        return (
          from: apiDate(DateTime.utc(today.year, 1, 1)),
          to: apiDate(today),
        );
    }
  }
}

/// One slice of the spend donut.
class SpendSlice {
  const SpendSlice({
    required this.key,
    required this.label,
    required this.amount,
  });

  final String key;
  final String label;
  final Money amount;

  /// The four buckets the server breaks spend into, in a fixed order so the
  /// donut does not reshuffle between refreshes. "Other" is always last.
  static const _labels = {
    'truck': 'Lorry',
    'trip': 'Trip',
    'driver_advance': 'Driver',
    'office': 'Office',
  };

  static List<SpendSlice> decode(Object? raw) {
    if (raw is! Map) return const [];
    final out = <SpendSlice>[];
    for (final entry in _labels.entries) {
      final amount = Money.from(raw[entry.key]);
      if (amount.paise > 0) {
        out.add(SpendSlice(key: entry.key, label: entry.value, amount: amount));
      }
    }
    // Anything the server starts breaking out that this build has not seen
    // folds into one slice rather than disappearing from a total.
    var other = 0;
    raw.forEach((k, v) {
      if (!_labels.containsKey(k.toString())) other += Money.from(v).paise;
    });
    if (other > 0) {
      out.add(
        SpendSlice(
          key: 'other',
          label: 'Other',
          amount: Money.fromPaise(other),
        ),
      );
    }
    return out;
  }
}

/// `GET /api/money-overview`.
class MoneyOverview {
  const MoneyOverview({
    required this.moneyIn,
    required this.moneyOut,
    required this.slices,
    required this.exact,
  });

  final Money moneyIn;
  final Money moneyOut;
  final List<SpendSlice> slices;

  /// True when the server returned `cash_in` — the figure that counts a
  /// settled trip's freight once rather than twice.
  ///
  /// Board 14 carried an "indicative" caveat under Net because the only
  /// figure available double-counted. The backend now breaks out the honest
  /// one, so the caveat is shown only against a server that predates it.
  final bool exact;

  Money get net => Money.fromPaise(moneyIn.paise - moneyOut.paise);

  Money get totalSpend =>
      Money.fromPaise(slices.fold(0, (a, s) => a + s.amount.paise));

  bool get isEmpty => moneyIn.paise == 0 && moneyOut.paise == 0;

  static const zero = MoneyOverview(
    moneyIn: Money.zero,
    moneyOut: Money.zero,
    slices: [],
    exact: true,
  );

  factory MoneyOverview.fromJson(Object? data) {
    if (data is! Map) return zero;
    final cash = data['cash_in'];
    return MoneyOverview(
      moneyIn: Money.from(cash ?? data['money_in']),
      moneyOut: Money.from(data['money_out']),
      slices: SpendSlice.decode(data['breakdown_by_category']),
      exact: cash != null,
    );
  }
}

/// Which side of the ledger the transactions list is showing.
enum TxDirection {
  out('debit', 'Out'),
  inward('credit', 'In');

  const TxDirection(this.wire, this.label);

  final String wire;
  final String label;
}

/// The bank account a transaction moved through, as `GET /api/expenses`
/// attaches it. The server already masks the account number and withholds the
/// whole thing from roles that may not see bank details, so null means "cash,
/// not linked, or not yours to see" — the row reads the same in all three.
class BankAccountSummary {
  const BankAccountSummary({
    required this.id,
    this.bankName,
    this.holderName,
    this.accountNumberMasked,
    this.ifsc,
    this.active = true,
    this.isDefault = false,
  });

  final String id;
  final String? bankName;
  final String? holderName;

  /// `••••••••1234` — the raw number never reaches the app.
  final String? accountNumberMasked;
  final String? ifsc;
  final bool active;

  /// The company's default account (`is_default`), only known when read from
  /// `GET /bank-accounts`. A form preselects it.
  final bool isDefault;

  /// What fits on a row: "HDFC ••1234". The full run of dots says nothing the
  /// last four don't, so it is shortened to two.
  String get label {
    final masked = accountNumberMasked;
    final digits = masked?.replaceAll('•', '') ?? '';
    final tail = digits.isEmpty ? null : '••$digits';
    return [
      bankName ?? (tail == null ? 'Bank account' : 'A/c'),
      if (tail != null) tail,
    ].join(' ');
  }

  /// From a full BankAccount document — what `GET /bank-accounts` sends.
  /// The number is masked here, on arrival, the same way the server masks it
  /// on a transaction: anything four digits or shorter is masked whole, since
  /// shown in full it IS the number.
  static BankAccountSummary? fromAccount(Object? j) {
    if (j is! Map) return null;
    final id = Transaction._str(j['bank_account_id']);
    if (id == null) return null;
    final raw = Transaction._str(j['account_number']);
    return BankAccountSummary(
      id: id,
      bankName: Transaction._str(j['bank_name']),
      holderName: Transaction._str(j['account_holder_name']),
      accountNumberMasked: raw == null ? null : maskAccountNumber(raw),
      ifsc: Transaction._str(j['ifsc_code']),
      active: j['is_active'] != false,
      isDefault: j['is_default'] == true,
    );
  }

  static String maskAccountNumber(String raw) => raw.length <= 4
      ? '•' * raw.length
      : '${'•' * (raw.length - 4)}${raw.substring(raw.length - 4)}';

  static BankAccountSummary? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = Transaction._str(j['bank_account_id']);
    if (id == null) return null;
    return BankAccountSummary(
      id: id,
      bankName: Transaction._str(j['bank_name']),
      holderName: Transaction._str(j['account_holder_name']),
      accountNumberMasked: Transaction._str(j['account_number_masked']),
      ifsc: Transaction._str(j['ifsc_code']),
      active: j['is_active'] != false,
    );
  }
}

/// What a row of `GET /api/expenses` actually is. The In list merges two
/// collections, and each kind is removed through a different endpoint.
enum TxKind {
  /// An Expense document, debit or credit.
  expense,

  /// One line of a split payment. Lines are not removable alone — the server
  /// deletes the whole group, and the confirm has to say so.
  splitLine,

  /// A PartyPayment folded into the In list. `expense_id` carries the
  /// `PAY-…` id here, so `DELETE /expenses/:id` would 404 on it.
  payment,
}

/// The kinds of linked group a row can belong to, each worded for a person.
enum SplitGroup {
  split(
    'One line of a split payment',
    'Delete the whole split?',
    'This line is part of a split payment. Every line in the split',
    'Delete whole split',
  ),
  transfer(
    'One side of a transfer between your accounts',
    'Delete the transfer?',
    'This is one side of a transfer between your accounts. Both the money '
        'out and the money in',
    'Delete transfer',
  ),
  partyToDriver(
    'Customer paid the driver directly',
    'Delete both entries?',
    'The customer paid the driver directly, which was booked as income and '
        'a driver advance. Both',
    'Delete both entries',
  );

  const SplitGroup(
    this.describe,
    this.confirmTitle,
    this.confirmLead,
    this.button,
  );

  final String describe;
  final String confirmTitle;

  /// Completed by "will be deleted together, and balances recalculated."
  final String confirmLead;
  final String button;
}

/// One row of `GET /api/expenses`.
class Transaction {
  const Transaction({
    required this.id,
    required this.title,
    required this.amount,
    required this.incoming,
    this.txnNo,
    this.date,
    this.attachedTo,
    this.mode,
    this.bankAccount,
    this.onAccount = false,
    this.kind = TxKind.expense,
    this.splitGroupId,
    this.refNo,
    this.notes,
    this.hasReceipt = false,
    this.voided = false,
    this.draft = false,
    this.fromStatement = false,
    this.purchaseInvoiceId,
    this.vendor,
    this.attachments = const [],
  });

  final String id;
  final String title;
  final Money amount;

  /// Drives the sign, the arrow direction and the colour. Money out is never
  /// red — spending diesel is not an error.
  final bool incoming;

  /// The short ref the web app shows — `txn-00012`. Expenses and payments
  /// share one sequence, so it is what people quote to each other. Null on
  /// rows that predate it until the backfill migration has run.
  final String? txnNo;

  final DateTime? date;

  /// What the money is attached to — lorry, trip, customer, driver. Without
  /// it, "₹14,200 diesel" three weeks later is useless.
  final String? attachedTo;

  final String? mode;
  final BankAccountSummary? bankAccount;

  /// Money received from a customer against no trip, waiting to be applied.
  final bool onAccount;

  final TxKind kind;
  final String? splitGroupId;
  final String? refNo;
  final String? notes;

  /// What the group a [TxKind.splitLine] belongs to actually is. The server
  /// links three different things through split_group_id and tells them
  /// apart only by the id's prefix.
  SplitGroup? get splitGroup {
    final g = splitGroupId;
    if (g == null) return null;
    if (g.startsWith('CONTRA-')) return SplitGroup.transfer;
    if (g.startsWith('PTD-')) return SplitGroup.partyToDriver;
    return SplitGroup.split;
  }

  /// The one request that removes this row — and for a split line, every
  /// other line in its group with it.
  String get deletePath => switch (kind) {
    // A line of a payment split across trips is a PartyPayment carrying a
    // `SPLIT-PAY-` group. The sheet already promises the whole split goes,
    // and without the flag DELETE /payments/:id removes this one line and
    // leaves the rest claiming a total that no longer adds up.
    TxKind.payment when splitGroupId != null =>
      '/payments/${Uri.encodeComponent(id)}?deleteAllSplits=true',
    TxKind.payment => '/payments/${Uri.encodeComponent(id)}',
    TxKind.splitLine => '/expenses/split/${Uri.encodeComponent(splitGroupId!)}',
    TxKind.expense => '/expenses/${Uri.encodeComponent(id)}',
  };
  final bool hasReceipt;
  final bool voided;

  /// Waiting for someone to approve it — a bank-statement line, mostly. A
  /// draft is on no ledger yet: approving posts it, rejecting deletes it.
  final bool draft;

  /// Read in from an imported bank statement rather than typed.
  final bool fromStatement;

  /// The vendor bill this expense paid, when it is linked to one.
  final String? purchaseInvoiceId;

  /// Who was paid, when the expense names a vendor.
  final String? vendor;

  /// The `attachments` array exactly as the server sent it.
  ///
  /// Kept whole, not decoded, because adding a bill means sending the array
  /// back with one more item — `PATCH /expenses/:id` replaces it outright, so
  /// anything dropped here would be deleted there.
  final List<Map<String, dynamic>> attachments;

  /// Whether a bill can be added to this row from the phone.
  ///
  /// Plain expenses only. A payment is a PartyPayment with no attachments
  /// field to patch, and a split line shares its bills with its group through
  /// a different route.
  bool get canAttachBill => kind == TxKind.expense && !voided && id.isNotEmpty;

  static String? _str(Object? v) {
    final s = v?.toString().trim();
    return (s == null || s.isEmpty) ? null : s;
  }

  static String _title(String raw) {
    final s = raw.replaceAll('_', ' ').trim();
    return s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
  }

  factory Transaction.fromJson(Map<dynamic, dynamic> j) {
    final sub = _str(j['sub_category']);
    final cat = _str(j['category']);
    final status = _str(j['status'])?.toLowerCase();

    // populateExpenses attaches these labels; which one is present depends on
    // what the expense was linked to.
    final attached =
        _str(j['truck_no']) ??
        _str(j['trip_route']) ??
        _str(j['route']) ??
        _str(j['party_name']) ??
        _str(j['driver_name']);

    final paymentId = _str(j['payment_id']);
    final splitGroupId = _str(j['split_group_id']);

    return Transaction(
      // payment_id first: enrichPayments copies it into expense_id, but a
      // payment row is a payment and is addressed by it.
      id: paymentId ?? _str(j['expense_id']) ?? _str(j['_id']) ?? '',
      kind: paymentId != null
          ? TxKind.payment
          : splitGroupId != null
          ? TxKind.splitLine
          : TxKind.expense,
      splitGroupId: splitGroupId,
      refNo: _str(j['ref_no']) ?? _str(j['transaction_ref']),
      notes: _str(j['notes']),
      title: _title(sub ?? cat ?? 'Transaction'),
      amount: Money.from(j['amount']),
      incoming: _str(j['transaction_type'])?.toLowerCase() == 'credit',
      txnNo: _str(j['txn_no']),
      date: DateTime.tryParse(j['date']?.toString() ?? ''),
      attachedTo: attached,
      mode: _str(j['payment_mode']) == null
          ? null
          : _title(_str(j['payment_mode'])!),
      bankAccount: BankAccountSummary.fromJson(j['bank_account']),
      onAccount: j['is_on_account'] == true,
      hasReceipt:
          _str(j['receipt_url']) != null ||
          (j['attachments'] is List && (j['attachments'] as List).isNotEmpty),
      voided: status == 'voided' || status == 'void',
      draft: status == 'draft',
      fromStatement: j['imported_from_statement'] == true,
      purchaseInvoiceId: _str(j['purchase_invoice_id']),
      vendor: _str(j['vendor_name']),
      attachments: [
        if (j['attachments'] case final List list)
          for (final a in list)
            if (a is Map) a.map((k, v) => MapEntry(k.toString(), v)),
      ],
    );
  }
}

/// One page of the transactions list.
class TransactionPage {
  const TransactionPage({
    required this.rows,
    required this.total,
    required this.page,
  });

  final List<Transaction> rows;
  final int total;
  final int page;

  static const empty = TransactionPage(rows: [], total: 0, page: 1);

  bool hasMoreAfter(int seen) => seen < total && rows.isNotEmpty;

  factory TransactionPage.fromJson(Map<dynamic, dynamic> res) {
    final raw = res['data'];
    return TransactionPage(
      rows: [
        if (raw is List)
          for (final r in raw)
            if (r is Map) Transaction.fromJson(r),
      ].where((t) => t.id.isNotEmpty).toList(),
      total: (res['total'] as num?)?.toInt() ?? 0,
      page: (res['page'] as num?)?.toInt() ?? 1,
    );
  }
}
