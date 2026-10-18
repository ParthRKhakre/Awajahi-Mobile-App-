import '../../../core/money/money.dart';
import '../../print/print_repository.dart';
import 'trip.dart';
import 'trip_ledger.dart';

/// F-150 — the freight memo (FM), as `/fm-documents` keeps it.
///
/// The memo itself is `form_data`: a flat map with exactly the keys the
/// web's CreateFMModal writes, so a memo started on the phone opens on the
/// web and the other way round. Text throughout — amounts are what was
/// typed, dates are `YYYY-MM-DDTHH:mm` in local time, as a datetime-local
/// input gives them.
enum FmStatus {
  draft('Draft'),
  finalized('Finalized'),
  downloaded('Downloaded');

  const FmStatus(this.wire);

  final String wire;

  static FmStatus from(Object? v) =>
      values.firstWhere((s) => s.wire == v?.toString(), orElse: () => draft);
}

class FmDocument {
  const FmDocument({
    required this.id,
    required this.status,
    required this.form,
    this.fmNo,
    this.date,
    this.tripIds = const [],
  });

  final String id;
  final FmStatus status;
  final String? fmNo;
  final DateTime? date;
  final List<String> tripIds;

  /// `form_data`, values as strings except `materials`.
  final Map<String, Object?> form;

  /// The server refuses to change a finalized memo (422); so does the app.
  bool get editable => status == FmStatus.draft;

  String get label {
    final n = fmNo ?? form['challan_no']?.toString();
    return n == null || n.isEmpty ? 'Freight memo' : 'Freight memo · $n';
  }

  static FmDocument? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = j['fm_doc_id']?.toString();
    if (id == null || id.isEmpty) return null;
    final form = j['form_data'];
    final fm = j['fm_no']?.toString().trim();
    return FmDocument(
      id: id,
      status: FmStatus.from(j['status']),
      fmNo: fm == null || fm.isEmpty ? null : fm,
      date: DateTime.tryParse(j['date']?.toString() ?? '')?.toLocal(),
      tripIds: [
        if (j['trip_ids'] case final List ids)
          for (final i in ids) i.toString(),
      ],
      form: form is Map
          ? {for (final e in form.entries) e.key.toString(): e.value}
          : const {},
    );
  }

  /// `GET /fm-documents` answers `{ docs, total, page, limit }`.
  static List<FmDocument> decodeList(Object? data) {
    final docs = data is Map ? data['docs'] : data;
    return [
      if (docs is List)
        for (final d in docs) ?fromJson(d),
    ];
  }
}

/// What a datetime-local input holds: local time, minutes, no zone.
String fmLocal(DateTime? d) {
  if (d == null) return '';
  final l = d.toLocal();
  String p(int n) => n.toString().padLeft(2, '0');
  return '${l.year}-${p(l.month)}-${p(l.day)}T${p(l.hour)}:${p(l.minute)}';
}

DateTime? fmParse(Object? v) {
  final s = v?.toString().trim() ?? '';
  return s.isEmpty ? null : DateTime.tryParse(s);
}

/// One material line: `{ name, weight }`, both text.
typedef FmMaterial = ({String name, String weight});

List<FmMaterial> fmMaterials(Map<String, Object?> form) => [
  if (form['materials'] case final List list)
    for (final m in list)
      if (m is Map)
        (
          name: m['name']?.toString() ?? '',
          weight: m['weight']?.toString() ?? '',
        ),
];

String _plain(Money m) {
  if (m.paise == 0) return '';
  final s = m.toJson();
  return s.endsWith('.00') ? s.substring(0, s.length - 3) : s;
}

