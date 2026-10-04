import '../../../core/time/ist.dart';

/// F2-01 … F2-07.
///
/// Decoded from the same `GET /api/trucks?excludeMarket=true` payload the
/// challan screens use. No extra endpoint, no extra cache — the six expiry
/// dates were always in that response, just never read.

/// The six the model actually carries. There is no separate "fitness" field;
/// the RC date is what the trade calls fitness.
enum ComplianceDoc {
  rc('rc_expiry_date', 'RC'),
  insurance('vehicle_insurance_upto', 'Insurance'),
  roadTax('vehicle_tax_upto', 'Road Tax'),
  puc('pucc_upto', 'PUC'),
  permit('permit_valid_upto', 'Permit'),
  nationalPermit('national_permit_upto', 'National Permit');

  const ComplianceDoc(this.field, this.label);

  /// The key inside `Truck.data`.
  final String field;
  final String label;
}

/// Where a date came from. `Truck.data.sources` tracks this per field, and the
/// two are not equally trustworthy: API came from the RTO, MANUAL came from a
/// person reading a book.
enum DateSource { api, manual, unknown }

class ComplianceDate {
  const ComplianceDate({
    required this.doc,
    required this.date,
    required this.source,
  });

  final ComplianceDoc doc;

  /// Null means "not on record" — genuinely common. Plenty of lorries have no
  /// national permit, and a blank is not the same as an expired one.
  final DateTime? date;

  final DateSource source;

  bool get isRecorded => date != null;

  ExpiryState? get state => date == null ? null : expiryState(date!);

  int? get daysLeft => date == null ? null : daysUntil(date!);

  bool get isExpired => state == ExpiryState.expired;
  bool get isSoon => state == ExpiryState.soon;

  /// `Expired 11 Aug` · `In 4 days` · `12 Dec`
  String get label => date == null ? 'Not on record' : expiryLabel(date!);
}

class TruckCompliance {
  const TruckCompliance({
    required this.truckNo,
    required this.dates,
    this.truckId,
    this.model,
    this.ownership,
    this.blacklisted = false,
    this.blacklistReasons = const [],
    this.insurerName,
    this.policyNumber,
    this.permitNumber,
    this.permitType,
    this.nationalPermitNumber,
    this.lastApiCheck,
    this.apiCheckCount = 0,
    this.checkFrozen = false,
    this.nextEmiDate,
    this.emiRepetition,
    this.emiCustomDays,
    this.nextServiceDate,
    this.serviceRepetition,
    this.serviceCustomDays,
  });

  final String truckNo;

  /// The `truck_id` the share endpoint wants.
  ///
  /// Every other compliance screen addresses a lorry by its plate, because
  /// `PUT /api/trucks/:truckNo` does. `POST /api/compliance/share` is the one
  /// that takes `vehicle_id`, so the id is carried alongside rather than
  /// looked up again. Null against a payload that predates it, which is why
  /// the share control checks before it offers.
  final String? truckId;

  /// Always all six, in enum order, whether recorded or not. A missing
  /// document is a row that says "Not on record", never an absent row.
  final List<ComplianceDate> dates;

  final String? model;
  final String? ownership;

  /// F2-05. The only thing on the screen that stops the lorry today.
  final bool blacklisted;
  final List<String> blacklistReasons;

  final String? insurerName;
  final String? policyNumber;
  final String? permitNumber;
  final String? permitType;
  final String? nationalPermitNumber;

  final DateTime? lastApiCheck;

  /// Lifetime cap is 5 per lorry; past it the server refuses further RC syncs.
  final int apiCheckCount;
  final bool checkFrozen;

  // F2-06 / F2-07 — the owner's own reminders. Nothing syncs these.
  final DateTime? nextEmiDate;
  final String? emiRepetition;
  final int? emiCustomDays;
  final DateTime? nextServiceDate;
  final String? serviceRepetition;
  final int? serviceCustomDays;

  bool get neverSynced => lastApiCheck == null;

  List<ComplianceDate> get expired => dates.where((d) => d.isExpired).toList();
  List<ComplianceDate> get expiringSoon =>
      dates.where((d) => d.isSoon).toList();
  List<ComplianceDate> get recorded =>
      dates.where((d) => d.isRecorded).toList();
  List<ComplianceDate> get missing =>
      dates.where((d) => !d.isRecorded).toList();

  /// Worst state across the six. Null when nothing is on record at all —
  /// which is not "valid", it is "unknown", and the UI must say so.
  ExpiryState? get worst {
    if (recorded.isEmpty) return null;
    if (expired.isNotEmpty) return ExpiryState.expired;
    if (expiringSoon.isNotEmpty) return ExpiryState.soon;
    return ExpiryState.valid;
  }

  /// The soonest date that still needs attention, for the summary line.
  ComplianceDate? get mostUrgent {
    final candidates = [...expired, ...expiringSoon];
    if (candidates.isEmpty) return null;
    candidates.sort((a, b) => a.date!.compareTo(b.date!));
    return candidates.first;
  }

  static DateTime? _date(Object? v) {
    final s = v?.toString();
    if (s == null || s.isEmpty) return null;
    return DateTime.tryParse(s);
  }

