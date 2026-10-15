import '../../../core/money/money.dart';

/// The fleet's books beyond day-to-day transactions: customer invoices,
/// vendor bills, per-party statements and the AI filing inbox. All four are
/// read from the web's own endpoints, as the web uses them.

String? _str(Object? v) {
  final s = v?.toString().trim();
  return (s == null || s.isEmpty || s == 'null') ? null : s;
}

DateTime? _date(Object? v) {
  final s = _str(v);
  return s == null ? null : DateTime.tryParse(s);
}

num? _num(Object? v) => v is num ? v : num.tryParse('${v ?? ''}');

// ── customer invoices ────────────────────────────────────────────────────

enum InvoiceStatus {
  proForma('PRO_FORMA', 'Pro forma'),
  due('DUE', 'Due'),
  partlyPaid('PARTIALLY_PAID', 'Part paid'),
  paid('PAID', 'Paid'),
  voided('VOIDED', 'Voided');

  const InvoiceStatus(this.wire, this.label);

  final String wire;
  final String label;

  bool get isOpen => this == due || this == partlyPaid;

  static InvoiceStatus from(Object? raw) {
    for (final s in values) {
      if (s.wire == raw) return s;
    }
    return due;
  }
}

/// `Invoice` — a bill to a customer covering one or more trips.
///
/// `balance` on the document is what was billed less any advance, fixed when
/// the invoice was raised. Money received since arrives as party payments on
/// the invoice's trips, which the list sums as `payments_received`; what is
/// still owed is the one minus the other, and is what the screen leads with.
class Invoice {
  const Invoice({
    required this.id,
    required this.label,
    required this.status,
    required this.total,
    required this.billed,
    required this.received,
    required this.tripIds,
    this.partyName,
    this.partyId,
    this.date,
    this.dueDate,
    this.origin,
    this.destination,
    this.freight = Money.zero,
    this.charges = Money.zero,
    this.advance = Money.zero,
    this.gst = Money.zero,
    this.gstRate = 0,
    this.notes,
  });

  final String id;

  /// "INV 12" once numbered, "Pro forma 4" before; never blank.
  final String label;
  final InvoiceStatus status;
  final Money total;

  /// `balance`: billed less advance, as raised.
  final Money billed;

  /// `payments_received`: everything paid against the invoice's trips.
  final Money received;
  final List<String> tripIds;
  final String? partyName;
  final String? partyId;
  final DateTime? date;
  final DateTime? dueDate;
  final String? origin;
  final String? destination;
  final Money freight;
  final Money charges;
  final Money advance;
  final Money gst;
  final num gstRate;
  final String? notes;

  Money get outstanding {
    final p = billed.paise - received.paise;
    return Money.fromPaise(p < 0 ? 0 : p);
  }

  /// Open, past its due date, with money still owed.
  bool overdue(DateTime now) =>
      status.isOpen &&
      dueDate != null &&
      dueDate!.isBefore(now) &&
      outstanding.paise > 0;

  static Invoice? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = _str(j['invoice_id']);
    if (id == null) return null;
    final status = InvoiceStatus.from(j['status']);
    final no = _num(j['invoice_no']);
    final pf = _num(j['proforma_no']);
    final route = j['route'];
    final r = route is Map ? route : const {};
    final trips = j['trip_ids'];
    return Invoice(
      id: id,
      label: no != null
          ? 'INV ${no.toInt()}'
          : pf != null
          ? 'Pro forma ${pf.toInt()}'
          : 'Invoice',
      status: status,
      total: Money.from(j['total']),
      billed: Money.from(j['balance']),
      received: Money.from(j['payments_received']),
      tripIds: [
        if (trips is List)
          for (final t in trips) ?_str(t),
      ],
      partyName: _str(j['party_name']),
      partyId: _str(j['party_id']),
      date: _date(j['invoice_date']),
      dueDate: _date(j['due_date']),
      origin: _str(r['origin']),
      destination: _str(r['destination']),
      freight: Money.from(j['freight_snapshot']),
      charges: Money.from(j['charges_snapshot']),
      advance: Money.from(j['advance_snapshot']),
      gst: Money.from(j['gst_amount']),
      gstRate: _num(j['gst_rate']) ?? 0,
      notes: _str(j['notes']),
    );
  }

  static List<Invoice> decodeAll(Object? data) => [
    if (data is List)
      for (final r in data) ?Invoice.fromJson(r),
  ];
}

// ── vendor bills ─────────────────────────────────────────────────────────

enum BillCategory {
  truckHire('TRUCK_HIRE', 'Lorry hire'),
  fuel('FUEL', 'Fuel'),
  tyres('TYRE_SPARES', 'Tyres and spares'),
  maintenance('MAINTENANCE', 'Repairs'),
  toll('TOLL', 'Toll'),
  other('OTHER', 'Other');

  const BillCategory(this.wire, this.label);

  final String wire;
  final String label;

