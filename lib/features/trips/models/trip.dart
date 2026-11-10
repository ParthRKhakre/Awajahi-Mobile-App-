import '../../../core/money/money.dart';

/// Phase 4 — Trips. Boards 11, 12 and 13.
///
/// `status` is an integer 0–5 on the wire, not a string. The ladder is
/// strictly forward and exactly one step at a time; `PATCH /trips/:id/status`
/// enforces it server-side and there is no backward path through the
/// controller. That is why the timeline on board 12 is read-only.
enum TripStatus {
  loading(0, 'Loading', 'Loading'),
  loaded(1, 'Loaded', 'Loaded'),
  inTransit(2, 'In-Transit', 'In-\nTransit'),
  unloading(3, 'Unloading', 'Un-\nloading'),
  unloaded(4, 'Unloaded', 'Un-\nloaded'),
  podReceived(5, 'POD Received', 'POD');

  const TripStatus(this.wire, this.label, this.pipLabel);

  final int wire;
  final String label;

  /// The timeline caption. Broken by hand rather than by the layout: a 44dp
  /// column splits "Unloading" into "Unloadin / g", which reads as a bug.
  final String pipLabel;

  /// Anything before the truck has unloaded. Matches the server's
  /// ACTIVE_STATUSES, which backs its "one truck, one active trip" index.
  bool get isActive => wire <= TripStatus.unloading.wire;

  bool get isComplete => this == TripStatus.podReceived;

  /// The single legal next step, or null at the end of the ladder.
  TripStatus? get next => isComplete ? null : TripStatus.values[wire + 1];

  /// What the button at the bottom of board 12 should say.
  String get advanceLabel => switch (this) {
    TripStatus.loading => 'Mark loaded',
    TripStatus.loaded => 'Start transit',
    TripStatus.inTransit => 'Mark unloading',
    TripStatus.unloading => 'Mark unloaded',
    TripStatus.unloaded => 'POD received',
    TripStatus.podReceived => 'Done',
  };

  static TripStatus from(Object? raw) {
    final n = raw is num ? raw.toInt() : int.tryParse('$raw');
    if (n == null || n < 0 || n >= TripStatus.values.length) {
      // An unknown code is not a crash and not silently "Loading" — it is
      // held at the start of the ladder so nothing is ever shown as further
      // along than it really is.
      return TripStatus.loading;
    }
    return TripStatus.values[n];
  }
}

/// When a trip reached one rung of the ladder.
///
/// `Trip.milestone_dates` is written on every status change, seeded at
/// creation with Loading, and popped when a status is reverted — so the last
/// entry for a rung is the one that counts, and a rung can legitimately have
/// none at all on a trip imported in bulk.
class TripMilestone {
  const TripMilestone({required this.status, required this.at, this.note});

  final TripStatus status;
  final DateTime at;

  /// The server's own label for the rung, or whatever the person moving the
  /// trip typed instead.
  final String? note;

  static List<TripMilestone> decode(Object? data) {
    if (data is! List) return const [];
    final out = <TripMilestone>[];
    for (final row in data) {
      if (row is! Map) continue;
      final at = DateTime.tryParse(row['at']?.toString() ?? '');
      // A milestone with no timestamp is the one thing this type cannot
      // represent, and "changed on —" is worse than not showing the row.
      if (at == null) continue;
      final note = row['note']?.toString().trim();
      out.add(
        TripMilestone(
          status: TripStatus.from(row['status']),
          at: at,
          note: (note == null || note.isEmpty) ? null : note,
        ),
      );
    }
    out.sort((a, b) => a.at.compareTo(b.at));
    return out;
  }
}

/// A named party on a trip — customer, supplier, driver. All four lookups in
/// `listTripsEnriched` return `null` rather than an empty object when the row
/// is missing, so every one of these is nullable at the call site.
class TripContact {
  const TripContact({required this.id, required this.name, this.phone});

  final String id;
  final String name;
  final String? phone;

