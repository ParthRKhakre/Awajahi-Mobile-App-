/// F-141 — trip templates: a regular customer, route, lorry and rate, saved
/// once and used to start the next trip.
///
/// `/trips/templates`, shared with the web's create-trip wizard, so the
/// `form_data` here is the web's form shape, key for key: a template saved
/// on the phone opens on the web and the other way round. The server keeps
/// only `TEMPLATE_FIELDS` (TripTemplateService) — the per-trip numbers (FM,
/// LR, e-way bill, date, freight on a fixed rate) are never stored.
library;

import '../../../core/money/money.dart';
import 'trip_draft.dart';

class TripTemplate {
  const TripTemplate({
    required this.id,
    required this.name,
    this.description = '',
    this.useCount = 0,
    this.formData = const {},
  });

  final String id;
  final String name;
  final String description;
  final int useCount;
  final Map<dynamic, dynamic> formData;

  String? _s(String key) {
    final v = formData[key]?.toString().trim();
    return (v == null || v.isEmpty || v == 'null') ? null : v;
  }

  String get origin {
    final r = formData['route'];
    return r is Map ? (r['origin']?.toString().trim() ?? '') : '';
  }

  String get destination {
    final r = formData['route'];
    return r is Map ? (r['destination']?.toString().trim() ?? '') : '';
  }

  bool get hired => _s('ownership_mode') == 'supplier';
  String? get partyId => _s('party_id');
  String? get supplierId => _s('supplier_id');
  String? get truckNo => _s('truck_no');
  String? get driverId => _s('driver_id');
  BillingType get billing => BillingType.from(formData['billing_type']);
  Money get rate => Money.from(formData['rate']);
  Money get hireCost => Money.from(formData['truck_hire_cost']);
  String get guaranteedWeight => _s('guaranteed_weight') ?? '';
  String get notes => _s('notes') ?? '';

  /// "Nagpur → Raipur" for the list; the city before any ", State".
  String get routeLabel {
    String city(String s) {
      final i = s.indexOf(',');
      return (i > 0 ? s.substring(0, i) : s).trim();
    }

    if (origin.isEmpty && destination.isEmpty) return '';
    return '${city(origin)} → ${city(destination)}';
  }

  static TripTemplate? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = j['template_id']?.toString() ?? '';
    final name = j['name']?.toString().trim() ?? '';
    if (id.isEmpty || name.isEmpty) return null;
    final fd = j['form_data'];
    return TripTemplate(
      id: id,
      name: name,
      description: j['description']?.toString().trim() ?? '',
      useCount: (j['use_count'] as num?)?.toInt() ?? 0,
      formData: fd is Map ? fd : const {},
    );
  }

  /// Most used first, as the server sorts them.
  static List<TripTemplate> decodeAll(Object? data) => data is List
      ? data.map(fromJson).whereType<TripTemplate>().toList()
      : const [];
}

/// Rupees as a number, the way the web's form holds a typed amount; null
/// for nothing.
num? _rupees(Money m) {
  if (m.paise == 0) return null;
  return m.paise % 100 == 0 ? m.paise ~/ 100 : m.paise / 100;
}

/// The web form's keys for what [d] says — only the ones a template keeps,
/// and only those that are filled.
Map<String, Object?> templateFormData(TripDraft d) => {
  'ownership_mode': d.hired ? 'supplier' : 'self',
  'party_id': ?d.partyId,
  if (d.hired) 'supplier_id': ?d.supplierId,
  'route': {'origin': d.origin.trim(), 'destination': d.destination.trim()},
  'truck_no': ?d.truckNo,
  'driver_id': ?d.driverId,
  'billing_type': d.billing.wire,
  if (!d.billing.isFixed) 'rate': ?_rupees(d.rate),
  if (d.hired) 'truck_hire_cost': ?_rupees(d.hireCost),
  if (d.guaranteedWeight.trim().isNotEmpty)
    'guaranteed_weight': d.guaranteedWeight.trim(),
  if (d.notes.trim().isNotEmpty) 'notes': d.notes.trim(),
};

/// [base] with [t] laid over it. What the template does not hold — the date,
/// FM, LR and e-way bill numbers, and the freight on a fixed rate — stays as
/// it was in [base].
///
/// Names come from [names] (id → label), looked up by the caller from the
/// pickers' own lists: the template stores ids only. An id with no name (a
/// customer or driver since deleted) is left unset rather than shown as a
/// bare id, so the form asks for it again.
TripDraft applyTemplate(
  TripDraft base,
  TripTemplate t, {
  Map<String, String> names = const {},
}) {
  final party = t.partyId != null ? names[t.partyId] : null;
  final supplier = t.supplierId != null ? names[t.supplierId] : null;
  final driver = t.driverId != null ? names[t.driverId] : null;
  return TripDraft(
    origin: t.origin.isEmpty ? base.origin : t.origin,
    destination: t.destination.isEmpty ? base.destination : t.destination,
    partyId: party == null ? base.partyId : t.partyId,
    partyName: party ?? base.partyName,
    startDate: base.startDate,
    hired: t.hired,
    truckNo: t.truckNo,
    driverId: driver == null ? null : t.driverId,
    driverName: driver,
    supplierId: t.hired && supplier != null ? t.supplierId : null,
    supplierName: t.hired ? supplier : null,
    hireCost: t.hired ? t.hireCost : Money.zero,
    billing: t.billing,
    units: base.units,
    rate: t.billing.isFixed ? Money.zero : t.rate,
    freight: base.freight,
    lr: base.lr,
    fmNo: base.fmNo,
    ewayBillNumber: base.ewayBillNumber,
    ewbValidityDate: base.ewbValidityDate,
    guaranteedWeight: t.guaranteedWeight.isEmpty
        ? base.guaranteedWeight
        : t.guaranteedWeight,
    notes: t.notes.isEmpty ? base.notes : t.notes,
  );
}