  static String? _str(Object? v) {
    final s = v?.toString().trim();
    return (s == null || s.isEmpty) ? null : s;
  }

  factory TruckCompliance.fromTruckJson(Map<dynamic, dynamic> j) {
    final raw = j['data'];
    final d = raw is Map ? raw : const {};

    final sourcesRaw = d['sources'];
    final sources = sourcesRaw is Map ? sourcesRaw : const {};

    DateSource sourceFor(String field) {
      final v = sources[field]?.toString().toUpperCase();
      if (v == 'API') return DateSource.api;
      if (v == 'MANUAL') return DateSource.manual;
      return DateSource.unknown;
    }

    return TruckCompliance(
      truckNo: j['truck_no']?.toString() ?? '',
      truckId: _str(j['truck_id']),
      model: _str(j['model']),
      ownership: _str(j['ownership']),
      dates: ComplianceDoc.values
          .map(
            (doc) => ComplianceDate(
              doc: doc,
              date: _date(d[doc.field]),
              source: sourceFor(doc.field),
            ),
          )
          .toList(),
      blacklisted: d['blacklist_status'] == true,
      blacklistReasons:
          (d['blacklist_details'] as List?)
              ?.map((e) => e.toString())
              .where((e) => e.trim().isNotEmpty)
              .toList() ??
          const [],
      insurerName: _str(d['vehicle_insurance_company_name']),
      policyNumber: _str(d['vehicle_insurance_policy_number']),
      permitNumber: _str(d['permit_number']),
      permitType: _str(d['permit_type']),
      nationalPermitNumber: _str(d['national_permit_number']),
      lastApiCheck: _date(d['last_api_check']),
      apiCheckCount: (d['api_check_count'] as num?)?.toInt() ?? 0,
      checkFrozen: d['check_frozen'] == true,
      nextEmiDate: _date(d['next_emi_date']),
      emiRepetition: _str(d['next_emi_repetition']),
      emiCustomDays: (d['next_emi_custom_days'] as num?)?.toInt(),
      nextServiceDate: _date(d['next_service_date']),
      serviceRepetition: _str(d['next_service_repetition']),
      serviceCustomDays: (d['next_service_custom_days'] as num?)?.toInt(),
    );
  }
}

/// One expiring thing, flattened across the fleet. F2-21.
class ExpiryItem {
  const ExpiryItem({
    required this.label,
    required this.owner,
    required this.date,
    required this.state,
  });

  /// What expires — "RC", "Insurance", "Driving licence".
  final String label;

  /// Whose — a plate, a driver name.
  final String owner;

  final DateTime date;
  final ExpiryState state;

  int get daysLeft => daysUntil(date);
}

class FleetCompliance {
  const FleetCompliance({
    required this.trucks,
    required this.expiredCount,
    required this.soonCount,
    required this.validCount,
    required this.unknownCount,
  });

  final List<TruckCompliance> trucks;

  /// Lorries with at least one expired document.
  final int expiredCount;

  /// Lorries whose worst state is "within 30 days".
  final int soonCount;

  /// Lorries with everything recorded and valid.
  final int validCount;

  /// Lorries with nothing on record. Counted apart from valid on purpose —
  /// "we don't know" is not "it's fine".
  final int unknownCount;

  bool get allClear => expiredCount == 0 && soonCount == 0 && validCount > 0;

  /// Worst first: expired, then soonest expiry, then everything else.
  List<TruckCompliance> get sorted {
    int rank(TruckCompliance t) => switch (t.worst) {
      ExpiryState.expired => 0,
      ExpiryState.soon => 1,
      ExpiryState.valid => 2,
      null => 3,
    };
    final list = [...trucks];
    list.sort((a, b) {
      final r = rank(a).compareTo(rank(b));
      if (r != 0) return r;
      final ua = a.mostUrgent?.date, ub = b.mostUrgent?.date;
      if (ua != null && ub != null) return ua.compareTo(ub);
      return a.truckNo.compareTo(b.truckNo);
    });
    return list;
  }

  /// Everything with a date on it, across the fleet. Expired first, then by
  /// how soon. F2-21.
  List<ExpiryItem> get expiringItems {
    final out = <ExpiryItem>[];
    for (final t in trucks) {
      for (final d in t.dates) {
        if (d.date == null) continue;
        final s = d.state!;
        if (s == ExpiryState.valid) continue;
        out.add(
          ExpiryItem(
            label: d.doc.label,
            owner: t.truckNo,
            date: d.date!,
            state: s,
          ),
        );
      }
    }
    out.sort((a, b) => a.date.compareTo(b.date));
    return out;
  }

  factory FleetCompliance.from(List<TruckCompliance> trucks) {
    var expired = 0, soon = 0, valid = 0, unknown = 0;
    for (final t in trucks) {
      switch (t.worst) {
        case ExpiryState.expired:
          expired++;
        case ExpiryState.soon:
          soon++;
        case ExpiryState.valid:
          valid++;
        case null:
          unknown++;
      }
    }
    return FleetCompliance(
      trucks: trucks,
      expiredCount: expired,
      soonCount: soon,
      validCount: valid,
      unknownCount: unknown,
    );
  }
}