  static TripContact? fromJson(Object? j) {
    if (j is! Map) return null;
    final name = j['name']?.toString().trim() ?? '';
    if (name.isEmpty) return null;
    return TripContact(
      id: (j['party_id'] ?? j['driver_id'] ?? j['supplier_id'] ?? '')
          .toString(),
      name: name,
      phone: (j['phone'] ?? j['contact_number'])?.toString(),
    );
  }
}

/// The rolled-up money on a trip, as the list aggregation computes it.
class TripPnl {
  const TripPnl({
    required this.chargesToBill,
    required this.chargesNotToBill,
    required this.payments,
    required this.balance,
    this.netProfit,
  });

  final Money chargesToBill;
  final Money chargesNotToBill;
  final Money payments;

  /// freight + billable charges − payments − non-billable charges.
  final Money balance;

  /// `pnl.net_profit` from the list aggregation: freight + billable charges
  /// + other income − non-billable charges − expenses − hire cost. Null when
  /// the server did not send it, so a card shows nothing rather than a
  /// confident ₹0 profit.
  final Money? netProfit;

  static const zero = TripPnl(
    chargesToBill: Money.zero,
    chargesNotToBill: Money.zero,
    payments: Money.zero,
    balance: Money.zero,
  );

  factory TripPnl.fromJson(Object? j) {
    if (j is! Map) return zero;
    return TripPnl(
      chargesToBill: Money.from(j['charges_to_bill']),
      chargesNotToBill: Money.from(j['charges_not_to_bill']),
      payments: Money.from(j['total_payments']),
      balance: Money.from(j['balance']),
      netProfit: j['net_profit'] == null ? null : Money.from(j['net_profit']),
    );
  }
}

/// What went wrong at unloading, if anything: `Trip.unloading_exception`.
///
/// Written with the move to Unloaded (`PATCH /trips/:id/status` with
/// `unloading_exception` in the body) and null on every trip unloaded before
/// the field existed. Quantities are in [unit], which the server defaults to
/// MT.
enum ExceptionType {
  shortage('shortage', 'Shortage'),
  damage('damage', 'Damage'),
  both('both', 'Shortage and damage'),
  other('other', 'Other');

  const ExceptionType(this.wire, this.label);

  final String wire;
  final String label;

  bool get hasDamage => this == damage || this == both;

  static ExceptionType? from(Object? raw) {
    for (final t in values) {
      if (t.wire == raw) return t;
    }
    return null;
  }
}

class UnloadingException {
  const UnloadingException({
    required this.type,
    this.loadedQty,
    this.deliveredQty,
    this.damageQty,
    this.unit = 'MT',
    this.remarks,
    this.claim,
  });

  final ExceptionType type;
  final num? loadedQty;
  final num? deliveredQty;
  final num? damageQty;
  final String unit;
  final String? remarks;

  /// What the customer is claiming, in rupees. Null when none was entered.
  final Money? claim;

  /// Loaded minus delivered, never negative, rounded to three places as the
  /// web form does. Null unless both sides are known.
  num? get shortageQty {
    final l = loadedQty;
    final d = deliveredQty;
    if (l == null || d == null || l <= d) return null;
    return num.parse((l - d).toStringAsFixed(3));
  }

  /// The body the server stores verbatim under `unloading_exception`.
  ///
  /// `photos` and `documents` go up empty: the app files pictures as trip
  /// documents through the outbox, so they upload when there is signal
  /// rather than holding up the status change.
  Map<String, dynamic> toJson() => {
    'has_exception': true,
    'exception_type': type.wire,
    'loaded_qty': loadedQty,
    'delivered_qty': deliveredQty,
    'shortage_qty': shortageQty ?? 0,
    'damage_qty': type.hasDamage ? damageQty : null,
    'unit': unit,
    'receiver_remarks': remarks?.trim() ?? '',
    'claim_amount': claim == null ? null : claim!.paise / 100,
    'photos': const <Object>[],
    'documents': const <Object>[],
  };

