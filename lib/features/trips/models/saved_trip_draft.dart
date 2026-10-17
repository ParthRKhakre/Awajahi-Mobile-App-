/// F-144 — a half-filled trip, parked on the server to finish later.
///
/// `/trips/drafts` (TripDraftService), shared with the web's create-trip
/// wizard: `form_data` is the web form's whole state, key for key, so a
/// draft started on either side can be finished on the other. Kept per
/// company (unlike templates, BE-28) and deleted by the server after 30
/// days without a save.
library;

import '../../../core/money/money.dart';
import 'trip_draft.dart';
import 'trip_template.dart';

class SavedTripDraft {
  const SavedTripDraft({
    required this.id,
    required this.formData,
    this.savedAt,
  });

  final String id;
  final Map<dynamic, dynamic> formData;
  final DateTime? savedAt;

  /// The form data read through the template's accessors, which cover the
  /// shared keys.
  TripTemplate get _asTemplate =>
      TripTemplate(id: id, name: 'draft', formData: formData);

  String get routeLabel => _asTemplate.routeLabel;
  String? get partyId => _asTemplate.partyId;
  String? get truckNo => _asTemplate.truckNo;

  String? _s(String key) {
    final v = formData[key]?.toString().trim();
    return (v == null || v.isEmpty || v == 'null') ? null : v;
  }

  String? get fmNo => _s('fm_no');

  static SavedTripDraft? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = j['draft_id']?.toString() ?? '';
    if (id.isEmpty) return null;
    final fd = j['form_data'];
    return SavedTripDraft(
      id: id,
      formData: fd is Map ? fd : const {},
      savedAt: DateTime.tryParse(
        j['last_saved_at']?.toString() ?? '',
      )?.toLocal(),
    );
  }

  /// Newest first, as the server sorts them. The list answers either a bare
  /// array or `{drafts: [...]}`, as the web allows for.
  static List<SavedTripDraft> decodeAll(Object? data) {
    final list = data is Map ? data['drafts'] : data;
    return list is List
        ? list.map(fromJson).whereType<SavedTripDraft>().toList()
        : const [];
  }
}

String _ymd(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

String _amount(Money m) => m.paise == 0 ? '' : m.toJson();

/// [d] in the web form's keys, every field the phone has — what the
/// template keeps plus the per-trip ones a template leaves out.
Map<String, Object?> draftFormData(TripDraft d) => {
  ...templateFormData(d),
  'start_date': d.startDate == null ? '' : _ymd(d.startDate!.toLocal()),
  'lr': d.lr.trim(),
  'fm_no': d.fmNo.trim(),
  'eway_bill_number': d.ewayBillNumber,
  'ewb_validity_date': d.ewbValidityDate == null
      ? ''
      : _ymd(d.ewbValidityDate!.toLocal()),
  'units': d.billing.isFixed ? 1 : d.units.label,
  'amount': _amount(d.billedAmount),
};

/// [base] with the draft laid over it — [applyTemplate] for the shared keys,
/// then the per-trip fields a template never carries.
TripDraft restoreDraft(
  TripDraft base,
  SavedTripDraft saved, {
  Map<String, String> names = const {},
}) {
  final t = saved._asTemplate;
  final d = applyTemplate(base, t, names: names);
  final f = saved.formData;
  String s(String k) {
    final v = f[k]?.toString().trim() ?? '';
    return v == 'null' ? '' : v;
  }

  DateTime? day(String k) {
    final p = DateTime.tryParse(s(k));
    return p == null ? null : DateTime(p.year, p.month, p.day);
  }

  final ewbDigits = s('eway_bill_number').replaceAll(RegExp(r'\D'), '');
  final ewbDay = day('ewb_validity_date');
  return d.copyWith(
    startDate: day('start_date') ?? base.startDate,
    lr: s('lr'),
    fmNo: s('fm_no'),
    ewayBillNumber: ewbDigits.length <= TripDraft.ewbDigits ? ewbDigits : '',
    ewbValidityDate: ewbDay == null
        ? null
        : DateTime(ewbDay.year, ewbDay.month, ewbDay.day, 23, 59),
    clearEwbDate: ewbDay == null,
    units: t.billing.isFixed ? null : Units.tryParse(s('units')),
    freight: t.billing.isFixed ? Money.from(f['amount']) : null,
  );
}

/// Whether the form holds enough to be worth parking: a customer, a route
/// end, a lorry or an FM number.
bool worthDrafting(TripDraft d) =>
    d.partyId != null ||
    d.origin.trim().isNotEmpty ||
    d.destination.trim().isNotEmpty ||
    d.truckNo != null ||
    d.fmNo.trim().isNotEmpty;
