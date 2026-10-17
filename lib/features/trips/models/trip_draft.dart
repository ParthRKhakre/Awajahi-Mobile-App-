import '../../../core/money/money.dart';

/// F4-08, 09, 10 — creating a trip in three steps rather than the web's six.
///
/// The server's own rules for a non-draft trip, from `_validateCreate`:
/// party, start date, FM number and a lorry are all required, and a hired
/// lorry additionally needs a supplier and a hire cost above zero. Everything
/// here exists to satisfy exactly that list and nothing more.

/// One option in a picker. Trucks and drivers carry a `busy` flag from
/// `GET /trips/availability`, which is interval-based: busy means already on
/// an active trip that overlaps the date being booked.
class PickOption {
  const PickOption({
    required this.id,
    required this.label,
    this.sublabel,
    this.busy = false,
    this.linkedId,
  });

  final String id;
  final String label;
  final String? sublabel;

  /// For a lorry, the driver usually on it — `Truck.current_driver_id`. The
  /// availability endpoint has always sent this; nothing read it until the
  /// create form started offering the driver as soon as the lorry is chosen.
  final String? linkedId;

  /// Shown, never hidden. A lorry that is out today may still be the one the
  /// owner means to book, and the server allows it.
  final bool busy;

  static List<PickOption> parties(Object? data) =>
      _decode(data, idKeys: const ['party_id'], nameKeys: const ['name']);

  static List<PickOption> suppliers(Object? data) =>
      _decode(data, idKeys: const ['supplier_id'], nameKeys: const ['name']);

  static List<PickOption> trucks(Object? data) => _decode(
    data,
    // A truck is addressed by its plate on a trip, not by truck_id.
    idKeys: const ['truck_no'],
    nameKeys: const ['truck_no'],
    subKeys: const ['truck_type', 'ownership'],
    linkKeys: const ['current_driver_id'],
  );

  static List<PickOption> drivers(Object? data) => _decode(
    data,
    idKeys: const ['driver_id'],
    nameKeys: const ['name'],
    subKeys: const ['contact_number'],
  );

  static List<PickOption> _decode(
    Object? data, {
    required List<String> idKeys,
    required List<String> nameKeys,
    List<String> subKeys = const [],
    List<String> linkKeys = const [],
  }) {
    if (data is! List) return const [];
    final out = <PickOption>[];
    for (final row in data) {
      if (row is! Map) continue;
      final id = _first(row, idKeys);
      final name = _first(row, nameKeys);
      if (id == null || name == null) continue;
      out.add(
        PickOption(
          id: id,
          label: name,
          sublabel: _first(row, subKeys),
          busy: row['busy'] == true,
          linkedId: _first(row, linkKeys),
        ),
      );
    }
    return out;
  }

  static String? _first(Map row, List<String> keys) {
    for (final k in keys) {
      final v = row[k]?.toString().trim();
      if (v != null && v.isNotEmpty) return v;
    }
    return null;
  }
}

/// How the freight is priced. `ENUMS.BILLING_TYPE` verbatim — the model
/// validates against this list, so a value not on it is a 400.
///
/// Everything except [fixed] is a rate against a quantity, and the freight is
/// then units × rate rather than a number somebody worked out in their head.
enum BillingType {
  fixed('Fixed', 'Fixed', null),
  perTonne('PerTonne', 'Per tonne', 'tonnes'),
  perKg('PerKg', 'Per kg', 'kg'),
  perTrip('PerTrip', 'Per trip', 'trips'),
  perDay('PerDay', 'Per day', 'days'),
  perHour('PerHour', 'Per hour', 'hours'),
  perLitre('PerLitre', 'Per litre', 'litres'),
  perBag('PerBag', 'Per bag', 'bags');

  const BillingType(this.wire, this.label, this.unitLabel);

  final String wire;
  final String label;

  /// What the quantity is called on this rate. Null for [fixed], which has
  /// no quantity — the amount is simply the amount.
  final String? unitLabel;

  /// "Rate per tonne", not "rate per tonnes". Spelled out rather than
  /// stripped with a regex, because "kg" has no plural to strip.
  String? get unitSingular => switch (this) {
    BillingType.fixed => null,
    BillingType.perTonne => 'tonne',
    BillingType.perKg => 'kg',
    BillingType.perTrip => 'trip',
    BillingType.perDay => 'day',
    BillingType.perHour => 'hour',
    BillingType.perLitre => 'litre',
    BillingType.perBag => 'bag',
  };

  bool get isFixed => this == BillingType.fixed;

  static BillingType from(Object? raw) {
    for (final b in BillingType.values) {
      if (b.wire == raw?.toString()) return b;
    }
    // The server defaults a missing billing_type to Fixed, so this agrees
    // with it rather than inventing a different fallback.
    return BillingType.fixed;
  }
}

/// A quantity, held as integer thousandths.
///
/// Same discipline as [Money], and for the same reason: the freight is
/// units × rate, so a binary float on either side puts a rounding error
/// straight into a rupee figure. 12.5 tonnes is 12500.
extension type const Units(int milli) {
  static const zero = Units(0);