  /// Null for a clean unloading, a missing field, or an unknown type.
  static UnloadingException? fromJson(Object? j) {
    if (j is! Map || j['has_exception'] != true) return null;
    final type = ExceptionType.from(j['exception_type']);
    if (type == null) return null;
    num? n(Object? v) => v is num ? v : num.tryParse('${v ?? ''}');
    final remarks = (j['receiver_remarks'] ?? j['remarks'])?.toString().trim();
    final claim = n(j['claim_amount']);
    final unit = j['unit']?.toString().trim();
    return UnloadingException(
      type: type,
      loadedQty: n(j['loaded_qty']),
      deliveredQty: n(j['delivered_qty']),
      damageQty: n(j['damage_qty']),
      unit: (unit == null || unit.isEmpty) ? 'MT' : unit,
      remarks: (remarks == null || remarks.isEmpty) ? null : remarks,
      claim: (claim == null || claim <= 0) ? null : Money.from(claim),
    );
  }

  /// The clean-unloading body: says so explicitly rather than leaving the
  /// field null, which the web reads as "not asked".
  static const Map<String, dynamic> cleanJson = {'has_exception': false};
}

class Trip {
  const Trip({
    required this.id,
    required this.number,
    required this.status,
    required this.origin,
    required this.destination,
    required this.freight,
    required this.pnl,
    this.fmNo,
    this.lr,
    this.truckNo,
    this.party,
    this.driver,
    this.supplier,
    this.startDate,
    this.endDate,
    this.ownershipMode,
    this.guaranteedWeight,
    this.invoiced = false,
    this.milestones = const [],
    this.documentCount,
    this.units,
    this.unloadingException,
    this.slipDriverName,
    this.slipDriverContact,
    this.ewbNumber,
    this.ewbValidUntil,
  });

  final String id;

  /// Human-facing reference. Falls back to the id when the server has not
  /// assigned one — a blank chip on a list card reads as a broken row.
  final String number;

  final TripStatus status;
  final String origin;
  final String destination;

  /// `Trip.amount` — the freight, in **rupees**. There is a separate
  /// `amount_paise` column on the model that this endpoint does not use.
  final Money freight;

  final TripPnl pnl;

  /// The freight memo number. What the trade calls the trip and what the
  /// paperwork carries — `trip_number` is the database's name for it, which
  /// nobody at a weighbridge has ever heard of.
  ///
  /// Nullable because a server that predates the field simply will not send
  /// it, and because create only requires it for a non-draft trip.
  final String? fmNo;

  final String? lr;
  final String? truckNo;
  final TripContact? party;
  final TripContact? driver;
  final TripContact? supplier;
  final DateTime? startDate;
  final DateTime? endDate;

  /// 'self' or 'supplier'. A hired lorry is worth showing on the card.
  final String? ownershipMode;

  /// What the load was booked at, as free text.
  ///
  /// A String on the server too, not a number: a fleet writes "25 MT" as
  /// readily as "25", and the create form deliberately does not impose a rule
  /// the server does not have.
  ///
  /// It was write-only in this app until 0.9.10 — the create form sent it and
  /// nothing read it back, so a trip booked on a phone showed its weight
  /// nowhere. The field was always on the wire: `listTripsEnriched` ends in
  /// `$addFields` with no `$project`, so the whole document is returned.
  final String? guaranteedWeight;

  final bool invoiced;

  /// What the card and the header call this trip.
  ///
  /// FM first because that is the number written on the memo in the driver's
  /// hand; the trip number, and then the raw id, are fallbacks so a card can
  /// never render a blank reference. A blank chip reads as a broken row.
  String get reference {
    final fm = fmNo?.trim();
    return (fm != null && fm.isNotEmpty) ? fm : number;
  }

  /// True when [reference] is the FM number rather than a fallback — the
  /// label beside it has to say which one the reader is looking at.
  bool get hasFmNo => fmNo?.trim().isNotEmpty ?? false;

  /// Plenty of tenants number their memos `FM/2026/0042` or `FM-001`, so a
  /// blanket prefix produced "FM FM/2026/0042" on the card — which reads as a
  /// rendering fault, not as a number.
  static final _alreadyPrefixed = RegExp(r'^fm(?![a-z])', caseSensitive: false);

