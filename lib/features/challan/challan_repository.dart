import '../../core/db/database.dart';
import '../../core/error/api_error.dart';
import '../../core/net/api_client.dart';
import '../../core/outbox/outbox.dart';
import '../../core/time/ist.dart';
import 'models/challan.dart';

/// F1-01 … F1-08.
///
/// Challans are not their own collection. They are a cached block hanging off
/// each `Truck.data`, refreshed by a paid provider call. So the read path is
/// the truck list, and "syncing" means asking the server to go spend a lookup.
class ChallanRepository {
  ChallanRepository(this._api, this._db, this._tenantId);

  final ApiClient _api;
  final AppDatabase _db;
  final String _tenantId;

  static const cacheKey = 'challans:fleet';

  /// The last successful fleet read, however old. F1-11: this is what renders
  /// when there is no connection, and it is never withheld for being stale.
  Future<({List<TruckChallans> trucks, DateTime fetchedAt})?> readCache() async {
    final row = await _db.readCache(cacheKey, _tenantId);
    if (row == null) return null;
    return (trucks: decode(row.data), fetchedAt: row.fetchedAt);
  }

  /// `GET /api/trucks?excludeMarket=true` → `{success, count, data}`.
  ///
  /// Market-hired lorries are excluded because they are not yours to have
  /// challans against — the supplier owns the compliance.
  Future<List<TruckChallans>> fetch() async {
    final res = await _api.get<Map<dynamic, dynamic>>(
      '/trucks',
      query: {'excludeMarket': 'true'},
    );
    final data = res['data'];
    await _db.writeCache(cacheKey, _tenantId, data);
    return decode(data);
  }

  List<TruckChallans> decode(Object? data) {
    if (data is! List) return const [];
    final out = <TruckChallans>[];
    for (final item in data) {
      if (item is! Map) continue;
      final t = TruckChallans.fromTruckJson(item);
      if (t.truckNo.isNotEmpty) out.add(t);
    }
    out.sort((a, b) => a.truckNo.compareTo(b.truckNo));
    return out;
  }

  /// F1-05 / F1-08 — ask the server to re-check one lorry.
  ///
  /// Without [force] this respects the 30-day cache and a fresh result costs
  /// nothing. With it, the server bypasses the cache but enforces a 24-hour
  /// per-lorry cooldown, and the call **spends a paid lookup** — so the UI
  /// confirms before ever passing `force: true`.
  Future<void> syncTruck(String truckNo, {bool force = false}) async {
    await _api.get<dynamic>(
      '/compliance/challan/${Uri.encodeComponent(truckNo)}',
      query: force ? {'force': 'true'} : null,
    );
    await _db.evictCache(cacheKey, _tenantId);
  }

  /// F1-07 — a full RC sync. Fills chassis and engine plus all six expiry
  /// dates, and always costs a paid lookup. Counts against the per-truck
  /// `api_check_count` cap of 5, unlike the challan call.
  Future<void> rcSync(String truckNo) async {
    await _api.post<dynamic>(
      '/compliance/sync/${Uri.encodeComponent(truckNo)}',
    );
    await _db.evictCache(cacheKey, _tenantId);
  }

  /// F1-06 — type chassis and engine in by hand.
  ///
  /// Note the verb: the route is `router.route('/:truckNo').put(...)`, so this
  /// is **PUT**, not the PATCH the feature pipeline lists.
  ///
  /// Deliberately not routed through the outbox. Everything the user does next
  /// — checking challans for this lorry — needs a connection anyway, so
  /// queueing it silently would leave them tapping a button that cannot work.
  /// An honest error is more useful here than an optimistic one.
  Future<void> saveIdentity(
    String truckNo, {
    required String chassis,
    required String engine,
  }) async {
    await _api.put<dynamic>(
      '/trucks/${Uri.encodeComponent(truckNo)}',
      body: {
        'data': {'chassis': chassis.trim(), 'engine': engine.trim()},
      },
    );
    await _db.evictCache(cacheKey, _tenantId);
  }

  /// F1-14 — mark a challan paid and book the matching truck expense.
  ///
  /// Goes through the outbox rather than straight to the network: this is a
  /// capture action, and the owner is usually standing next to the lorry with
  /// no signal when they do it.
  ///
  /// The server does both halves in one transaction
  /// (`POST /compliance/challan/:truckNo/pay`, BE-04). Doing it as two calls
  /// from here would leave a challan marked paid with no expense against it
  /// the first time the connection drops.
  Future<void> enqueuePayment(
    Outbox outbox, {
    required String truckNo,
    required Challan challan,
    required String paymentMode,
    required DateTime paidOn,
    String? notes,
  }) async {
    final number = challan.number;
    if (number == null) {
      throw ApiError(
        code: ApiErrorCode.unknown,
        message: "This challan has no number on record, so it can't be logged.",
      );
    }

    await outbox.enqueue(
      tenantId: _tenantId,
      method: 'POST',
      path: '/compliance/challan/${Uri.encodeComponent(truckNo)}/pay',
      body: {
        'challan_number': number,
        'payment_mode': paymentMode,
        // apiDate, never toIso8601String — a challan paid at 1am IST belongs
        // to that day, not the one before.
        'paid_on': apiDate(paidOn),
        if (notes != null && notes.trim().isNotEmpty) 'notes': notes.trim(),
      },
      label: 'Challan $number · ${challan.amount.format()}',
    );

    await _applyLocalPayment(truckNo, number, paidOn);
  }

  /// Optimistic local mirror of what BE-04 will do server-side, so the fleet
  /// total drops the moment the user taps rather than whenever signal returns.
  ///
  /// Mutates the cached raw payload the same way the server mutates the truck
  /// document, including recomputing the rollups off the same `status ==
  /// 'Unpaid'` predicate. The next successful fetch overwrites all of it.
  Future<void> _applyLocalPayment(
    String truckNo,
    String challanNumber,
    DateTime paidOn,
  ) async {
    final row = await _db.readCache(cacheKey, _tenantId);
    final data = row?.data;
    if (data is! List) return;

    final wanted = challanNumber.trim();

    for (final truck in data) {
      if (truck is! Map) continue;
      if (truck['truck_no']?.toString() != truckNo) continue;

      final block = truck['data'];
      if (block is! Map) continue;
      final challans = block['challans'];
      if (challans is! List) continue;

      for (final c in challans) {
        if (c is! Map) continue;
        if (c['challan_number']?.toString().trim() != wanted) continue;
        c['status'] = 'Paid';
        c['paid_on'] = paidOn.toUtc().toIso8601String();
        c['paid_via'] = 'awajahi';
      }

      final rollups = recomputeRollups(challans);
      block['challan_has_pending'] = rollups.hasPending;
      block['challan_pending_count'] = rollups.pendingCount;
      block['challan_total_pending_amount'] = rollups.totalPending;
    }

    await _db.writeCache(cacheKey, _tenantId, data);
  }

  /// True when the failure means "no connection" rather than "the server said
  /// no" — the caller keeps showing cached data instead of an error state.
  static bool isOffline(Object e) =>
      e is ApiError && e.isTransport;
}
