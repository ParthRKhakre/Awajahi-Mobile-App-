import '../../../core/money/money.dart';

/// Phase 3 — Home. Boards 09 and 10.
///
/// Every money figure on this screen arrives in **rupees**, not paise. That is
/// not a guess: `dashboardService` rounds `PartyPayment.amount` to whole
/// rupees and suffixes the key `_inr`, and `getReconciliation` sums
/// `Trip.amount` — which is the rupee field, sitting next to a separate
/// `amount_paise` column it does not use. [Money.from] takes rupees, so these
/// pass straight through it.

class FleetCount {
  const FleetCount({
    required this.total,
    required this.onTrip,
    required this.available,
  });

  final int total;
  final int onTrip;
  final int available;

  /// Lorries that are neither running nor free — in the workshop, sold,
  /// whatever. Shown nowhere, but it is why `onTrip + available` may not equal
  /// `total` and the screen must never imply that it does.
  int get other => (total - onTrip - available).clamp(0, total);

  static int _int(Object? v) => (v is num) ? v.toInt() : int.tryParse('$v') ?? 0;

  factory FleetCount.fromJson(Map<dynamic, dynamic>? j) => FleetCount(
        total: _int(j?['total']),
        onTrip: _int(j?['on_trip']),
        available: _int(j?['available']),
      );
}

class TripCount {
  const TripCount({
    required this.active,
    required this.inTransit,
    required this.completedThisMonth,
  });

  final int active;
  final int inTransit;
  final int completedThisMonth;

  factory TripCount.fromJson(Map<dynamic, dynamic>? j) => TripCount(
        active: FleetCount._int(j?['active']),
        inTransit: FleetCount._int(j?['in_transit']),
        completedThisMonth: FleetCount._int(j?['completed_this_month']),
      );
}

class DashboardSummary {
  const DashboardSummary({
    required this.fleet,
    required this.trips,
    required this.partyCount,
    required this.revenueThisMonth,
    required this.momGrowthPct,
  });

  final FleetCount fleet;
  final TripCount trips;
  final int partyCount;
  final Money revenueThisMonth;

  /// Null when last month was zero — a first month, or a quiet one. The server
  /// sends null rather than a division by zero, and the screen must show
  /// nothing at all rather than "0%", which would read as "flat" when the
  /// truth is "no comparison exists".
  final double? momGrowthPct;

  bool get isNewAccount => fleet.total == 0 && trips.active == 0;

  factory DashboardSummary.fromJson(Map<dynamic, dynamic> j) {
    final rev = j['revenue'];
    final revMap = rev is Map ? rev : const {};
    final growth = revMap['mom_growth_pct'];
    return DashboardSummary(
      fleet: FleetCount.fromJson(j['fleet'] is Map ? j['fleet'] as Map : null),
      trips: TripCount.fromJson(j['trips'] is Map ? j['trips'] as Map : null),
      partyCount: FleetCount._int(
          (j['parties'] is Map ? (j['parties'] as Map)['total'] : null)),
      revenueThisMonth: Money.from(revMap['current_month_inr']),
      momGrowthPct: growth is num ? growth.toDouble() : null,
    );
  }
}

/// `GET /dashboard/reconciliation`.
///
/// `pending_payable` is decoded nowhere on purpose. The backend sums
/// `SupplierAccount.amount`, which are payments already **made** — so the
/// figure climbs as you pay a supplier down. A wrong number on the Home
/// screen is worse than no number.
class Receivables {
  const Receivables({
    required this.total,
    required this.b0_30,
    required this.b31_60,
    required this.b61_90,
    required this.b91plus,
  });

  final Money total;
  final Money b0_30;
  final Money b31_60;
  final Money b61_90;
  final Money b91plus;

  Money get overdue => Money.fromPaise(
      b31_60.paise + b61_90.paise + b91plus.paise);

  /// Deliberately derived, not read from `b0_30`.
  ///
  /// `pending_receivable` counts every non-void invoice balance; the ageing
  /// buckets only count those with a balance above zero *and* an invoice date.
  /// So the buckets can sum to less than the total, and a meter drawn straight
  /// from them would not fill. Taking current as "everything that isn't
  /// overdue" makes the parts sum to the headline, which is the only version a
  /// reader can check with their eyes.
  Money get current => Money.fromPaise(
      (total.paise - overdue.paise).clamp(0, total.paise < 0 ? 0 : total.paise));

  bool get isEmpty => total.paise == 0;

  factory Receivables.fromJson(Map<dynamic, dynamic> j) {
    final age = j['ageing'] is Map ? j['ageing'] as Map : const {};
    return Receivables(
      total: Money.from(j['pending_receivable']),
      b0_30: Money.from(age['b0_30']),
      b31_60: Money.from(age['b31_60']),
      b61_90: Money.from(age['b61_90']),
      b91plus: Money.from(age['b91_plus']),
    );
  }
}

/// `GET /api/money-overview`.
class MoneyStrip {
  const MoneyStrip({
    required this.moneyIn,
    required this.moneyOut,
    this.exact = true,
  });

  final Money moneyIn;
  final Money moneyOut;

  /// True when the server returned `cash_in`. Against one that has not been
  /// upgraded, the figure counts settled freight twice — and Home has to say
  /// so, or the Money tab carries a caveat that Home silently contradicts.
  final bool exact;