  /// What a card, a title or a receipt actually prints.
  ///
  /// One place, so the list, the detail header and anything added later can
  /// never disagree about how a trip is named.
  String get referenceLabel {
    if (!hasFmNo) return reference;
    return _alreadyPrefixed.hasMatch(reference) ? reference : 'FM $reference';
  }

  /// Oldest first. Empty against a server that predates the field.
  final List<TripMilestone> milestones;

  /// How many papers the server holds for this trip: documents filed against
  /// it plus freight memos that name it.
  ///
  /// Only `GET /trips/:id` sends it — the list does not — so null means "not
  /// asked yet", not "none". The Docs tab must not print a 0 for a trip it has
  /// only seen on the list.
  final int? documentCount;

  /// `Trip.units` — the booked quantity the freight was rated on. Seeds the
  /// loaded quantity on the unloading form, as the web does.
  final num? units;

  final UnloadingException? unloadingException;

  /// Who drove, as written on the loading slip. A hired lorry's driver is
  /// often nobody in the fleet's driver list, so this is the only place the
  /// name and number live.
  final String? slipDriverName;
  final String? slipDriverContact;

  /// The 12-digit e-way bill number, typed in or read off an uploaded PDF.
  final String? ewbNumber;

  /// When the e-way bill stops covering the movement. A lorry stopped with
  /// an expired one is fined, so the screen counts down to it.
  final DateTime? ewbValidUntil;

  /// Whole days left on the e-way bill, or null without a validity date.
  /// Negative once it has run out.
  int? ewbDaysLeft(DateTime now) {
    final until = ewbValidUntil;
    if (until == null) return null;
    final a = DateTime(now.year, now.month, now.day);
    final l = until.toLocal();
    return DateTime(l.year, l.month, l.day).difference(a).inDays;
  }

  /// The last time this trip reached [rung], or null if it never did.
  ///
  /// Last rather than first: a status reverted and re-advanced leaves two
  /// entries, and the later one describes where the trip actually is.
  TripMilestone? milestoneFor(TripStatus rung) {
    TripMilestone? found;
    for (final m in milestones) {
      if (m.status == rung) found = m;
    }
    return found;
  }

  /// When the trip reached the status it is on now.
  DateTime? get statusChangedAt => milestoneFor(status)?.at;

  bool get isHired => ownershipMode == 'supplier';
  bool get isActive => status.isActive;

  /// "Nagpur → Raipur"
  String get route =>
      [origin, destination].where((s) => s.isNotEmpty).join('  →  ');

  /// Money still out there. Amber whenever non-zero, per board 11 — it is not
  /// an error, but it is not settled either.
  bool get hasBalance => pnl.balance.paise != 0;

  static String _str(Object? v) => v?.toString().trim() ?? '';

  static DateTime? _date(Object? v) {
    final s = v?.toString();
    return (s == null || s.isEmpty) ? null : DateTime.tryParse(s);
  }

