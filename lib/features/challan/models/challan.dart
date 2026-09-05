import '../../../core/money/money.dart';

/// F1-04 — one challan, decoded defensively.
///
/// `Truck.data.challans` is `[Schema.Types.Mixed]`: the backend stores whatever
/// the compliance provider returned, with no schema and no validation. Fields
/// appear, disappear and change spelling between provider releases.
///
/// So every field here is optional, every lookup tries the spellings actually
/// seen in the wild, and a row that cannot be understood still renders with
/// whatever it does have rather than throwing away the whole list.
class Challan {
  const Challan({
    required this.raw,
    this.number,
    this.offence,
    this.amount = Money.zero,
    this.date,
    this.state,
    this.status,
    this.documentUrl,
    this.paymentUrl,
  });

  /// The undecoded record. Kept so a field we do not know about yet is still
  /// recoverable, and so a support question can be answered without a redeploy.
  final Map<String, dynamic> raw;

  final String? number;

  /// The provider spells it `offense`. We read both spellings and expose the
  /// British one, which is what the rest of the product uses.
  final String? offence;

  final Money amount;
  final DateTime? date;
  final String? state;

  /// Provider's own string, e.g. `Pending`, `Unpaid`, `Disposed`.
  final String? status;

  final String? documentUrl;
  final String? paymentUrl;

  /// Mirrors `isUnpaid` in `frontend/src/pages/ChallansPage.jsx` exactly. If
  /// that list ever changes, change it here in the same commit — a challan
  /// counted as unpaid on the web and paid on mobile is worse than either.
  static const _unpaid = {'unpaid', 'pending', 'due', 'outstanding'};

  bool get isUnpaid => _unpaid.contains((status ?? '').trim().toLowerCase());
  bool get isPaid => !isUnpaid && (status ?? '').trim().isNotEmpty;

  /// True when the record is too thin to show as a real challan.
  bool get isUndecodable => number == null && offence == null && amount.isZero;

  static Object? _pick(Map<dynamic, dynamic> j, List<String> keys) {
    for (final k in keys) {
      final v = j[k];
      if (v != null && v.toString().trim().isNotEmpty) return v;
    }
    return null;
  }

  static String? _str(Map<dynamic, dynamic> j, List<String> keys) =>
      _pick(j, keys)?.toString().trim();

  /// The provider sends `12/02/2025 02:58` — day-first, with an optional time.
  /// `DateTime.parse` reads that as an error or, worse, as February 12th.
  static DateTime? parseProviderDate(String? raw) {
    if (raw == null) return null;
    final s = raw.trim();
    if (s.isEmpty) return null;

    final datePart = s.split(RegExp(r'[ T]')).first;
    final bits = datePart.split(RegExp(r'[/-]'));
    if (bits.length == 3) {
      final a = int.tryParse(bits[0]);
      final b = int.tryParse(bits[1]);
      final c = int.tryParse(bits[2]);
      if (a != null && b != null && c != null) {
        // 2025-02-12 (ISO-ish) vs 12/02/2025 (provider). Decide by which end
        // carries the four-digit year.
        final (day, month, year) = bits[0].length == 4 ? (c, b, a) : (a, b, c);
        if (month >= 1 && month <= 12 && day >= 1 && day <= 31) {
          // Provider timestamps are IST wall-clock with no zone marker. Stored
          // as UTC-flagged so nothing shifts them again downstream.
          return DateTime.utc(year < 100 ? 2000 + year : year, month, day);
        }
      }
    }
    return DateTime.tryParse(s);
  }

  factory Challan.fromJson(Map<dynamic, dynamic> j) {
    Money amount;
    try {
      amount = Money.from(
        _pick(j, ['amount', 'challan_amount', 'fine_amount']),
      );
    } on FormatException {
      amount = Money.zero;
    }

    return Challan(
      raw: j.map((k, v) => MapEntry(k.toString(), v)),
      number: _str(j, [
        'challan_number',
        'challan_no',
        'challanNumber',
        'number',
      ]),
      offence: _str(j, ['offense', 'offence', 'offense_details', 'violation']),
      amount: amount,
      date: parseProviderDate(
        _str(j, ['date', 'challan_date', 'offense_date']),
      ),
      state: _str(j, ['state', 'challan_state', 'rto_state']),
      status: _str(j, ['status', 'challan_status', 'payment_status']),
      documentUrl: _str(j, ['document_url', 'documentUrl', 'challan_url']),
      paymentUrl: _str(j, ['payment_url', 'paymentUrl', 'pay_url']),
    );
  }
}

/// A lorry plus its cached challan block, as returned by
/// `GET /api/trucks?excludeMarket=true` — envelope `{success, count, data}`.
class TruckChallans {
  const TruckChallans({
    required this.truckNo,
    required this.challans,
    this.model,
    this.ownership,
    this.status,
    this.chassis,
    this.engine,
    this.pendingCount = 0,
    this.pendingAmount = Money.zero,
    this.totalCount = 0,
    this.lastChecked,
    this.blacklisted = false,
  });

