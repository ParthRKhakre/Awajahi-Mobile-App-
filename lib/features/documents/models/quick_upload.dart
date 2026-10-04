import '../../../core/money/money.dart';
import '../../capture/models/expense_draft.dart';
import '../../trips/models/trip.dart';

/// Quick Upload — `POST /quick-upload/analyze` then `/quick-upload/confirm`.
///
/// The server runs each file through an LLM that says what it is. A batch is
/// the client's idea: the routes take one file per request on purpose, so two
/// unrelated papers are never classified or imported together.
///
/// On the phone, only part of what the web does is worth doing:
///
/// * transport papers are filed as documents, optionally against a trip;
/// * a receipt is handed to Add expense, pre-filled. Confirming it through
///   Quick Upload instead would throw the receipt image away, book it as cash
///   and leave it linked to nothing;
/// * a spreadsheet of drivers, lorries or parties is a column-mapping import,
///   which is a desktop job, so it says where to go.

/// What the server decided a file is. `category` on the wire.
enum QuickKind {
  bilty('bilty', 'Bilty / LR'),
  pod('pod', 'POD'),
  ewayBill('eway_bill', 'E-way bill'),
  deliveryChallan('delivery_challan', 'Delivery challan'),
  expense('expense', 'Receipt'),
  driverList('driver_list', 'Driver list'),
  truckList('truck_list', 'Lorry list'),
  customerList('customer_list', 'Customer list'),
  supplierList('supplier_list', 'Supplier list'),
  unknown('unknown', 'Not recognised');

  const QuickKind(this.wire, this.label);

  final String wire;
  final String label;

  /// Filed as a document by `/quick-upload/confirm`.
  bool get isPaper => papers.contains(this);

  bool get isList => switch (this) {
    driverList || truckList || customerList || supplierList => true,
    _ => false,
  };

  /// The four a person can pick by hand when the server guessed wrong or
  /// gave up.
  static const papers = [bilty, pod, ewayBill, deliveryChallan];

  static QuickKind parse(Object? raw) {
    final s = raw?.toString();
    for (final k in values) {
      if (k.wire == s) return k;
    }
    return unknown;
  }
}

/// The `document` block the LLM fills for a transport paper. Every field is
/// optional: it is told to answer null rather than guess.
class QuickPaper {
  const QuickPaper({
    this.reference,
    this.date,
    this.vehicleNo,
    this.from,
    this.to,
    this.consignee,
  });

  /// LR, EWB or challan number, whichever the paper is.
  final String? reference;
  final DateTime? date;
  final String? vehicleNo;
  final String? from;
  final String? to;
  final String? consignee;

  static const empty = QuickPaper();

  factory QuickPaper.fromJson(Object? j) {
    if (j is! Map) return empty;
    return QuickPaper(
      reference: _text(j['reference_number']),
      date: _day(j['date']),
      vehicleNo: _text(j['vehicle_no']),
      from: _text(j['from_location']),
      to: _text(j['to_location']),
      consignee: _text(j['consignee_name']),
    );
  }

  /// "LR 4471 · MH 12 AB 1234 · Nagpur → Raipur", or null if there is
  /// nothing worth a line.
  String? get summary {
    final route = [from, to].whereType<String>().join(' → ');
    final parts = [
      ?reference,
      ?vehicleNo,
      if (route.isNotEmpty) route,
    ];
    return parts.isEmpty ? null : parts.join('  ·  ');
  }
}

/// The `expense` block, for a bill or a UPI screenshot.
class QuickReceipt {
  const QuickReceipt({
    this.amount = Money.zero,
    this.date,
    this.category,
    this.vendor,
    this.description,
    this.invoiceNo,
    this.truckNo,
    this.paymentMode,
  });

  final Money amount;
  final DateTime? date;

  /// The LLM's own short list: Fuel, Toll, Maintenance, Loading/Unloading,
  /// Driver Salary, Other.
  final String? category;
  final String? vendor;
  final String? description;
  final String? invoiceNo;
  final String? truckNo;

  /// Cash, UPI, Bank Transfer, Other.
  final String? paymentMode;

  factory QuickReceipt.fromJson(Object? j) {
    if (j is! Map) return const QuickReceipt();
    // Money.from throws on anything that is not a clean number, and an LLM
    // is told to send a number but can still send "₹1,200". A misread
    // amount becomes an empty field the person fills, never a crash.
    var amount = Money.zero;
    try {
      amount = Money.from(j['amount']);
    } on FormatException {
      // "Rs. 1,200/-": keep digits and dots, then drop the dot "Rs." left at
      // the front, or it would read as ₹0.12.
      final digits = '${j['amount']}'
          .replaceAll(RegExp('[^0-9.]'), '')
          .replaceFirst(RegExp(r'^\.+'), '');
      amount = Money.tryParse(digits) ?? Money.zero;
    }
    return QuickReceipt(
      amount: amount.paise > 0 ? amount : Money.zero,
      date: _day(j['date']),
      category: _text(j['category']),
      vendor: _text(j['vendor_name']),
      description: _text(j['description']),
      invoiceNo: _text(j['invoice_no']),
      truckNo: _text(j['truck_no']),
      paymentMode: _text(j['payment_mode']),
    );
  }

