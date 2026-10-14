import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/db/database.dart';
import '../../core/net/api_client.dart';
import '../../core/providers.dart';
import '../auth/auth_controller.dart';

/// The fleet, fetched once and decoded many ways.
///
/// `GET /api/trucks?excludeMarket=true` returns each lorry with a `data` block
/// carrying *everything* — challans, six compliance dates, the API/MANUAL
/// source map, blacklist status, EMI and service reminders. Challan and
/// Compliance are two readings of the same payload, not two features with two
/// endpoints.
///
/// So the fetch and the cache live here, and each feature decodes the slice it
/// cares about. One network call, one cache row, and the two screens can never
/// disagree about what a lorry looks like.
class FleetRepository {
  FleetRepository(this._api, this._db, this._tenantId);

  final ApiClient _api;
  final AppDatabase _db;
  final String _tenantId;

  static const cacheKey = 'fleet:trucks';

  /// Exposed so features that queue writes can scope their outbox rows.
  String get tenantId => _tenantId;

  /// The last successful read, however old. Never withheld for being stale —
  /// this is what renders in a dead zone.
  Future<({List<dynamic> raw, DateTime fetchedAt})?> readCache() async {
    final row = await _db.readCache(cacheKey, _tenantId);
    if (row == null) return null;
    final data = row.data;
    return (raw: data is List ? data : const [], fetchedAt: row.fetchedAt);
  }

  /// Market-hired lorries are excluded: they are not yours to hold compliance
  /// or challans against — the supplier owns both.
  Future<List<dynamic>> fetch() async {
    final res = await _api.get<Map<dynamic, dynamic>>(
      '/trucks',
      query: {'excludeMarket': 'true'},
    );
    final data = res['data'];
    final list = data is List ? data : const [];
    await _db.writeCache(cacheKey, _tenantId, list);
    return list;
  }

  Future<void> evict() => _db.evictCache(cacheKey, _tenantId);

  /// Reads the cache, hands it to [mutate] for in-place edits, writes it back.
  ///
  /// Used for optimistic updates — a queued challan payment, a typed-in expiry
  /// date — so a screen reflects the change before the network hears about it.
  Future<void> mutateCache(void Function(List<dynamic> raw) mutate) async {
    final row = await _db.readCache(cacheKey, _tenantId);
    final data = row?.data;
    if (data is! List) return;
    mutate(data);
    await _db.writeCache(cacheKey, _tenantId, data);
  }

  /// Finds one lorry's raw map in a decoded payload.
  static Map<dynamic, dynamic>? findTruck(List<dynamic> raw, String truckNo) {
    for (final t in raw) {
      if (t is Map && t['truck_no']?.toString() == truckNo) return t;
    }
    return null;
  }

  /// `PUT /api/trucks/:truckNo` — note the verb. The route is
  /// `router.route('/:truckNo').put(...)`, not the PATCH the feature pipeline
  /// lists.
  ///
  /// Sends the patch as dotted paths (`data.rc_expiry_date`,
  /// `data.sources.rc_expiry_date`), the way the web's compliance page does.
  ///
  /// The route hands the body straight to `findOneAndUpdate`, and Mongoose
  /// casts `{ data: {...} }` to `$set: { data: <whole subdocument> }` with
  /// every field not mentioned reset to its default. Sent that way, saving one
  /// expiry date wiped the lorry's challans, its other five dates, its
  /// blacklist status and its reminders. Dotted paths set only what is named.
  Future<void> saveTruckData(
    String truckNo,
    Map<String, dynamic> dataPatch,
  ) async {
    await _api.put<dynamic>(
      '/trucks/${Uri.encodeComponent(truckNo)}',
      body: dottedPaths(dataPatch, prefix: 'data'),
    );
    await evict();
  }

  /// `{a: 1, b: {c: 2}}` under `data` → `{data.a: 1, data.b.c: 2}`. Nested
  /// maps are flattened all the way down; lists and nulls are values.
  static Map<String, dynamic> dottedPaths(
    Map<String, dynamic> patch, {
    required String prefix,
  }) {
    final out = <String, dynamic>{};
    void walk(String path, Object? value) {
      if (value is Map && value.isNotEmpty) {
        value.forEach((k, v) => walk('$path.$k', v));
      } else {
        out[path] = value;
      }
    }

    patch.forEach((k, v) => walk('$prefix.$k', v));
    return out;
  }
}

final fleetRepositoryProvider = Provider<FleetRepository>((ref) {
  return FleetRepository(
    ref.watch(apiClientProvider),
    ref.watch(databaseProvider),
    ref.watch(tenantIdProvider),
  );
});
