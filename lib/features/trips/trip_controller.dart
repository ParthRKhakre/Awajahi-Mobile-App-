import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/db/database.dart';
import '../../core/error/api_error.dart';
import '../../core/net/api_client.dart';
import '../../core/providers.dart';
import '../auth/auth_controller.dart';
import 'models/trip.dart';

/// F4-01 … F4-10.
class TripRepository {
  TripRepository(this._api, this._db, this._tenantId);

  final ApiClient _api;
  final AppDatabase _db;
  final String _tenantId;

  /// Only the first page of the unfiltered list is cached. A trip list is
  /// long and mostly historical; what an owner needs with no signal is the
  /// top of it, not all of it.
  static const cacheKey = 'trips:first-page';

  Future<({TripPage page, DateTime fetchedAt})?> readCache() async {
    final row = await _db.readCache(cacheKey, _tenantId);
    if (row == null) return null;
    return (page: TripPage.fromJson(row.data), fetchedAt: row.fetchedAt);
  }

  /// `GET /trips?page&limit&status&search`.
  ///
  /// This is the one list the backend paginates properly, which is what makes
  /// infinite scroll safe here and unsafe on parties, trucks or documents.
  Future<TripPage> fetch({
    required int page,
    TripFilter filter = TripFilter.active,
    String search = '',
    int limit = 20,
  }) async {
    final res = await _api.get<Map<dynamic, dynamic>>('/trips', query: {
      'page': page,
      'limit': limit,
      if (filter.wire != null) 'status': filter.wire,
      if (search.trim().isNotEmpty) 'search': search.trim(),
    });
    final data = res['data'];

    // Cache only the plain first page. Caching a filtered or searched page
    // under the same key would show someone a filtered list on next cold
    // start with no indication that it was ever filtered.
    if (page == 1 && filter == TripFilter.active && search.trim().isEmpty) {
      await _db.writeCache(cacheKey, _tenantId, data);
    }
    return TripPage.fromJson(data);
  }

  Future<Trip?> fetchOne(String id) async {
    final res =
        await _api.get<Map<dynamic, dynamic>>('/trips/${Uri.encodeComponent(id)}');
    final data = res['data'];
    if (data is! Map) return null;
    // getTrip returns the trip either bare or under a `trip` key depending on
    // the path taken; read the value, not the shape.
    final t = data['trip'] is Map ? data['trip'] as Map : data;
    return Trip.fromJson(t);
  }

  /// F4-07 — `PATCH /trips/:id/status`.
  ///
  /// Strictly forward, exactly one step, and irreversible through this path.
  /// The server owns that rule; the app sends the rung it believes comes next
  /// and lets the server refuse if it disagrees.
  Future<void> advance(String id, TripStatus to, {required String idempotencyKey}) {
    return _api.patch<dynamic>(
      '/trips/${Uri.encodeComponent(id)}/status',
      body: {'status': to.wire},
      idempotencyKey: idempotencyKey,
    );
  }
}

final tripRepositoryProvider = Provider<TripRepository>((ref) {
  return TripRepository(
    ref.watch(apiClientProvider),
    ref.watch(databaseProvider),
    ref.watch(tenantIdProvider),
  );
});

class TripListState {
  const TripListState({
    this.trips = const [],
    this.total = 0,
    this.filter = TripFilter.active,
    this.search = '',
    this.loading = false,
    this.loadingMore = false,
    this.error,
    this.offline = false,
    this.fetchedAt,
    this.hasMore = false,
  });

  final List<Trip> trips;
  final int total;
  final TripFilter filter;
  final String search;
  final bool loading;
  final bool loadingMore;
  final ApiError? error;
  final bool offline;
  final DateTime? fetchedAt;
  final bool hasMore;

  bool get hasData => trips.isNotEmpty;
  bool get isFiltered => filter != TripFilter.active || search.trim().isNotEmpty;