  /// Where the LLM's category lands in the app's own buckets, with the
  /// sub-category the server's `EXPENSE_CATEGORY_MAP` uses for it.
  ///
  /// "Other" and anything unrecognised keep the form's default bucket and
  /// leave the sub-category empty, so the form asks rather than the app
  /// filing a guess.
  (ExpenseCategory, String?) get _bucket => switch (category) {
    'Fuel' => (ExpenseCategory.trip, 'Diesel / Fuel'),
    'Toll' => (ExpenseCategory.trip, 'Toll'),
    'Maintenance' => (ExpenseCategory.truck, 'Maintenance & Repair'),
    'Loading/Unloading' => (ExpenseCategory.trip, 'Loading Charges / Hamali'),
    'Driver Salary' => (ExpenseCategory.driverAdvance, 'Salary'),
    _ => (const ExpenseDraft().category, null),
  };

  PaymentMode? get _mode => switch (paymentMode) {
    'Cash' => PaymentMode.cash,
    'UPI' => PaymentMode.upi,
    'Bank Transfer' => PaymentMode.bank,
    _ => null,
  };

  /// A draft for Add expense, with the file attached as the bill.
  ///
  /// The link (trip, lorry, driver) is never filled: the bill names a plate
  /// at best, and which trip that plate was on is the person's call. The
  /// plate goes into the note so it is in front of them when they choose.
  ExpenseDraft toDraft({
    required String receiptPath,
    required String receiptMime,
    DateTime? now,
  }) {
    final (bucket, sub) = _bucket;
    final today = now ?? DateTime.now();
    // A bill dated in the future is a misread, not a plan.
    final day = (date != null && !date!.isAfter(today)) ? date : null;
    final notes = [
      ?vendor,
      ?description,
      if (invoiceNo != null) 'Bill $invoiceNo',
      if (truckNo != null) 'Lorry $truckNo',
    ].join(' · ');

    return ExpenseDraft(
      amount: amount,
      category: bucket,
      subCategory: sub,
      mode: _mode ?? const ExpenseDraft().mode,
      date: day,
      notes: notes.length > 240 ? notes.substring(0, 240) : notes,
      receiptPath: receiptPath,
      receiptMime: receiptMime,
    );
  }
}

/// One `/quick-upload/analyze` answer.
class QuickAnalysis {
  const QuickAnalysis({
    required this.kind,
    required this.confidence,
    this.reasoning,
    this.paper = QuickPaper.empty,
    this.receipt = const QuickReceipt(),
    this.rows = 0,
  });

  /// Already `unknown` below the server's 0.6 confidence cut.
  final QuickKind kind;
  final double confidence;

  /// One sentence on why. Shown for an unrecognised file, where it is the
  /// only explanation there is (a scanned PDF with no text layer, say).
  final String? reasoning;
  final QuickPaper paper;
  final QuickReceipt receipt;

  /// Rows found, for a list.
  final int rows;

  factory QuickAnalysis.fromJson(Object? j) {
    if (j is! Map) {
      return const QuickAnalysis(kind: QuickKind.unknown, confidence: 0);
    }
    final kind = QuickKind.parse(j['category']);
    final conf = j['confidence'];
    final total = j['totalRows'];
    return QuickAnalysis(
      kind: kind,
      confidence: conf is num ? conf.toDouble() : 0,
      reasoning: _text(j['reasoning']),
      paper: kind.isPaper ? QuickPaper.fromJson(j['data']) : QuickPaper.empty,
      receipt: kind == QuickKind.expense
          ? QuickReceipt.fromJson(j['data'])
          : const QuickReceipt(),
      rows: total is num ? total.toInt() : 0,
    );
  }
}

/// The trip a paper most likely belongs to, or null.
///
/// Only a single, unambiguous match counts. Filing a POD against the wrong
/// trip is worse than filing it against none, so two candidates means no
/// suggestion at all:
///
/// 1. the paper's number equals a trip's LR or FM number;
/// 2. otherwise its vehicle matches exactly one *active* trip's lorry. A lorry
///    has one active trip at a time (the server's own index), so a plate is
///    a strong signal there and a weak one across finished trips.
Trip? suggestTrip(QuickPaper paper, Iterable<Trip> trips) {
  final ref = _key(paper.reference);
  if (ref != null) {
    final byRef = [
      for (final t in trips)
        if (_key(t.lr) == ref || _key(t.fmNo) == ref) t,
    ];
    if (byRef.length == 1) return byRef.single;
    if (byRef.length > 1) return null;
  }

  final plate = _key(paper.vehicleNo);
  if (plate == null) return null;
  final byPlate = [
    for (final t in trips)
      if (t.isActive && _key(t.truckNo) == plate) t,
  ];
  return byPlate.length == 1 ? byPlate.single : null;
}

/// "MH 12-AB 1234" and "mh12ab1234" are the same plate; "LR/4471" and
/// "lr 4471" the same receipt.
String? _key(String? s) {
  final k = s?.toUpperCase().replaceAll(RegExp('[^A-Z0-9]'), '');
  return (k == null || k.isEmpty) ? null : k;
}

String? _text(Object? v) {
  final s = v?.toString().trim();
  return (s == null || s.isEmpty || s == 'null') ? null : s;
}

/// "YYYY-MM-DD" as a local calendar day. Parsed by hand rather than with
/// DateTime.tryParse, which would also take "2026-02-31" and roll it on into
/// March.
DateTime? _day(Object? v) {
  final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(v?.toString() ?? '');
  if (m == null) return null;
  final y = int.parse(m[1]!);
  final mo = int.parse(m[2]!);
  final d = int.parse(m[3]!);
  if (mo < 1 || mo > 12 || d < 1 || d > 31) return null;
  return DateTime(y, mo, d);
}