  bool get isZero => milli == 0;

  /// Lenient parse of what a person typed. Null rather than throwing.
  static Units? tryParse(String input) {
    final s = input.trim().replaceAll(',', '');
    if (s.isEmpty) return null;
    final dot = s.indexOf('.');
    final whole = dot < 0 ? s : s.substring(0, dot);
    final frac = dot < 0 ? '' : s.substring(dot + 1);
    final digits = RegExp(r'^\d*$');
    if (!digits.hasMatch(whole) || !digits.hasMatch(frac)) return null;
    if (whole.isEmpty && frac.isEmpty) return null;
    final f = frac.padRight(3, '0').substring(0, 3);
    return Units(int.parse(whole.isEmpty ? '0' : whole) * 1000 + int.parse(f));
  }

  /// `12.5`, `3` — trailing zeros trimmed, because "3.000 trips" reads wrong.
  String get label {
    final whole = milli ~/ 1000;
    var frac = (milli % 1000).toString().padLeft(3, '0');
    while (frac.endsWith('0')) {
      frac = frac.substring(0, frac.length - 1);
    }
    return frac.isEmpty ? '$whole' : '$whole.$frac';
  }

  /// The wire value. A plain decimal, which `Number()` takes server-side.
  String toJson() => label;
}

/// What the three steps collect, and what it takes to submit.
class TripDraft {
  const TripDraft({
    this.origin = '',
    this.destination = '',
    this.partyId,
    this.partyName,
    this.startDate,
    this.hired = false,
    this.truckNo,
    this.driverId,
    this.driverName,
    this.supplierId,
    this.supplierName,
    this.hireCost = Money.zero,
    this.driverFromLorry = false,
    this.billing = BillingType.fixed,
    this.units = Units.zero,
    this.rate = Money.zero,
    this.freight = Money.zero,
    this.lr = '',
    this.fmNo = '',
    this.ewayBillNumber = '',
    this.ewbValidityDate,
    this.guaranteedWeight = '',
    this.notes = '',
    this.ewbFilePath,
    this.ewbFileMime,
  });

  final String origin;
  final String destination;
  final String? partyId;
  final String? partyName;
  final DateTime? startDate;

  final bool hired;
  final String? truckNo;
  final String? driverId;
  final String? driverName;
  final String? supplierId;
  final String? supplierName;
  final Money hireCost;

  /// True when the driver was filled in from the lorry rather than chosen.
  /// The form says so out loud — the usual driver is a good guess and a bad
  /// assumption, and someone else being behind the wheel is exactly the case
  /// nobody would think to check.
  final bool driverFromLorry;

  final BillingType billing;

  /// Only meaningful when [billing] is not Fixed.
  final Units units;
  final Money rate;

  /// What the customer is billed. Typed directly on a Fixed trip; derived
  /// from units × rate on every other kind, so the figure and its basis can
  /// never disagree.
  final Money freight;

  final String lr;
  final String fmNo;

  // ── Optional. None of these gate a booking. ───────────────────────────

  /// Twelve digits. The server stores a trimmed String and validates
  /// nothing, so the length rule is the app's — and it is the web's too,
  /// which trims input to twelve digits as it is typed.
  final String ewayBillNumber;

  final DateTime? ewbValidityDate;

  /// Free text on the model, not a number: a fleet writes "25 MT" as readily
  /// as "25", and rejecting the first would be the app inventing a rule the
  /// server does not have.
  final String guaranteedWeight;

  /// Capped at 2000 by the model.
  final String notes;

  /// F-142. The e-way bill paper picked on the form, filed on the trip with
  /// `POST /trips/:id/ewb` once the trip exists, as the web does. Never part
  /// of the create body.
  final String? ewbFilePath;
  final String? ewbFileMime;

  static const notesLimit = 2000;
  static const ewbDigits = 12;

  /// True when the number is either absent or the full twelve digits.
  /// A half-typed one is not worth sending.
  bool get ewbLooksValid =>
      ewayBillNumber.isEmpty || ewayBillNumber.length == ewbDigits;

  /// units × rate, in integer arithmetic throughout.
  ///
  /// `unitsMilli × paise` is thousandths of a paisa; the `+ 500` rounds to
  /// the nearest whole one rather than truncating, which over a long invoice
  /// is the difference between agreeing with the customer and not.
  Money get computedFreight =>
      Money.fromPaise((units.milli * rate.paise + 500) ~/ 1000);

  /// The figure that will actually be sent.
  Money get billedAmount => billing.isFixed ? freight : computedFreight;

  /// `^[A-Z0-9\-\/]{3,30}$` — the server's rule, checked here so a typo is
  /// caught on the step that owns it rather than as a 400 after submit.
  static final _lrPattern = RegExp(r'^[A-Z0-9\-/]{3,30}$');

  static bool lrLooksValid(String raw) {
    final s = raw.trim().toUpperCase();
    return s.isEmpty || _lrPattern.hasMatch(s);
  }

  bool get step1Done =>
      origin.trim().isNotEmpty &&
      destination.trim().isNotEmpty &&
      partyId != null &&
      startDate != null;