  TripListState copyWith({
    List<Trip>? trips,
    int? total,
    TripFilter? filter,
    String? search,
    bool? loading,
    bool? loadingMore,
    ApiError? error,
    bool clearError = false,
    bool? offline,
    DateTime? fetchedAt,
    bool? hasMore,
  }) =>
      TripListState(
        trips: trips ?? this.trips,
        total: total ?? this.total,
        filter: filter ?? this.filter,
        search: search ?? this.search,
        loading: loading ?? this.loading,
        loadingMore: loadingMore ?? this.loadingMore,
        error: clearError ? null : (error ?? this.error),
        offline: offline ?? this.offline,
        fetchedAt: fetchedAt ?? this.fetchedAt,
        hasMore: hasMore ?? this.hasMore,
      );
}

final tripListProvider =
    NotifierProvider<TripListController, TripListState>(TripListController.new);

class TripListController extends Notifier<TripListState> {
  int _page = 1;

  /// Guards against a stale page landing after the filter changed under it.
  int _generation = 0;

  @override
  TripListState build() {
    Future.microtask(load);
    return const TripListState(loading: true);
  }

  TripRepository get _repo => ref.read(tripRepositoryProvider);

  Future<void> load() async {
    final cached = await _repo.readCache();
    if (cached != null && cached.page.trips.isNotEmpty) {
      state = state.copyWith(
        trips: cached.page.trips,
        total: cached.page.total,
        fetchedAt: cached.fetchedAt,
        loading: false,
        hasMore: cached.page.hasMoreAfter(cached.page.trips.length),
        clearError: true,
      );
    }
    await refresh(background: cached != null);
  }

  Future<void> refresh({bool background = false}) async {
    final gen = ++_generation;
    _page = 1;
    state = state.copyWith(
      loading: !background && !state.hasData,
      clearError: background,
    );

    try {
      final page = await _repo.fetch(
        page: 1,
        filter: state.filter,
        search: state.search,
      );
      if (gen != _generation) return;
      state = state.copyWith(
        trips: page.trips,
        total: page.total,
        loading: false,
        offline: false,
        fetchedAt: DateTime.now().toUtc(),
        hasMore: page.hasMoreAfter(page.trips.length),
        clearError: true,
      );
    } on ApiError catch (e) {
      if (gen != _generation) return;
      state = state.copyWith(
        loading: false,
        offline: e.isTransport,
        error: state.hasData ? null : e,
        clearError: state.hasData,
      );
    }
  }

  /// F4-03 — infinite scroll. Safe here and nowhere else in this app.
  Future<void> loadMore() async {
    if (state.loadingMore || !state.hasMore || state.loading) return;
    final gen = _generation;
    state = state.copyWith(loadingMore: true);

    try {
      final next = await _repo.fetch(
        page: _page + 1,
        filter: state.filter,
        search: state.search,
      );
      if (gen != _generation) return;
      _page += 1;

      // De-duplicate by id. A row inserted server-side between two page
      // fetches shifts everything down, and the same trip arrives twice.
      final seen = {for (final t in state.trips) t.id};
      final merged = [
        ...state.trips,
        ...next.trips.where((t) => seen.add(t.id)),
      ];
      state = state.copyWith(
        trips: merged,
        total: next.total,
        loadingMore: false,
        hasMore: next.hasMoreAfter(merged.length),
        offline: false,
      );
    } on ApiError catch (e) {
      if (gen != _generation) return;
      // A failed page is not a failed list. Stop paging, keep what is shown.
      state = state.copyWith(
        loadingMore: false,
        hasMore: false,
        offline: e.isTransport,
      );
    }
  }

  void setFilter(TripFilter f) {
    if (f == state.filter) return;
    state = state.copyWith(filter: f, trips: const [], hasMore: false);
    refresh();
  }

  void setSearch(String q) {
    if (q == state.search) return;
    state = state.copyWith(search: q, trips: const [], hasMore: false);
    refresh();
  }

  /// Replaces one row in place after its status moves, so the list does not
  /// have to be refetched to look right.
  void patch(Trip updated) {
    state = state.copyWith(trips: [
      for (final t in state.trips) t.id == updated.id ? updated : t,
    ]);
  }
}

/// A single trip, read from the list when it is already there so opening a
/// row is instant, then refreshed in the background.
final tripByIdProvider = Provider.family<Trip?, String>((ref, id) {
  for (final t in ref.watch(tripListProvider).trips) {
    if (t.id == id) return t;
  }
  return null;
});