  static BillCategory from(Object? raw) {
    for (final c in values) {
      if (c.wire == raw) return c;
    }
    return other;
  }
}

enum BillStatus {
  due('DUE', 'Due'),
  partlyPaid('PARTIALLY_PAID', 'Part paid'),
  paid('PAID', 'Paid'),
  cancelled('CANCELLED', 'Cancelled');

  const BillStatus(this.wire, this.label);

  final String wire;
  final String label;

  static BillStatus from(Object? raw) {
    for (final s in values) {
      if (s.wire == raw) return s;
    }
    return due;
  }
}

/// The payment modes a vendor bill takes, which are not the expense ones.
const billPaymentModes = <(String, String)>[
  ('bank_transfer', 'Bank'),
  ('upi', 'UPI'),
  ('cash', 'Cash'),
  ('cheque', 'Cheque'),
  ('other', 'Other'),
];

/// `PurchaseInvoice` — a bill the fleet owes a vendor: a hired lorry's
/// owner, a pump, a tyre shop. Plain rupee Numbers on the wire.
class VendorBill {
  const VendorBill({
    required this.id,
    required this.number,
    required this.vendor,
    required this.category,
    required this.status,
    required this.total,
    required this.paid,
    required this.balance,
    this.date,
    this.dueDate,
    this.truckNo,
    this.gst = Money.zero,
    this.description,
    this.shopId,
  });

  final String id;
  final String number;
  final String vendor;

  /// The shop khata account this bill is filed under, when it is. Backend
  /// 782e2fa added the field; it also reads a `SHP-` id sent as `supplier_id`
  /// as a shop.
  final String? shopId;
  final BillCategory category;
  final BillStatus status;
  final Money total;
  final Money paid;
  final Money balance;
  final DateTime? date;
  final DateTime? dueDate;
  final String? truckNo;
  final Money gst;
  final String? description;

  bool get canPay =>
      status != BillStatus.paid &&
      status != BillStatus.cancelled &&
      balance.paise > 0;

  static VendorBill? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = _str(j['purchase_invoice_id']);
    if (id == null) return null;
    return VendorBill(
      id: id,
      number: _str(j['invoice_no']) ?? '—',
      vendor: _str(j['vendor_name']) ?? 'Vendor',
      category: BillCategory.from(j['category']),
      status: BillStatus.from(j['status']),
      total: Money.from(j['total_amount']),
      paid: Money.from(j['paid_amount']),
      balance: Money.from(j['balance_amount']),
      date: _date(j['invoice_date']),
      dueDate: _date(j['due_date']),
      truckNo: _str(j['truck_no']),
      gst: Money.from(j['gst_amount']),
      description: _str(j['description']),
      shopId:
          _str(j['shop_id']) ??
          switch (_str(j['supplier_id'])) {
            final s? when s.startsWith('SHP-') => s,
            _ => null,
          },
    );
  }

  /// The list answers either a bare array or `{ invoices: [...] }` depending
  /// on the filters; read whichever came.
  static List<VendorBill> decodeAll(Object? data) {
    final rows = data is Map
        ? (data['invoices'] ?? data['purchase_invoices'] ?? data['data'])
        : data;
    return [
      if (rows is List)
        for (final r in rows) ?VendorBill.fromJson(r),
    ];
  }
}

/// What the AI read off a bill photo: `POST /purchase-invoices/ai-extract`.
/// Every field may be missing; the form shows what came and asks for the rest.
class BillDraft {
  const BillDraft({
    this.vendor,
    this.number,
    this.date,
    this.dueDate,
    this.category = BillCategory.other,
    this.truckNo,
    this.taxable,
    this.gstRate,
    this.total,
    this.gstin,
    this.description,
    this.confidence,
  });

  final String? vendor;
  final String? number;
  final DateTime? date;
  final DateTime? dueDate;
  final BillCategory category;
  final String? truckNo;
  final num? taxable;
  final num? gstRate;
  final num? total;
  final String? gstin;
  final String? description;
  final num? confidence;

  factory BillDraft.fromJson(Object? j) {
    if (j is! Map) return const BillDraft();
    final cgst = _num(j['cgst']) ?? 0;
    final sgst = _num(j['sgst']) ?? 0;
    final igst = _num(j['igst']) ?? 0;
    final taxable = _num(j['taxable_amount']);
    var rate = _num(j['gst_rate']);
    // A bill that shows rupees of GST but no rate: work the rate out, so the
    // total the server recomputes matches the paper.
    if ((rate == null || rate == 0) && taxable != null && taxable > 0) {
      final tax = cgst + sgst + igst;
      if (tax > 0) rate = (tax / taxable * 100).round();
    }
    return BillDraft(
      vendor: _str(j['vendor_name']),
      number: _str(j['invoice_no']),
      date: _date(j['invoice_date']),
      dueDate: _date(j['due_date']),
      category: BillCategory.from(j['category']),
      truckNo: _str(j['truck_no']),
      taxable: taxable,
      gstRate: rate,
      total: _num(j['total_amount']),
      gstin: _str(j['vendor_gstin']),
      description: _str(j['description']),
      confidence: _num(j['confidence']),
    );
  }
}