  final String truckNo;
  final List<Challan> challans;

  final String? model;
  final String? ownership;
  final String? status;

  /// Both are required by the provider lookup. Without them
  /// `GET /api/compliance/challan/:truckNo` cannot run at all — which is why
  /// [needsIdentity] gates the whole feature for this lorry.
  final String? chassis;
  final String? engine;

  /// The backend's own rollups. Preferred over counting [challans] locally:
  /// they are what the web app shows, and a mismatch between the two surfaces
  /// is a support call.
  final int pendingCount;
  final Money pendingAmount;
  final int totalCount;

  final DateTime? lastChecked;
  final bool blacklisted;

  bool get needsIdentity =>
      (chassis ?? '').trim().isEmpty || (engine ?? '').trim().isEmpty;

  bool get neverChecked => lastChecked == null;

  /// `COMPLIANCE_CHALLAN_CACHE_DAYS` defaults to 30 server-side. Past it, a
  /// normal check re-fetches — so the figure on screen may be out of date.
  bool get isStale {
    final at = lastChecked;
    if (at == null) return true;
    return DateTime.now().toUtc().difference(at.toUtc()).inDays > 30;
  }

  List<Challan> get unpaid => challans.where((c) => c.isUnpaid).toList();
  List<Challan> get paid => challans.where((c) => c.isPaid).toList();

  bool get isClear => !needsIdentity && !neverChecked && pendingCount == 0;

  static Object? _at(Map<dynamic, dynamic> j, String key) => j[key];

  factory TruckChallans.fromTruckJson(Map<dynamic, dynamic> j) {
    final data = _at(j, 'data');
    final d = data is Map ? data : const {};

    final rawList = d['challans'];
    final challans = <Challan>[];
    if (rawList is List) {
      for (final item in rawList) {
        if (item is Map) {
          final c = Challan.fromJson(item);
          if (!c.isUndecodable) challans.add(c);
        }
      }
    }

    Money amount;
    try {
      amount = Money.from(d['challan_total_pending_amount']);
    } on FormatException {
      amount = Money.zero;
    }

    return TruckChallans(
      truckNo: j['truck_no']?.toString() ?? '',
      challans: challans,
      model: j['model']?.toString(),
      ownership: j['ownership']?.toString(),
      status: j['status']?.toString(),
      chassis: d['chassis']?.toString(),
      engine: d['engine']?.toString(),
      pendingCount: (d['challan_pending_count'] as num?)?.toInt() ?? 0,
      pendingAmount: amount,
      totalCount: (d['challan_total_count'] as num?)?.toInt() ?? 0,
      lastChecked: DateTime.tryParse(
        d['challan_last_checked']?.toString() ?? '',
      ),
      blacklisted: d['blacklist_status'] == true,
    );
  }
}

/// The rollups a truck carries alongside its challan array.
typedef ChallanRollups = ({
  bool hasPending,
  int pendingCount,
  num totalPending,
});

/// Recompute a truck's challan rollups from the raw stored array.
///
/// This is the client-side mirror of `applyChallanPayment` in
/// `backend/controllers/complianceController.js`, used for the optimistic
/// update when a payment is queued offline. **The two must stay identical** —
/// if they drift, the fleet total silently changes the moment sync lands, and
/// the owner sees a different number than the one they acted on.
///
/// Two rules carried over verbatim:
///  * pending is `status == 'Unpaid'` exactly, because
///    `invincibleOceanService._normaliseStatus` canonicalises to that one word.
///    'Disposed', '' and a missing status are all NOT owed.
///  * an unparseable amount contributes 0, never NaN. Without that guard a
///    single `"N/A"` from the provider renders the fleet summary as "₹NaN".
ChallanRollups recomputeRollups(List<dynamic> challans) {
  final pending = challans
      .whereType<Map>()
      .where((c) => c['status'] == 'Unpaid')
      .toList();

  var total = num.parse('0');
  for (final c in pending) {
    final n = num.tryParse(c['amount']?.toString() ?? '');
    if (n != null && n.isFinite) total += n;
  }

  return (
    hasPending: pending.isNotEmpty,
    pendingCount: pending.length,
    totalPending: total,
  );
}

/// How the challan lists are ordered.
///
/// The unpaid list is grouped by lorry, so amount and lorry sort the groups
/// while `oldest` reaches inside them for the earliest offence date — that is
/// the one an owner is actually chasing, and it is not the same lorry as the
/// one that owes the most.
enum ChallanSort {
  amount('Most owed first'),
  oldest('Oldest first'),
  newest('Newest first'),
  lorry('Lorry A-Z');

  const ChallanSort(this.label);

  final String label;
}

