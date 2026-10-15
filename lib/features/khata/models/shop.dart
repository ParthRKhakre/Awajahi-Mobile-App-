/// Phase 12 — the running account at the shop.
///
/// A transporter buys on credit all week — diesel at the pump, a tyre at the
/// tyre shop, food at the dhaba — and settles on Saturday. `shop_khatas` holds
/// the shops and `shop_khata_accounts` holds every line of every account.
///
/// ## The direction of the balance
///
/// `recalcShopCachedBalance` computes `balance = total_credit - total_payment`.
/// Credit is what the shop extended to us; payment is what we handed back. So
/// **a positive balance means we owe the shop** — the opposite of
/// `Party.balance`, where positive means the customer owes us, and the same as
/// `Driver.current_balance`.
///
/// Three conventions across four screens is exactly how an owner ends up
/// chasing money they actually owe, so the direction travels with the number
/// here as it does in Contacts, and the figure itself is always shown unsigned.
library;

import '../../../core/money/money.dart';

/// Which way one ledger line runs.
///
/// The server has no such field: it infers the kind from which of `credit` and
/// `payment` is greater than zero, and `ShopKhataAccountSchema.pre('validate')`
/// **throws** unless exactly one of them is. Not a validation error — a raw
/// `Error`, so both-zero and both-set are a server fault rather than a message
/// the form could show. That is why this is an enum here and why the form can
/// only ever produce one of the two.
enum EntryKind {
  /// We took goods and did not pay. Increases what we owe.
  credit('credit', 'Bought on credit', 'Taken'),

  /// We paid the shop. Reduces what we owe.
  payment('payment', 'Paid the shop', 'Paid');

  const EntryKind(this.field, this.label, this.shortLabel);

  /// The body key this kind writes its amount under.
  final String field;
  final String label;
  final String shortLabel;

  EntryKind get opposite =>
      this == EntryKind.credit ? EntryKind.payment : EntryKind.credit;
}

/// How a payment was made.
///
/// **These four strings, exactly.** `ShopKhataAccount.payment_mode` declares
/// `enum: ENUMS.PAYMENT_TYPE`, and there is no `PAYMENT_TYPE` key in
/// `_common.js` — only `PAYMENT_MODE`. Mongoose treats `enum: undefined` as no
/// validator at all, so the field accepts any string it is handed (**BE-20**).
///
/// What does care is `PAYMENT_MODE_MAP` in the controller, which turns the
/// value into an `Expense.payment_mode` when a payment is mirrored as a truck
/// expense. It knows these four and silently falls back to `cash` for
/// everything else, so offering a fifth would quietly mislabel the expense.
enum ShopPaymentMode {
  cash('Cash', 'Cash'),
  upi('UPI', 'UPI'),
  bank('Bank Transfer', 'Bank transfer'),
  cheque('Cheque', 'Cheque');

  const ShopPaymentMode(this.wire, this.label);

  final String wire;
  final String label;

  static ShopPaymentMode parse(Object? raw) {
    final s = raw?.toString();
    for (final m in ShopPaymentMode.values) {
      if (m.wire == s) return m;
    }
    return ShopPaymentMode.cash;
  }
}

/// How much of a credit line has been settled.
enum SettlementStatus {
  unsettled('unsettled', 'Unsettled'),
  partial('partial', 'Part settled'),
  settled('settled', 'Settled');

  const SettlementStatus(this.wire, this.label);

  final String wire;
  final String label;

  static SettlementStatus parse(Object? raw) {
    final s = raw?.toString();
    for (final v in SettlementStatus.values) {
      if (v.wire == s) return v;
    }
    return SettlementStatus.unsettled;
  }
}

String _str(Object? v) => v?.toString() ?? '';

String? _strOrNull(Object? v) {
  final s = v?.toString().trim();
  return (s == null || s.isEmpty) ? null : s;
}

DateTime? _date(Object? v) {
  final s = v?.toString();
  if (s == null || s.isEmpty) return null;
  return DateTime.tryParse(s)?.toUtc();
}

/// One shop we hold an account with.
class Shop {
  const Shop({
    required this.shopId,
    required this.name,
    required this.balance,
    this.contactNumber,
    this.address,
    this.gstNumber,
    this.panNumber,
    this.totalCredit = Money.zero,
    this.totalPayment = Money.zero,
    this.lastRefreshedAt,
  });