  Money get net => Money.fromPaise(moneyIn.paise - moneyOut.paise);

  factory MoneyStrip.fromJson(Map<dynamic, dynamic> j) {
    // `cash_in` is money that actually arrived. `money_in` is the older field
    // and adds accrued freight revenue on top of the party payments that
    // settle it, so a paid trip is counted twice. Prefer the honest one; fall
    // back only for a server that predates the fix.
    final cash = j['cash_in'];
    return MoneyStrip(
      moneyIn: Money.from(cash ?? j['money_in']),
      moneyOut: Money.from(j['money_out']),
      exact: cash != null,
    );
  }
}

/// One row of `GET /dashboard/recent-activity`.
///
/// Today only `InvoiceService` writes these, in upper case — CREATED,
/// APPROVED, VOIDED, DELETED, PAID on entity INVOICE. Nothing records a trip
/// move or a diesel bill yet. So this decodes whatever turns up rather than
/// switching on a fixed list: matching is case-insensitive and anything
/// unrecognised still renders, with a neutral icon and the server's own
/// summary line.
enum ActivityKind { created, approved, paid, voided, deleted, other }

class ActivityItem {
  const ActivityItem({
    required this.id,
    required this.kind,
    required this.entity,
    required this.summary,
    required this.actorName,
    this.at,
  });

  final String id;
  final ActivityKind kind;

  /// Lower-cased for display: "invoice", "trip".
  final String entity;

  /// The server's human-readable line. Always preferred over anything
  /// reassembled here — it is the only field written by someone who knew what
  /// the event was.
  final String summary;

  final String actorName;
  final DateTime? at;

  bool get hasActor => actorName.isNotEmpty && actorName != 'Unknown';

  static ActivityKind _kind(String? raw) {
    switch ((raw ?? '').trim().toLowerCase()) {
      case 'created':
      case 'create':
        return ActivityKind.created;
      case 'approved':
      case 'approve':
        return ActivityKind.approved;
      case 'paid':
      case 'pay':
        return ActivityKind.paid;
      case 'voided':
      case 'void':
        return ActivityKind.voided;
      case 'deleted':
      case 'delete':
        return ActivityKind.deleted;
      default:
        return ActivityKind.other;
    }
  }

  factory ActivityItem.fromJson(Map<dynamic, dynamic> j) {
    final entity = (j['entity']?.toString() ?? '').trim().toLowerCase();
    final summary = j['summary']?.toString().trim() ?? '';
    final action = j['action']?.toString();
    return ActivityItem(
      id: j['id']?.toString() ?? j['_id']?.toString() ?? '',
      kind: _kind(action),
      entity: entity,
      // A row with no summary still has to say something. Falling back to
      // "Invoice created" beats an empty line in the feed.
      summary: summary.isNotEmpty
          ? summary
          : [
              if (entity.isNotEmpty) entity[0].toUpperCase() + entity.substring(1),
              (action ?? '').toLowerCase(),
            ].where((s) => s.isNotEmpty).join(' ').trim(),
      actorName: j['actor_name']?.toString().trim() ?? '',
      at: DateTime.tryParse(j['created_at']?.toString() ?? ''),
    );
  }
}

/// Everything Home draws, with each part independently nullable.
///
/// Four endpoints back this screen and they fail independently. One being down
/// must not blank the other three — a dashboard that shows three of four cards
/// is useful; one that shows an error page because the activity feed timed out
/// is not.
class HomeData {
  const HomeData({
    this.summary,
    this.receivables,
    this.money,
    this.activity,
  });

  final DashboardSummary? summary;
  final Receivables? receivables;
  final MoneyStrip? money;
  final List<ActivityItem>? activity;

  bool get isEmpty =>
      summary == null && receivables == null && money == null && activity == null;

  /// Keeps whatever the newer fetch managed to get, and holds on to the older
  /// value for anything it did not. Half a refresh is still a refresh.
  HomeData merge(HomeData other) => HomeData(
        summary: other.summary ?? summary,
        receivables: other.receivables ?? receivables,
        money: other.money ?? money,
        activity: other.activity ?? activity,
      );

  /// Decoded from the four raw payloads the repository caches. Each is decoded
  /// in isolation so one malformed section cannot take the other three with
  /// it — a cache written by an older build must still render what it can.
  factory HomeData.fromCache(Object? raw) {
    if (raw is! Map) return const HomeData();
    T? tryDecode<T>(T Function() f) {
      try {
        return f();
      } catch (_) {
        return null;
      }
    }

    final s = raw['summary'], r = raw['receivables'], m = raw['money'];
    final a = raw['activity'];
    return HomeData(
      summary: s is Map ? tryDecode(() => DashboardSummary.fromJson(s)) : null,
      receivables: r is Map ? tryDecode(() => Receivables.fromJson(r)) : null,
      money: m is Map ? tryDecode(() => MoneyStrip.fromJson(m)) : null,
      activity: a is List ? tryDecode(() => decodeActivity(a)) : null,
    );
  }
}

/// Rows with no usable content are dropped rather than drawn blank.
List<ActivityItem> decodeActivity(Object? data) {
  if (data is! List) return const [];
  final out = <ActivityItem>[];
  for (final item in data) {
    if (item is! Map) continue;
    final a = ActivityItem.fromJson(item);
    if (a.summary.isNotEmpty) out.add(a);
  }
  return out;
}