/// F1-03 — the number the owner opens the app for.
class FleetChallanSummary {
  const FleetChallanSummary({
    required this.trucks,
    required this.totalPending,
    required this.pendingCount,
    required this.affectedCount,
    required this.oldest,
    required this.needIdentityCount,
    required this.staleCount,
  });

  final List<TruckChallans> trucks;
  final Money totalPending;
  final int pendingCount;

  /// Lorries with at least one unpaid challan.
  final int affectedCount;

  final DateTime? oldest;

  /// Lorries that cannot be checked at all until chassis and engine exist.
  final int needIdentityCount;

  /// Lorries whose last check is past the 30-day cache window.
  final int staleCount;

  int get fleetSize => trucks.length;
  bool get allClear =>
      pendingCount == 0 && needIdentityCount == 0 && checkedCount > 0;
  int get checkedCount => trucks.where((t) => !t.neverChecked).length;
  bool get nothingChecked => checkedCount == 0;

  /// Worst first: most owed, then most challans. That is the order the owner
  /// would deal with them in.
  List<TruckChallans> get withPending {
    final list = trucks.where((t) => t.unpaid.isNotEmpty).toList();
    list.sort((a, b) {
      final byAmount = b.pendingAmount.compareTo(a.pendingAmount);
      return byAmount != 0
          ? byAmount
          : b.pendingCount.compareTo(a.pendingCount);
    });
    return list;
  }

  /// The unpaid groups under [sort]. `withPending` is the amount-first
  /// default this delegates to, kept so existing callers and its test are
  /// untouched.
  List<TruckChallans> withPendingSorted(ChallanSort sort) {
    final list = withPending;
    switch (sort) {
      case ChallanSort.amount:
        return list;
      case ChallanSort.lorry:
        return list..sort((a, b) => a.truckNo.compareTo(b.truckNo));
      case ChallanSort.oldest:
      case ChallanSort.newest:
        DateTime? edge(TruckChallans t) {
          DateTime? out;
          for (final c in t.unpaid) {
            final d = c.date;
            if (d == null) continue;
            if (out == null ||
                (sort == ChallanSort.oldest
                    ? d.isBefore(out)
                    : d.isAfter(out))) {
              out = d;
            }
          }
          return out;
        }

        return list..sort((a, b) {
          final da = edge(a), db = edge(b);
          // A lorry with no dated challan cannot be ordered by date, so it
          // sorts last rather than pretending to be the oldest.
          if (da == null && db == null) return 0;
          if (da == null) return 1;
          if (db == null) return -1;
          return sort == ChallanSort.oldest
              ? da.compareTo(db)
              : db.compareTo(da);
        });
    }
  }

  /// The paid rows under [sort]. `allPaid` is newest-first.
  List<(TruckChallans, Challan)> allPaidSorted(ChallanSort sort) {
    final list = allPaid;
    switch (sort) {
      case ChallanSort.newest:
        return list;
      case ChallanSort.lorry:
        return list..sort((a, b) => a.$1.truckNo.compareTo(b.$1.truckNo));
      case ChallanSort.amount:
        return list..sort((a, b) => b.$2.amount.compareTo(a.$2.amount));
      case ChallanSort.oldest:
        return list..sort((a, b) {
          final da = a.$2.date, db = b.$2.date;
          if (da == null && db == null) return 0;
          if (da == null) return 1;
          if (db == null) return -1;
          return da.compareTo(db);
        });
    }
  }

  List<(TruckChallans, Challan)> get allPaid {
    final out = <(TruckChallans, Challan)>[];
    for (final t in trucks) {
      for (final c in t.paid) {
        out.add((t, c));
      }
    }
    out.sort((a, b) {
      final da = a.$2.date, db = b.$2.date;
      if (da == null && db == null) return 0;
      if (da == null) return 1;
      if (db == null) return -1;
      return db.compareTo(da);
    });
    return out;
  }

  factory FleetChallanSummary.from(List<TruckChallans> trucks) {
    var total = Money.zero;
    var count = 0;
    var affected = 0;
    var needId = 0;
    var stale = 0;
    DateTime? oldest;

    for (final t in trucks) {
      if (t.needsIdentity) needId++;
      if (!t.neverChecked && t.isStale) stale++;

      final unpaid = t.unpaid;
      if (unpaid.isEmpty) continue;

      affected++;
      // Prefer the server's rollup; fall back to summing the rows when the
      // rollup is absent, which happens on records written before it existed.
      total += t.pendingAmount.isZero
          ? Money.sum(unpaid.map((c) => c.amount))
          : t.pendingAmount;
      count += t.pendingCount == 0 ? unpaid.length : t.pendingCount;

      for (final c in unpaid) {
        final d = c.date;
        if (d != null && (oldest == null || d.isBefore(oldest))) oldest = d;
      }
    }

    return FleetChallanSummary(
      trucks: trucks,
      totalPending: total,
      pendingCount: count,
      affectedCount: affected,
      oldest: oldest,
      needIdentityCount: needId,
      staleCount: stale,
    );
  }
}