// ── statements ───────────────────────────────────────────────────────────

/// Which ledger: `Ledger.entity_type`.
enum StatementOf {
  party('party'),
  supplier('supplier'),
  driver('driver'),
  truck('truck');

  const StatementOf(this.wire);
  final String wire;
}

/// One `Ledger` row. Written by expenses, advances, settlements and invoices;
/// a plain trip payment does not post here, so this is the books' view of
/// the party, not a bank statement.
class StatementLine {
  const StatementLine({
    required this.id,
    required this.date,
    required this.amount,
    required this.credit,
    required this.kind,
    this.description,
    this.category,
  });

  final String id;
  final DateTime date;
  final Money amount;
  final bool credit;

  /// `reference_type`: expense, advance, settlement, reversal, invoice…
  final String kind;
  final String? description;
  final String? category;

  String get kindLabel => switch (kind) {
    'expense' => 'Expense',
    'advance' => 'Advance',
    'settlement' => 'Settlement',
    'reversal' => 'Reversal',
    'invoice' => 'Invoice',
    'invoice_void' => 'Invoice voided',
    _ => kind,
  };

  static StatementLine? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = _str(j['ledger_id']);
    final date = _date(j['date']);
    if (id == null || date == null) return null;
    return StatementLine(
      id: id,
      date: date,
      amount: Money.from(j['amount']),
      credit: j['type'] == 'credit',
      kind: _str(j['reference_type']) ?? '',
      description: _str(j['description']),
      category: _str(j['category']),
    );
  }
}

class StatementPage {
  const StatementPage({required this.lines, required this.total});

  final List<StatementLine> lines;
  final int total;

  static StatementPage fromJson(Map<dynamic, dynamic> res) => StatementPage(
    lines: [
      if (res['data'] is List)
        for (final r in res['data'] as List) ?StatementLine.fromJson(r),
    ],
    total: (_num(res['total']) ?? 0).toInt(),
  );
}

// ── AI inbox ─────────────────────────────────────────────────────────────

/// One file the AI has read and is waiting for a person to confirm:
/// `AIQueueItem` in `processing` or `inbox`.
class AiQueueItem {
  const AiQueueItem({
    required this.id,
    required this.fileName,
    required this.processing,
    this.docType,
    this.confidence = 0,
    this.reasoning,
    this.fields = const {},
    this.action,
    this.fileUrl,
    this.mimeType,
    this.at,
  });

  final String id;
  final String fileName;

  /// Still being read; nothing to approve yet.
  final bool processing;
  final String? docType;
  final num confidence;
  final String? reasoning;
  final Map<dynamic, dynamic> fields;

  /// `suggested_action.type`: create_expense, create_document, create_trip.
  final String? action;

  /// A signed link valid for five minutes, for the preview.
  final String? fileUrl;
  final String? mimeType;
  final DateTime? at;

  bool get isImage => mimeType?.startsWith('image/') ?? false;

  /// A trip is created from a prefilled web form, not by approving here.
  bool get needsWeb => action == 'create_trip';

  String get actionLabel => switch (action) {
    'create_expense' => 'Files an expense',
    'create_document' => 'Files a document',
    'create_trip' => 'Starts a trip (on the web)',
    _ => 'Files it',
  };

  /// The three or four fields worth showing on a card, in a fixed order.
  List<(String, String)> get summary {
    String? f(String k) => _str(fields[k]);
    final amount = _num(fields['amount'] ?? fields['total_amount']);
    return [
      if (f('vendor_name') ?? f('party_name') case final who?) ('From', who),
      if (amount != null) ('Amount', Money.from(amount).format()),
      if (f('date') ?? f('invoice_date') case final d?) ('Date', d),
      if (f('truck_no') case final t?) ('Lorry', t),
      if (f('sub_category') ?? f('category') case final c?) ('As', c),
    ];
  }

  static AiQueueItem? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = _str(j['queue_id']);
    if (id == null) return null;
    final action = j['suggested_action'];
    final fields = j['extracted_fields'];
    return AiQueueItem(
      id: id,
      fileName: _str(j['original_name']) ?? 'File',
      processing: j['status'] == 'processing',
      docType: _str(j['doc_type']),
      confidence: _num(j['confidence']) ?? 0,
      reasoning: _str(j['reasoning']),
      fields: fields is Map ? fields : const {},
      action: action is Map ? _str(action['type']) : null,
      fileUrl: _str(j['file_url']),
      mimeType: _str(j['mime_type']),
      at: _date(j['created_at']),
    );
  }

  static List<AiQueueItem> decodeAll(Object? data) => [
    if (data is List)
      for (final r in data) ?AiQueueItem.fromJson(r),
  ];
}