  bool get step2Done =>
      truckNo != null && (!hired || (supplierId != null && hireCost.paise > 0));

  bool get step3Done =>
      billedAmount.paise > 0 &&
      fmNo.trim().isNotEmpty &&
      lrLooksValid(lr) &&
      ewbLooksValid;

  /// What is still missing on the money step, in the order the form asks for
  /// it — so a disabled button is never a guessing game.
  String? get step3Blocker {
    if (billing.isFixed) {
      if (freight.paise <= 0) return 'Enter the freight amount';
    } else {
      if (units.isZero) return 'Enter how many ${billing.unitLabel}';
      if (rate.paise <= 0) return 'Enter the rate';
    }
    if (fmNo.trim().isEmpty) return 'Enter the FM number';
    if (!lrLooksValid(lr)) return 'Check the LR number';
    if (!ewbLooksValid) return 'An E-Way Bill number is 12 digits';
    return null;
  }

  bool get canSubmit => step1Done && step2Done && step3Done;

  TripDraft copyWith({
    String? origin,
    String? destination,
    String? partyId,
    String? partyName,
    DateTime? startDate,
    bool? hired,
    String? truckNo,
    bool clearTruck = false,
    String? driverId,
    String? driverName,
    bool clearDriver = false,
    String? supplierId,
    String? supplierName,
    bool clearSupplier = false,
    Money? hireCost,
    bool? driverFromLorry,
    BillingType? billing,
    Units? units,
    Money? rate,
    Money? freight,
    String? lr,
    String? fmNo,
    String? ewayBillNumber,
    DateTime? ewbValidityDate,
    bool clearEwbDate = false,
    String? guaranteedWeight,
    String? notes,
    String? ewbFilePath,
    String? ewbFileMime,
    bool clearEwbFile = false,
  }) => TripDraft(
    origin: origin ?? this.origin,
    destination: destination ?? this.destination,
    partyId: partyId ?? this.partyId,
    partyName: partyName ?? this.partyName,
    startDate: startDate ?? this.startDate,
    hired: hired ?? this.hired,
    truckNo: clearTruck ? null : (truckNo ?? this.truckNo),
    driverId: clearDriver ? null : (driverId ?? this.driverId),
    driverName: clearDriver ? null : (driverName ?? this.driverName),
    supplierId: clearSupplier ? null : (supplierId ?? this.supplierId),
    supplierName: clearSupplier ? null : (supplierName ?? this.supplierName),
    hireCost: hireCost ?? this.hireCost,
    // A cleared driver cannot still be "from the lorry".
    driverFromLorry: clearDriver
        ? false
        : (driverFromLorry ?? this.driverFromLorry),
    billing: billing ?? this.billing,
    units: units ?? this.units,
    rate: rate ?? this.rate,
    freight: freight ?? this.freight,
    lr: lr ?? this.lr,
    fmNo: fmNo ?? this.fmNo,
    ewayBillNumber: ewayBillNumber ?? this.ewayBillNumber,
    ewbValidityDate: clearEwbDate
        ? null
        : (ewbValidityDate ?? this.ewbValidityDate),
    guaranteedWeight: guaranteedWeight ?? this.guaranteedWeight,
    notes: notes ?? this.notes,
    ewbFilePath: clearEwbFile ? null : (ewbFilePath ?? this.ewbFilePath),
    ewbFileMime: clearEwbFile ? null : (ewbFileMime ?? this.ewbFileMime),
  );

  /// The POST body. Money goes over as a plain decimal string in **rupees**,
  /// which is what `Trip.amount` and `truck_hire_cost` are.
  Map<String, dynamic> toJson() => {
    'party_id': partyId,
    'route': {'origin': origin.trim(), 'destination': destination.trim()},
    'start_date': startDate!.toUtc().toIso8601String(),
    'truck_no': truckNo,
    if (driverId != null) 'driver_id': driverId,
    'ownership_mode': hired ? 'supplier' : 'self',
    if (hired) ...{
      'supplier_id': supplierId,
      'truck_hire_cost': hireCost.toJson(),
    },
    // The server recomputes amount from units × rate only when amount is
    // missing, so the app sends the figure it showed the user — and the basis
    // alongside it, which is what makes an invoice explicable later.
    'billing_type': billing.wire,
    if (!billing.isFixed) ...{'units': units.toJson(), 'rate': rate.toJson()},
    'amount': billedAmount.toJson(),
    'fm_no': fmNo.trim(),
    if (lr.trim().isNotEmpty) 'lr': lr.trim().toUpperCase(),
    // Absent rather than null when unset — the server writes `|| null` for
    // each of these, so an omitted key and an explicit null land the same,
    // and a smaller body is one less thing to read in a log.
    if (ewayBillNumber.isNotEmpty) 'eway_bill_number': ewayBillNumber,
    if (ewbValidityDate != null)
      'ewb_validity_date': ewbValidityDate!.toUtc().toIso8601String(),
    if (guaranteedWeight.trim().isNotEmpty)
      'guaranteed_weight': guaranteedWeight.trim(),
    if (notes.trim().isNotEmpty) 'notes': notes.trim(),
  };
}