  final String shopId;
  final String name;

  /// **Positive means we owe the shop.** Read from `cached.balance`, which the
  /// server recomputes on every posted line.
  final Money balance;

  final String? contactNumber;
  final String? address;
  final String? gstNumber;
  final String? panNumber;

  final Money totalCredit;
  final Money totalPayment;
  final DateTime? lastRefreshedAt;

  bool get isSettled => balance.isZero;

  /// True in the case nobody expects: we have paid the shop more than we took,
  /// so the shop owes us. The arithmetic allows it and an advance produces it.
  bool get shopOwesUs => balance.isNegative;

  /// What the figure means once the direction is taken into account.
  ///
  /// Always paired with [balance] shown unsigned — the label carries the sign,
  /// the same reading Contacts uses, because a minus sign on top of "You owe"
  /// is a double negative nobody parses at a fuel pump.
  String get balanceLabel {
    if (isSettled) return 'Settled';
    return shopOwesUs ? 'Owes you' : 'You owe';
  }

  Money get balanceMagnitude => balance.abs;

  factory Shop.fromJson(Map<dynamic, dynamic> j) {
    final cached = j['cached'] is Map ? j['cached'] as Map : const {};
    return Shop(
      shopId: _str(j['shop_id']),
      name: _str(j['name']),
      balance: Money.from(cached['balance']),
      totalCredit: Money.from(cached['total_credit']),
      totalPayment: Money.from(cached['total_payment']),
      lastRefreshedAt: _date(cached['last_refreshed_at']),
      contactNumber: _strOrNull(j['contact_number']),
      address: _strOrNull(j['address']),
      gstNumber: _strOrNull(j['gst_number']),
      panNumber: _strOrNull(j['pan_number']),
    );
  }

  static List<Shop> decode(Object? data) {
    if (data is! List) return const [];
    return data
        .whereType<Map>()
        .map(Shop.fromJson)
        .where((s) => s.shopId.isNotEmpty)
        .toList();
  }

  /// Most owed first, then settled, then by name. What an owner opens the
  /// screen to find out.
  static int compare(Shop a, Shop b) {
    final c = b.balance.compareTo(a.balance);
    if (c != 0) return c;
    return a.name.toLowerCase().compareTo(b.name.toLowerCase());
  }
}

/// One line of a shop's account.
class ShopEntry {
  const ShopEntry({
    required this.accountId,
    required this.shopId,
    required this.kind,
    required this.amount,
    required this.settlement,
    this.reason,
    this.date,
    this.lorryNumber,
    this.paymentMode,
    this.referenceNo,
    this.settledAmount = Money.zero,
    this.invoiceUrl,
    this.expenseId,
    this.relatedSettlementId,
  });

  final String accountId;
  final String shopId;

  /// Derived, not read: the server stores two columns and no kind.
  final EntryKind kind;

  /// Whichever of `credit` and `payment` is the non-zero one, always positive.
  final Money amount;

  final SettlementStatus settlement;
  final String? reason;
  final DateTime? date;

  /// Set on a payment to book it against a lorry. See the note on
  /// `KhataRepository.postEntry` — this field is what causes a second record
  /// to appear in Expenses.
  final String? lorryNumber;

  final ShopPaymentMode? paymentMode;
  final String? referenceNo;
  final Money settledAmount;
  final String? invoiceUrl;

  /// The `Expense` the server mirrored this payment into, when it recorded
  /// one. Set by `postTransaction` since backend `main` 782e2fa; older rows
  /// never carry it.
  final String? expenseId;

  /// On a payment: the credit line it settled, if it settled one.
  final String? relatedSettlementId;

  bool get isCredit => kind == EntryKind.credit;
  bool get isPayment => kind == EntryKind.payment;

  /// What this line did to the balance: credit adds to what we owe, payment
  /// takes away from it.
  Money get signedAmount => isCredit ? amount : -amount;

  /// The server says it booked this payment in Expenses as well.
  ///
  /// Since 782e2fa `postTransaction` mirrors **every** payment — as a truck
  /// expense when the lorry plate matches the fleet, as an office expense
  /// otherwise — and writes the new `expense_id` back onto the line.
  bool get bookedAsExpense => isPayment && expenseId != null;