/// The memo's starting values, the way the web's buildInitialForm makes
/// them: company from `invoice-preview` (the active tenant's), route, lorry,
/// driver and dates from the trip, freight as the hire cost on a hired
/// lorry, and the advance as what has been paid to its owner.
Map<String, Object?> fmPrefill(
  Trip trip,
  TripPrintContext p, {
  Money hirePaid = Money.zero,
  DateTime? now,
}) {
  final raw = p.raw;
  String r(String k) {
    final v = raw[k]?.toString().trim();
    return v == null || v == 'null' ? '' : v;
  }

  final co = p.company;
  final parts = (co?.address ?? '').split(',').map((s) => s.trim()).toList();
  final pin = parts.isNotEmpty && RegExp(r'^\d{6}$').hasMatch(parts.last)
      ? parts.last
      : '';
  final slip = raw['loading_slip'] is Map ? raw['loading_slip'] as Map : {};
  final hireCost = Money.from(raw['truck_hire_cost'] ?? 0);
  final billing = switch (r('billing_type')) {
    'PerTonne' => 'Per Tonne',
    'PerKg' => 'Per Kg',
    final b => b,
  };
  DateTime? at(TripStatus s) => trip.milestoneFor(s)?.at;

  return {
    'company_gst': co?.gstin ?? '',
    'company_pan': co?.pan ?? '',
    'company_name': co?.name ?? '',
    'company_address': co?.address ?? '',
    'company_city': co?.city ?? '',
    'company_pincode': pin,
    'company_contact': co?.phone ?? '',
    'company_email': co?.email ?? '',
    'fm_date': fmLocal(now ?? DateTime.now()),
    'challan_no': trip.fmNo ?? '',
    'lr_rec_date': '',
    'from': trip.origin,
    'to': trip.destination,
    'truck_no': trip.truckNo ?? '',
    'total_freight': _plain(trip.isHired ? hireCost : trip.freight),
    'materials': [
      if (raw['material'] case final List list)
        for (final m in list)
          if (m is Map && (m['name']?.toString().trim() ?? '').isNotEmpty)
            {
              'name': m['name'].toString().trim(),
              'weight': (m['weight'] ?? '').toString(),
            },
    ],
    'weight': trip.guaranteedWeight ?? '',
    'unit': '',
    'bags': '',
    'advance': hirePaid.paise > 0
        ? _plain(hirePaid)
        : _plain(Money.from(slip['advance'] ?? 0)),
    'hamali': '',
    'commission': '',
    'driver_name': trip.driver?.name ?? trip.slipDriverName ?? '',
    'driver_mobile': trip.driver?.phone ?? trip.slipDriverContact ?? '',
    'vehicle_owner': '',
    'supplier_name': trip.supplier?.name ?? '',
    'billing_type': billing,
    'mileage': '',
    'bachat': r('bachhat') == '0' ? '' : r('bachhat'),
    'rto_entry': '',
    'notes': r('notes'),
    'driver_notes': '',
    'fm_remarks': '',
    'extra_charges': '',
    'tds': '',
    'tyre_charges': '',
    'spare_parts': '',
    'loading_arrival': fmLocal(at(TripStatus.values[0])),
    'loading_date': fmLocal(at(TripStatus.values[1]) ?? trip.startDate),
    'ls_date': '',
    'unloading_arrival': fmLocal(at(TripStatus.values[3])),
    'unloading_date': fmLocal(at(TripStatus.values[4]) ?? trip.endDate),
  };
}

/// What the web posts: `fm_no` and `challan_no` both the challan, the route
/// as two strings, the trip, the party, and the whole form.
Map<String, Object?> fmBody(Map<String, Object?> form, Trip trip) {
  final date = fmParse(form['fm_date']) ?? DateTime.now();
  final challan = form['challan_no']?.toString().trim() ?? '';
  return {
    'fm_no': challan,
    'challan_no': challan,
    'date': date.toUtc().toIso8601String(),
    'route': {'origin': form['from'] ?? '', 'destination': form['to'] ?? ''},
    'trip_ids': [trip.id],
    'party_id': trip.party?.id,
    'form_data': form,
  };
}

/// The web's checks, step by step, as one list.
List<String> fmProblems(Map<String, Object?> form) {
  bool blank(String k) => (form[k]?.toString().trim() ?? '').isEmpty;
  return [
    if (blank('company_name')) 'Company name',
    if (blank('challan_no')) 'Challan number',
    if (blank('from')) 'Starting location',
    if (blank('to')) 'Destination',
    if (blank('truck_no')) 'Lorry number',
  ];
}

/// The ledger's grouping, as FMDocumentPDF's expLabel has it.
String fmExpenseLabel(LedgerEntry e) {
  final sub = e.title.toLowerCase();
  final cat = (e.tag ?? '').toLowerCase();
  if (sub.contains('diesel') || sub.contains('fuel')) return 'Diesel';
  if (sub.contains('fastag')) return 'Fastag';
  if (sub.contains('toll')) return 'Toll';
  if (sub.contains('urea')) return 'Urea';
  if (sub.contains('unloading')) return 'Unloading';
  if (sub.contains('loading') || sub.contains('hamali')) return 'Loading';
  if (cat.contains('driver advance') || sub.contains('advance')) {
    return 'Advance';
  }
  if (sub.contains('repair') || sub.contains('maintenance')) return 'Repair';
  if (sub.contains('parking')) return 'Parking';
  if (sub.contains('bhatta') || sub.contains('allowance')) return 'Bhatta';
  return e.title;
}

/// Per-label totals, in the order each label first appears, zeros dropped.
List<(String, Money)> fmExpenseSummary(Iterable<LedgerEntry> expenses) {
  final totals = <String, Money>{};
  for (final e in expenses) {
    final k = fmExpenseLabel(e);
    totals[k] = (totals[k] ?? Money.zero) + e.amount;
  }
  return [
    for (final e in totals.entries)
      if (e.value.paise > 0) (e.key, e.value),
  ];
}
