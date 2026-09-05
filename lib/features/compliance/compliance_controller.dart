import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/error/api_error.dart';
import '../../core/db/database.dart';
import '../../core/refresh.dart';
import '../../core/time/ist.dart';
import '../fleet/fleet_repository.dart';
import 'models/compliance.dart';

/// F2-01 … F2-07.
///
/// Reads the same fleet cache the challan screens use, decoding the compliance
/// slice instead of the challan one. That is why this phase needs no new
/// endpoint and works offline from the first launch: the data was already on
/// the device.
class ComplianceState {
  const ComplianceState({
    this.fleet,
    this.fetchedAt,
    this.refreshing = false,
    this.error,
    this.offline = false,
    this.saving = const {},
  });

  final FleetCompliance? fleet;
  final DateTime? fetchedAt;
  final bool refreshing;

  /// Only surfaced when there is no cache to fall back on.
  final ApiError? error;
  final bool offline;

  /// Truck numbers with a write in flight.
  final Set<String> saving;

  bool get hasData => fleet != null;

  ComplianceState copyWith({
    FleetCompliance? fleet,
    DateTime? fetchedAt,
    bool? refreshing,
    ApiError? error,
    bool clearError = false,
    bool? offline,
    Set<String>? saving,
  }) => ComplianceState(
    fleet: fleet ?? this.fleet,
    fetchedAt: fetchedAt ?? this.fetchedAt,
    refreshing: refreshing ?? this.refreshing,
    error: clearError ? null : (error ?? this.error),
    offline: offline ?? this.offline,
    saving: saving ?? this.saving,
  );
}

final complianceControllerProvider =
    NotifierProvider<ComplianceController, ComplianceState>(
      ComplianceController.new,
    );

final truckComplianceProvider = Provider.family<TruckCompliance?, String>((
  ref,
  truckNo,
) {
  final fleet = ref.watch(complianceControllerProvider).fleet;
  if (fleet == null) return null;
  for (final t in fleet.trucks) {
    if (t.truckNo == truckNo) return t;
  }
  return null;
});

class ComplianceController extends Notifier<ComplianceState> {
  @override
  ComplianceState build() {
    listenForRevalidate(
      ref,
      ttl: AppDatabase.listTtl,
      fetchedAt: () => state.fetchedAt,
      refresh: () => refresh(background: true),
    );
    Future.microtask(load);
    return const ComplianceState();
  }

  FleetRepository get _fleet => ref.read(fleetRepositoryProvider);

  List<TruckCompliance> _decode(List<dynamic> raw) {
    final out = <TruckCompliance>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final t = TruckCompliance.fromTruckJson(item);
      if (t.truckNo.isNotEmpty) out.add(t);
    }
    return out;
  }

  /// Cache first, always — the screen renders before the network is asked.
  Future<void> load() async {
    final cached = await _fleet.readCache();
    if (cached != null) {
      state = state.copyWith(
        fleet: FleetCompliance.from(_decode(cached.raw)),
        fetchedAt: cached.fetchedAt,
        clearError: true,
      );
    }
    await refresh(background: cached != null);
  }

  Future<void> refresh({bool background = false}) async {
    state = state.copyWith(refreshing: true, clearError: background);
    try {
      final raw = await _fleet.fetch();
      state = state.copyWith(
        fleet: FleetCompliance.from(_decode(raw)),
        fetchedAt: DateTime.now().toUtc(),
        refreshing: false,
        offline: false,
        clearError: true,
      );
    } on ApiError catch (e) {
      state = state.copyWith(
        refreshing: false,
        offline: e.isTransport,
        error: state.hasData ? null : e,
        clearError: state.hasData,
      );
    }
  }

  /// F2-04 — type an expiry date in by hand.
  ///
  /// Optimistically marks the field MANUAL locally so the source badge flips
  /// immediately. The next RC sync will overwrite both the date and the
  /// source back to API — the UI warns about that before saving.
  Future<ApiError?> saveDate(
    String truckNo,
    ComplianceDoc doc,
    DateTime date,
  ) async {
    state = state.copyWith(saving: {...state.saving, truckNo});
    try {
      await _fleet.saveTruckData(truckNo, {
        doc.field: apiDate(date),
        'sources': {doc.field: 'MANUAL'},
      });
      await refresh(background: true);
      return null;
    } on ApiError catch (e) {
      return e;
    } finally {
      state = state.copyWith(saving: {...state.saving}..remove(truckNo));
    }
  }

  /// F2-06 / F2-07 — the owner's own reminders. Purely local fields on
  /// `Truck.data`; nothing on the server generates them and no provider call
  /// is involved.
  Future<ApiError?> saveReminders(
    String truckNo, {
    DateTime? emiDate,
    String? emiRepetition,
    int? emiCustomDays,
    DateTime? serviceDate,
    String? serviceRepetition,
    int? serviceCustomDays,
  }) async {
    state = state.copyWith(saving: {...state.saving, truckNo});
    try {
      await _fleet.saveTruckData(truckNo, {
        'next_emi_date': ?(emiDate == null ? null : apiDate(emiDate)),
        'next_emi_repetition': ?emiRepetition,
        'next_emi_custom_days': ?emiCustomDays,
        'next_service_date': ?(serviceDate == null
            ? null
            : apiDate(serviceDate)),
        'next_service_repetition': ?serviceRepetition,
        'next_service_custom_days': ?serviceCustomDays,
      });
      await refresh(background: true);
      return null;
    } on ApiError catch (e) {
      return e;
    } finally {
      state = state.copyWith(saving: {...state.saving}..remove(truckNo));
    }
  }
}
