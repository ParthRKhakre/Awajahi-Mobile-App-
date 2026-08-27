import '../../../core/money/money.dart';

/// Phase 5 — Capture. Boards 16 to 19.
///
/// `POST /api/expenses` is validated by a Zod schema, so a body that is nearly
/// right comes back as a 400 rather than being coerced. Everything here exists
/// to satisfy that schema exactly.

/// The four buckets an expense falls into.
///
/// Three of them carry a **contextual rule** the schema enforces with a
/// `.refine`: a trip expense must name a trip, a truck expense a truck, a
/// driver advance a driver. Office is the only one that stands alone.
enum ExpenseCategory {
  trip('trip', 'Trip', 'trip_id'),
  truck('truck', 'Lorry', 'truck_id'),
  driverAdvance('driver_advance', 'Driver', 'driver_id'),
  office('office', 'Office', null);

  const ExpenseCategory(this.wire, this.label, this.linkField);

  final String wire;
  final String label;

  /// The body field that must be filled for this category, or null when the
  /// category needs no linkage.
  final String? linkField;

  bool get needsLink => linkField != null;

  /// What to call the thing being linked, in the words on the chip row.
  String get linkLabel => switch (this) {
        ExpenseCategory.trip => 'trip',
        ExpenseCategory.truck => 'lorry',
        ExpenseCategory.driverAdvance => 'driver',
        ExpenseCategory.office => '',
      };

  /// The server's own vocabulary, verbatim from `EXPENSE_SUB_CATEGORY`.
  /// `sub_category` is a free string on the wire, so these are suggestions
  /// rather than a closed set — but matching them keeps a fleet's reports
  /// consistent with whatever the web app files.
  List<String> get subCategories => switch (this) {
        ExpenseCategory.trip => const [
            'Diesel / Fuel',
            'Toll',
            'Bhatta / Allowance',
            'Loading Charges / Hamali',
            'Unloading Charges / Hamali',
            'Detention Charges',
            'Kanta / Weighbridge',
            'Statutory / Misc.',
            'Repair on Trip',
            'Food / Lodging',
            'Tarpaulin / Rope / Packaging',
            'Green Tax / Border Tax / Entry Tax',
            'Other Trip Expense',
          ],
        ExpenseCategory.truck => const [
            'Maintenance & Repair',
            'Tyres',
            'Servicing',
            'Spares',
            'Insurance Premium',
            'RC / Permit / Fitness / PUC / Tax',
            'EMI / Loan Payment',
            'Truck Loan Interest',
            'Parking / Yard rent',
            'Challan / Fine',
            'Other Truck Expense',
          ],
        ExpenseCategory.office => const [
            'Rent',
            'Salaries',
            'Utilities',
            'Stationery & Printing',
            'Professional Fees',
            'Marketing / Commission',
            'Bank Charges',
            'Software Subscriptions',
            'Travel',
            'Miscellaneous Office',
          ],
        // The server ships no list for driver advances — the category is the
        // whole meaning — so these are ours, and sub_category stays free text.
        ExpenseCategory.driverAdvance => const [
            'Advance',
            'Bhatta / Allowance',
            'Salary',
            'Other Driver Payment',
          ],
      };
}

/// How it was paid. A closed enum on the wire: anything else is a 400.
enum PaymentMode {
  cash('cash', 'Cash'),
  upi('upi', 'UPI'),
  bank('bank', 'Bank'),
  fastag('fastag', 'FASTag'),
  fuelCard('fuel_card', 'Fuel card'),
  credit('credit', 'Credit'),
  cheque('cheque', 'Cheque');

  const PaymentMode(this.wire, this.label);

  final String wire;
  final String label;
}

class ExpenseDraft {
  const ExpenseDraft({
    this.amount = Money.zero,
    this.category = ExpenseCategory.trip,
    this.subCategory,
    this.mode = PaymentMode.cash,
    this.date,
    this.linkId,
    this.linkLabel,
    this.notes = '',
    this.receiptPath,
    this.receiptMime,
    this.inferredTripFromLorry = false,
  });

  final Money amount;
  final ExpenseCategory category;
  final String? subCategory;
  final PaymentMode mode;
  final DateTime? date;

  /// The id of whatever this is attached to — trip, truck or driver. Which
  /// field it lands in is decided by [ExpenseCategory.linkField].
  final String? linkId;

  /// What to show for that link on screen. Never sent.
  final String? linkLabel;

  final String notes;
  final String? receiptPath;
  final String? receiptMime;

  /// True when the trip was worked out from the lorry rather than chosen.
  /// The form says so out loud rather than inferring silently.
  final bool inferredTripFromLorry;

  bool get hasReceipt => receiptPath != null;

  /// Exactly the schema's requirements: a positive amount, a sub-category,
  /// and the linkage its category demands.
  bool get canSubmit =>
      amount.paise > 0 &&
      (subCategory?.trim().isNotEmpty ?? false) &&
      (!category.needsLink || (linkId?.isNotEmpty ?? false));

  /// What is still missing, in the order the form asks for it. Drives the
  /// disabled button's helper line so the user is never guessing.
  String? get blocker {
    if (amount.paise <= 0) return 'Enter an amount';
    if (!(subCategory?.trim().isNotEmpty ?? false)) return 'Choose what it was for';
    if (category.needsLink && !(linkId?.isNotEmpty ?? false)) {
      return 'Choose a ${category.linkLabel}';
    }
    return null;
  }

  ExpenseDraft copyWith({
    Money? amount,
    ExpenseCategory? category,
    String? subCategory,
    bool clearSubCategory = false,
    PaymentMode? mode,
    DateTime? date,
    String? linkId,
    String? linkLabel,
    bool clearLink = false,
    String? notes,
    String? receiptPath,
    String? receiptMime,
    bool clearReceipt = false,
    bool? inferredTripFromLorry,
  }) =>
      ExpenseDraft(
        amount: amount ?? this.amount,
        category: category ?? this.category,
        subCategory: clearSubCategory ? null : (subCategory ?? this.subCategory),
        mode: mode ?? this.mode,
        date: date ?? this.date,
        linkId: clearLink ? null : (linkId ?? this.linkId),
        linkLabel: clearLink ? null : (linkLabel ?? this.linkLabel),
        notes: notes ?? this.notes,
        receiptPath: clearReceipt ? null : (receiptPath ?? this.receiptPath),
        receiptMime: clearReceipt ? null : (receiptMime ?? this.receiptMime),
        inferredTripFromLorry:
            inferredTripFromLorry ?? this.inferredTripFromLorry,
      );

  /// The POST body, minus `attachments` — the outbox merges that in after it
  /// has presigned and uploaded, so the bytes are never encoded into a queued
  /// row and a retry never re-uploads them.
  Map<String, dynamic> toJson() => {
        // Rupees, as a plain decimal string. z.coerce.number() takes it.
        'amount': amount.toJson(),
        'date': (date ?? DateTime.now()).toUtc().toIso8601String(),
        'category': category.wire,
        'sub_category': subCategory!.trim(),
        'payment_mode': mode.wire,
        'transaction_type': 'debit',
        if (category.linkField != null) category.linkField!: linkId,
        if (notes.trim().isNotEmpty) 'notes': notes.trim(),
        'has_bill': hasReceipt,
      };

  /// "Diesel / Fuel ₹14,200" — what the pending-writes list shows while this
  /// is still queued.
  String get outboxLabel =>
      '${subCategory ?? category.label} ${amount.format()}';
}