  /// Whether this line also produced an expense on the server.
  ///
  /// Definite when [bookedAsExpense]. A payment from before 782e2fa carries no
  /// `expense_id`; those were mirrored only when they named a lorry whose
  /// plate existed, which the app cannot see, so that case stays a "probably".
  bool get mayHaveBookedExpense =>
      bookedAsExpense || (isPayment && (lorryNumber?.isNotEmpty ?? false));

  /// Why the server will refuse to delete this line, or null if it will not.
  ///
  /// `deleteTransaction` refuses a credit line that anything has been paid
  /// against (`CREDIT_HAS_SETTLEMENTS`). `settled_amount` is the half of that
  /// rule visible on the row; a linked payment on a page not yet loaded is the
  /// half that is not, and the server's message covers it.
  String? get deleteBlockedReason {
    if (isCredit && settledAmount.paise > 0) {
      return 'Something has been paid against this credit. Delete those '
          'payments first.';
    }
    return null;
  }

  factory ShopEntry.fromJson(Map<dynamic, dynamic> j) {
    final credit = Money.from(j['credit']);
    final payment = Money.from(j['payment']);
    // Exactly one is non-zero — the schema throws otherwise — but a row that
    // predates that hook, or one written straight into Mongo, must still read
    // as something rather than crashing the list.
    final isCredit = credit > payment;
    return ShopEntry(
      accountId: _str(j['account_id']),
      shopId: _str(j['shop_id']),
      kind: isCredit ? EntryKind.credit : EntryKind.payment,
      amount: isCredit ? credit : payment,
      settlement: SettlementStatus.parse(j['settlement_status']),
      reason: _strOrNull(j['reason']),
      date: _date(j['date']),
      lorryNumber: _strOrNull(j['lorry_number']),
      paymentMode: j['payment_mode'] == null
          ? null
          : ShopPaymentMode.parse(j['payment_mode']),
      referenceNo: _strOrNull(j['reference_no']),
      settledAmount: Money.from(j['settled_amount']),
      invoiceUrl: _strOrNull(j['invoice_url']),
      expenseId: _strOrNull(j['expense_id']),
      relatedSettlementId: _strOrNull(j['related_settlement_id']),
    );
  }

  static List<ShopEntry> decode(Object? data) {
    if (data is! List) return const [];
    return data
        .whereType<Map>()
        .map(ShopEntry.fromJson)
        .where((e) => e.accountId.isNotEmpty)
        .toList();
  }
}

/// One page of a shop's ledger.
///
/// `getShopLedger` pages in Mongo with `page` and `limit`, and answers `count`
/// (this page) alongside `total` (the whole ledger). Both are kept: the
/// difference is what tells the screen whether there is more to load.
class ShopLedgerPage {
  const ShopLedgerPage({
    required this.entries,
    required this.total,
    required this.page,
    required this.limit,
  });

  final List<ShopEntry> entries;
  final int total;
  final int page;
  final int limit;

  bool get hasMore => page * limit < total;

  factory ShopLedgerPage.fromJson(Map<dynamic, dynamic> j) => ShopLedgerPage(
    entries: ShopEntry.decode(j['data']),
    total: (j['total'] as num?)?.toInt() ?? 0,
    page: (j['page'] as num?)?.toInt() ?? 1,
    limit: (j['limit'] as num?)?.toInt() ?? 50,
  );
}

/// What the form gathers before it can post a line.
class ShopEntryDraft {
  const ShopEntryDraft({
    required this.kind,
    required this.amount,
    this.reason,
    this.date,
    this.lorryNumber,
    this.paymentMode,
    this.referenceNo,
  });

  final EntryKind kind;
  final Money amount;
  final String? reason;
  final DateTime? date;
  final String? lorryNumber;
  final ShopPaymentMode? paymentMode;
  final String? referenceNo;

  /// The one rule the server cannot tell the user about, because it throws
  /// rather than answering.
  bool get isPostable => amount.paise > 0;

  /// `₹4,200 · Diesel` — what the outbox row shows while it waits.
  String get outboxLabel {
    final what = reason?.trim();
    final head = '${kind.shortLabel} ${amount.format()}';
    return what == null || what.isEmpty ? head : '$head · $what';
  }
}