  factory Trip.fromJson(Map<dynamic, dynamic> j) {
    final route = j['route'];
    final r = route is Map ? route : const {};
    final id = _str(j['trip_id']).isNotEmpty
        ? _str(j['trip_id'])
        : _str(j['_id']);
    final number = _str(j['trip_number']);

    return Trip(
      id: id,
      number: number.isNotEmpty ? number : id,
      status: TripStatus.from(j['status']),
      origin: _str(r['origin']),
      destination: _str(r['destination']),
      freight: Money.from(j['amount']),
      pnl: TripPnl.fromJson(j['pnl']),
      // The controller spells it `fm_no`; `fmNo` is read too so a serialiser
      // that camel-cases the payload does not silently drop it.
      fmNo: _str(j['fm_no']).isNotEmpty
          ? _str(j['fm_no'])
          : (_str(j['fmNo']).isEmpty ? null : _str(j['fmNo'])),
      lr: _str(j['lr']).isEmpty ? null : _str(j['lr']),
      truckNo: _str(j['truck_no']).isEmpty ? null : _str(j['truck_no']),
      party: TripContact.fromJson(j['party']),
      driver: TripContact.fromJson(j['driver']),
      supplier: TripContact.fromJson(j['supplier']),
      startDate: _date(j['start_date']),
      endDate: _date(j['end_date']),
      ownershipMode: _str(j['ownership_mode']).isEmpty
          ? null
          : _str(j['ownership_mode']),
      guaranteedWeight: _str(j['guaranteed_weight']).isEmpty
          ? null
          : _str(j['guaranteed_weight']),
      invoiced: j['invoice'] == true,
      milestones: TripMilestone.decode(j['milestone_dates']),
      documentCount: _count(j['document_count']),
      units: _positive(j['units']),
      unloadingException: UnloadingException.fromJson(j['unloading_exception']),
      slipDriverName: _slip(j, 'driver_name'),
      slipDriverContact: _slip(j, 'driver_contact'),
      ewbNumber: _str(j['eway_bill_number']).isEmpty
          ? null
          : _str(j['eway_bill_number']),
      ewbValidUntil: _date(j['ewb_validity_date']),
    );
  }

  static num? _positive(Object? v) {
    final n = v is num ? v : num.tryParse('${v ?? ''}');
    return (n == null || n <= 0) ? null : n;
  }

  static String? _slip(Map<dynamic, dynamic> j, String key) {
    final slip = j['loading_slip'];
    if (slip is! Map) return null;
    final v = _str(slip[key]);
    return v.isEmpty ? null : v;
  }

  static int? _count(Object? v) {
    final n = v is num ? v.toInt() : int.tryParse('${v ?? ''}');
    return (n == null || n < 0) ? null : n;
  }
}

/// One page of `GET /trips`, which answers
/// `{ trips, total, page, limit }` inside the usual `data` envelope.
class TripPage {
  const TripPage({
    required this.trips,
    required this.total,
    required this.page,
    required this.limit,
  });

  final List<Trip> trips;
  final int total;
  final int page;
  final int limit;

  static const empty = TripPage(trips: [], total: 0, page: 1, limit: 20);

  /// Whether another page exists. Derived from how many rows have been seen
  /// rather than from `page * limit`, so a short page ends the scroll even if
  /// the server's total disagrees.
  bool hasMoreAfter(int seen) => seen < total && trips.isNotEmpty;

  static int _int(Object? v, int fallback) =>
      v is num ? v.toInt() : (int.tryParse('$v') ?? fallback);

  factory TripPage.fromJson(Object? data) {
    if (data is! Map) return empty;
    final raw = data['trips'];
    return TripPage(
      trips: [
        if (raw is List)
          for (final t in raw)
            if (t is Map) Trip.fromJson(t),
      ].where((t) => t.id.isNotEmpty).toList(),
      total: _int(data['total'], 0),
      page: _int(data['page'], 1),
      limit: _int(data['limit'], 20),
    );
  }
}

/// What the chip row on board 11 offers.
///
/// The server takes `status` as either a keyword — `active`, `completed` — or
/// a bare rung number, so each of these maps to exactly one query value and
/// no filtering happens on the client.
enum TripFilter {
  active('active', 'Active', null),
  loading('0', 'Loading', TripStatus.loading),
  loaded('1', 'Loaded', TripStatus.loaded),
  inTransit('2', 'In-Transit', TripStatus.inTransit),
  unloading('3', 'Unloading', TripStatus.unloading),
  unloaded('4', 'Unloaded', TripStatus.unloaded),
  completed('completed', 'Completed', TripStatus.podReceived),
  all(null, 'All', null);

  const TripFilter(this.wire, this.label, this.rung);

  /// The `status` query value, or null to omit the parameter entirely.
  final String? wire;
  final String label;

  /// The rung this chip stands for, where it stands for exactly one. Drives
  /// the chip's colour so the row reads as the same ramp as the badges.
  final TripStatus? rung;
}
