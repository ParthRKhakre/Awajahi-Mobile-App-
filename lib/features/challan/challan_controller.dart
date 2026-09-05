import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/db/database.dart';
import '../../core/refresh.dart';
import '../fleet/fleet_repository.dart';
import '../../core/error/api_error.dart';
import '../../core/outbox/outbox.dart';
import '../../core/providers.dart';
import 'challan_repository.dart';
import 'models/challan.dart';

class ChallanState {
  const ChallanState({
    this.summary,
    this.fetchedAt,
    this.refreshing = false,
    this.error,
    this.offline = false,
    this.syncing = const {},
  });

  final FleetChallanSummary? summary;

  /// When the data on screen was actually read from the server. Drives the
  /// "updated 4 hours ago" chip — never hidden, even when fresh.
  final DateTime? fetchedAt;

  final bool refreshing;

  /// Only ever surfaced when [summary] is null. With a cache in hand, a failed
  /// refresh is a staleness note, not an error screen.
  final ApiError? error;

  final bool offline;

  /// Truck numbers with a provider call in flight.
  final Set<String> syncing;

  bool get hasData => summary != null;

  ChallanState copyWith({
    FleetChallanSummary? summary,
    DateTime? fetchedAt,
    bool? refreshing,
    ApiError? error,
    bool clearError = false,
    bool? offline,
    Set<String>? syncing,
  }) => ChallanState(
    summary: summary ?? this.summary,
    fetchedAt: fetchedAt ?? this.fetchedAt,
    refreshing: refreshing ?? this.refreshing,
    error: clearError ? null : (error ?? this.error),
    offline: offline ?? this.offline,
    syncing: syncing ?? this.syncing,
  );
}

final challanRepositoryProvider = Provider<ChallanRepository>((ref) {
  return ChallanRepository(
    ref.watch(apiClientProvider),
    ref.watch(fleetRepositoryProvider),
  );
});

final challanControllerProvider =
    NotifierProvider<ChallanController, ChallanState>(ChallanController.new);

/// One lorry out of the loaded fleet, by registration number.
final truckChallansProvider = Provider.family<TruckChallans?, String>((
  ref,
  no,
) {
  final s = ref.watch(challanControllerProvider).summary;
  if (s == null) return null;
  for (final t in s.trucks) {
    if (t.truckNo == no) return t;
  }
  return null;
});

class ChallanController extends Notifier<ChallanState> {
  @override
  ChallanState build() {
    listenForRevalidate(
      ref,
      ttl: AppDatabase.listTtl,
      fetchedAt: () => state.fetchedAt,
      refresh: () => refresh(background: true),
    );
    Future.microtask(load);
    return const ChallanState();
  }

  ChallanRepository get _repo => ref.read(challanRepositoryProvider);

  /// F1-11 — cache first, always. The screen renders from the last successful
  /// read before the network is even asked, so a dead zone shows real numbers
  /// instead of a spinner.
  Future<void> load() async {
    final cached = await _repo.readCache();
    if (cached != null) {
      state = state.copyWith(
        summary: FleetChallanSummary.from(cached.trucks),
        fetchedAt: cached.fetchedAt,
        clearError: true,
      );
    }
    await refresh(background: cached != null);
  }

  Future<void> refresh({bool background = false}) async {
    state = state.copyWith(refreshing: true, clearError: background);
    try {
      final trucks = await _repo.fetch();
      state = state.copyWith(
        summary: FleetChallanSummary.from(trucks),
        fetchedAt: DateTime.now().toUtc(),
        refreshing: false,
        offline: false,
        clearError: true,
      );
    } on ApiError catch (e) {
      state = state.copyWith(
        refreshing: false,
        offline: e.isTransport,
        // With cached data on screen, a failed refresh is not an error state.
        error: state.hasData ? null : e,
        clearError: state.hasData,
      );
    }
  }

  /// F1-05 / F1-08. [force] spends a paid lookup and is rate-limited to once
  /// per lorry per 24 hours server-side — never pass it without confirming.
  Future<ApiError?> syncTruck(String truckNo, {bool force = false}) async {
    if (state.syncing.contains(truckNo)) return null;
    state = state.copyWith(syncing: {...state.syncing, truckNo});
    try {
      await _repo.syncTruck(truckNo, force: force);
      await refresh(background: true);
      return null;
    } on ApiError catch (e) {
      return e;
    } finally {
      state = state.copyWith(syncing: {...state.syncing}..remove(truckNo));
    }
  }

  /// F1-08 bulk — only the lorries that are actually out of date.
  ///
  /// Serial, never parallel: each call may spend money, and a burst is how a
  /// fleet owner discovers an API bill. Stops at the first transport failure
  /// rather than grinding through twelve guaranteed-failing calls offline.
  Future<({int done, ApiError? error})> syncStale() async {
    final s = state.summary;
    if (s == null) return (done: 0, error: null);

    final due = s.trucks
        .where((t) => !t.needsIdentity && (t.neverChecked || t.isStale))
        .toList();

    var done = 0;
    for (final t in due) {
      final err = await syncTruck(t.truckNo);
      if (err != null) {
        if (err.isTransport) return (done: done, error: err);
        continue; // one lorry failing should not abandon the rest
      }
      done++;
    }
    return (done: done, error: null);
  }

  /// F1-14. Queues the payment and reloads from the optimistically-updated
  /// cache, so the fleet total drops immediately whether or not there is a
  /// connection. Nothing here awaits the network.
  Future<ApiError?> payChallan({
    required String truckNo,
    required Challan challan,
    required String paymentMode,
    required DateTime paidOn,
    String? notes,
  }) async {
    try {
      await _repo.enqueuePayment(
        ref.read(outboxProvider),
        truckNo: truckNo,
        challan: challan,
        paymentMode: paymentMode,
        paidOn: paidOn,
        notes: notes,
      );
      final cached = await _repo.readCache();
      if (cached != null) {
        state = state.copyWith(
          summary: FleetChallanSummary.from(cached.trucks),
        );
      }
      return null;
    } on ApiError catch (e) {
      return e;
    }
  }

  Future<ApiError?> rcSync(String truckNo) async {
    state = state.copyWith(syncing: {...state.syncing, truckNo});
    try {
      await _repo.rcSync(truckNo);
      await refresh(background: true);
      return null;
    } on ApiError catch (e) {
      return e;
    } finally {
      state = state.copyWith(syncing: {...state.syncing}..remove(truckNo));
    }
  }

  Future<ApiError?> saveIdentity(
    String truckNo, {
    required String chassis,
    required String engine,
  }) async {
    try {
      await _repo.saveIdentity(truckNo, chassis: chassis, engine: engine);
      await refresh(background: true);
      return null;
    } on ApiError catch (e) {
      return e;
    }
  }
}

/// Kept out of the controller so a cache wipe on logout does not need the
/// controller to be alive.
Future<void> clearChallanCache(AppDatabase db, String tenantId) =>
    db.evictCache(FleetRepository.cacheKey, tenantId);
