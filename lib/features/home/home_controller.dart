import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/db/database.dart';
import '../../core/refresh.dart';
import '../../core/error/api_error.dart';
import '../../core/net/api_client.dart';
import '../../core/providers.dart';
import '../auth/auth_controller.dart';
import 'models/dashboard.dart';

/// Phase 3 — Home.
class HomeRepository {
  HomeRepository(this._api, this._db, this._tenantId);

  final ApiClient _api;
  final AppDatabase _db;
  final String _tenantId;

  static const cacheKey = 'home:dashboard';

  Future<({HomeData data, DateTime fetchedAt})?> readCache() async {
    final row = await _db.readCache(cacheKey, _tenantId);
    if (row == null) return null;
    return (data: HomeData.fromCache(row.data), fetchedAt: row.fetchedAt);
  }

  /// Fetches all four sections at once and returns whatever arrived.
  ///
  /// The four endpoints fail independently, so each is caught on its own: one
  /// being down must not blank the other three. `transportFailed` is true only
  /// when *every* call failed the same way, which is the honest definition of
  /// "the phone is offline" — a single 500 on the activity feed is not.
  Future<({HomeData data, bool transportFailed, ApiError? error})>
  fetch() async {
    final raw = <String, Object?>{};
    final errors = <ApiError>[];

    Future<T?> attempt<T>(String key, Future<T> Function() call) async {
      try {
        return await call();
      } on ApiError catch (e) {
        errors.add(e);
        return null;
      }
    }

    Future<Object?> get(String path, {Map<String, dynamic>? query}) async =>
        (await _api.get<Map<dynamic, dynamic>>(path, query: query))['data'];

    final results = await Future.wait([
      attempt('summary', () => get('/dashboard/summary')),
      attempt('receivables', () => get('/dashboard/reconciliation')),
      attempt('money', () => get('/money-overview')),
      attempt('activity', () => get('/dashboard/recent-activity')),
    ]);

    raw['summary'] = results[0];
    raw['receivables'] = results[1];
    raw['money'] = results[2];
    raw['activity'] = results[3];

    final everythingFailed = errors.length == 4;
    // Only cache a fetch that produced something. Writing an all-null bundle
    // over a good cache would turn one bad minute into a blank Home screen
    // that survives a restart.
    if (!everythingFailed) {
      await _db.writeCache(cacheKey, _tenantId, raw);
    }

    return (
      data: HomeData.fromCache(raw),
      transportFailed: everythingFailed && errors.every((e) => e.isTransport),
      error: everythingFailed ? errors.first : null,
    );
  }
}

final homeRepositoryProvider = Provider<HomeRepository>((ref) {
  return HomeRepository(
    ref.watch(apiClientProvider),
    ref.watch(databaseProvider),
    ref.watch(tenantIdProvider),
  );
});

class HomeState {
  const HomeState({
    this.data = const HomeData(),
    this.fetchedAt,
    this.refreshing = false,
    this.error,
    this.offline = false,
  });

  final HomeData data;
  final DateTime? fetchedAt;
  final bool refreshing;
  final ApiError? error;
  final bool offline;

  bool get hasData => !data.isEmpty;

  HomeState copyWith({
    HomeData? data,
    DateTime? fetchedAt,
    bool? refreshing,
    ApiError? error,
    bool clearError = false,
    bool? offline,
  }) => HomeState(
    data: data ?? this.data,
    fetchedAt: fetchedAt ?? this.fetchedAt,
    refreshing: refreshing ?? this.refreshing,
    error: clearError ? null : (error ?? this.error),
    offline: offline ?? this.offline,
  );
}

final homeControllerProvider = NotifierProvider<HomeController, HomeState>(
  HomeController.new,
);

class HomeController extends Notifier<HomeState> {
  @override
  HomeState build() {
    listenForRevalidate(
      ref,
      ttl: AppDatabase.dashboardTtl,
      fetchedAt: () => state.fetchedAt,
      refresh: () => refresh(background: true),
    );
    Future.microtask(load);
    return const HomeState();
  }

  HomeRepository get _repo => ref.read(homeRepositoryProvider);

  Future<void> load() async {
    final cached = await _repo.readCache();
    if (cached != null) {
      state = state.copyWith(
        data: cached.data,
        fetchedAt: cached.fetchedAt,
        clearError: true,
      );
    }
    await refresh(background: cached != null);
  }

  Future<void> refresh({bool background = false}) async {
    state = state.copyWith(refreshing: true, clearError: background);
    final result = await _repo.fetch();

    if (result.error != null) {
      // Every section failed. Keep whatever is on screen and say so.
      state = state.copyWith(
        refreshing: false,
        offline: result.transportFailed,
        error: state.hasData ? null : result.error,
        clearError: state.hasData,
      );
      return;
    }

    state = state.copyWith(
      // merge, not replace: a section that failed this time keeps the value it
      // had rather than vanishing off the screen.
      data: state.data.merge(result.data),
      fetchedAt: DateTime.now().toUtc(),
      refreshing: false,
      offline: false,
      clearError: true,
    );
  }
}
