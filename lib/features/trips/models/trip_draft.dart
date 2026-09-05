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
    this.freight = Money.zero,
    this.lr = '',
    this.fmNo = '',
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

  final Money freight;
  final String lr;
  final String fmNo;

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
      freight.paise > 0 && fmNo.trim().isNotEmpty && lrLooksValid(lr);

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
    Money? freight,
    String? lr,
    String? fmNo,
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
    freight: freight ?? this.freight,
    lr: lr ?? this.lr,
    fmNo: fmNo ?? this.fmNo,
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
    'amount': freight.toJson(),
    'fm_no': fmNo.trim(),
    if (lr.trim().isNotEmpty) 'lr': lr.trim().toUpperCase(),
  };
}
