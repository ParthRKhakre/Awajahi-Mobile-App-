import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/db/database.dart';
import '../../core/refresh.dart';
import '../../core/error/api_error.dart';
import '../../core/net/api_client.dart';
import '../../core/providers.dart';
import '../auth/auth_controller.dart';
import 'models/bilty.dart';
import 'models/ewb_reading.dart';
import 'models/saved_trip_draft.dart';
import 'models/trip.dart';
import 'models/trip_draft.dart';
import 'models/trip_ledger.dart';
import 'models/trip_template.dart';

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
    final res = await _api.get<Map<dynamic, dynamic>>(
      '/trips',
      query: {
        'page': page,
        'limit': limit,
        if (filter.wire != null) 'status': filter.wire,
        if (search.trim().isNotEmpty) 'search': search.trim(),
      },
    );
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
    final res = await _api.get<Map<dynamic, dynamic>>(
      '/trips/${Uri.encodeComponent(id)}',
    );
    final data = res['data'];
    if (data is! Map) return null;
    // getTrip returns the trip either bare or under a `trip` key depending on
    // the path taken; read the value, not the shape.
    final t = data['trip'] is Map ? data['trip'] as Map : data;
    return Trip.fromJson(t);
  }

  /// F4-06 — the three ledgers behind the detail tabs.
  ///
  /// Each is a bare array under `data`, newest first, and each is gated on a
  /// different permission: charges on `trips:read`, payments on
  /// `party_payments:read`, expenses on `expenses:read`. A role can hold one
  /// and not another, so they are fetched independently and a 403 on one must
  /// not blank the others.
  Future<Object?> _ledger(String id, String path) async {
    final res = await _api.get<Map<dynamic, dynamic>>(
      '/trips/${Uri.encodeComponent(id)}/$path',
    );
    return res['data'];
  }

  Future<List<LedgerEntry>> charges(String id) async =>
      TripCharges.decode(await _ledger(id, 'charges'));

  Future<List<LedgerEntry>> payments(String id) async =>
      TripPayments.decode(await _ledger(id, 'payments'));

  Future<List<LedgerEntry>> expenses(String id) async =>
      TripExpenses.decode(await _ledger(id, 'expenses'));

  Future<List<LedgerEntry>> hirePayments(String id) async =>
      TripHirePayments.decode(await _ledger(id, 'supplier-payments'));

  /// `GET /trips/:id/pnl`, gated on `trips:read` only. Callers hide it from a
  /// role that cannot see money; the server does not.
  Future<TripProfit?> profit(String id) async =>
      TripProfit.fromJson(await _ledger(id, 'pnl'));

  /// `POST /trips/:id/ewb` — file the e-way bill on the trip. The server
  /// stores it as a document and, for a PDF, reads the number and validity
  /// off it. A photo is filed but usually yields no number, so the caller
  /// offers to type it.
  ///
  /// Returns the trip as the server left it. The model reads the number and
  /// validity the same way whatever shape the route comes back in.
  Future<Trip?> uploadEwb(
    String id,
    File file, {
    required String mimeType,
    required String idempotencyKey,
  }) async {
    final res = await _api.postMultipart<Map<dynamic, dynamic>>(
      '/trips/${Uri.encodeComponent(id)}/ewb',
      file: file,
      fileField: 'file',
      fields: const {},
      contentType: mimeType,
      idempotencyKey: idempotencyKey,
      // A PDF goes through an LLM to find the number; the default 25 s is
      // not enough on a slow line.
      receiveTimeout: const Duration(seconds: 90),
    );
    final data = res['data'];
    final t = data is Map ? data['trip'] : null;
    return t is Map ? Trip.fromJson(t) : null;
  }

  /// F-142. `POST /tools/ocr/ewb` — the AI reads the number and validity off
  /// an e-way bill photo or PDF. Stateless on the server: nothing is filed.
  /// Needs only a login (no RBAC gate), and costs one AI call per paper.
  ///
  /// [EwbReading.nothing] when the AI found nothing or failed — the server
  /// answers its own failures as `{confidence: 0, error}` rather than an
  /// error status, and a reading is never worth stopping the form for.
  Future<EwbReading> readEwb(File file, {required String mimeType}) async {
    final res = await _api.postMultipart<Map<dynamic, dynamic>>(
      '/tools/ocr/ewb',
      file: file,
      fileField: 'file',
      fields: const {},
      contentType: mimeType,
      receiveTimeout: const Duration(seconds: 90),
    );
    return EwbReading.fromJson(res['data']);
  }

  /// `PATCH /trips/:id` with only the e-way bill fields. updateTrip copies
  /// just the keys it is given, so nothing else on the trip is touched.
  Future<void> setEwb(
    String id, {
    required String number,
    DateTime? validUntil,
    required String idempotencyKey,
  }) => _api.patch<dynamic>(
    '/trips/${Uri.encodeComponent(id)}',
    body: {
      'eway_bill_number': number,
      'ewb_validity_date': validUntil?.toUtc().toIso8601String(),
    },
    idempotencyKey: idempotencyKey,
  );

  /// `GET /trips/bilties` — every LR and bilty paper, newest first. One
  /// unpaginated call: the server builds the whole list in memory.
  Future<List<Bilty>> bilties() async {
    final res = await _api.get<Map<dynamic, dynamic>>('/trips/bilties');
    return Bilty.decodeAll(res['data']);
  }

  /// `DELETE /trips/bilties/:id`. For a filed paper it deletes the document
  /// and clears the LR on its trip; for a typed LR it clears the LR. The trip
  /// itself is never deleted.
  Future<void> deleteBilty(String biltyId) =>
      _api.delete<dynamic>('/trips/bilties/${Uri.encodeComponent(biltyId)}');

  // ── charges and lorry-hire payments ────────────────────────────────────
  //
  // Sent straight to the server, not queued: each one changes the balance on
  // the screen the person is looking at, and they edit or delete rows that
  // only exist server-side. POSTs require an idempotency key; the PATCH and
  // DELETE routes honour one if sent.

  String _sub(String tripId, String path) =>
      '/trips/${Uri.encodeComponent(tripId)}/$path';

  Future<void> addCharge(
    String tripId,
    Map<String, dynamic> body, {
    required String idempotencyKey,
  }) => _api.post<dynamic>(
    _sub(tripId, 'charges'),
    body: body,
    idempotencyKey: idempotencyKey,
  );

  Future<void> updateCharge(
    String tripId,
    String chargeId,
    Map<String, dynamic> body, {
    required String idempotencyKey,
  }) => _api.patch<dynamic>(
    _sub(tripId, 'charges/${Uri.encodeComponent(chargeId)}'),
    body: body,
    idempotencyKey: idempotencyKey,
  );

  Future<void> deleteCharge(String tripId, String chargeId) =>
      _api.delete<dynamic>(
        _sub(tripId, 'charges/${Uri.encodeComponent(chargeId)}'),
      );

  Future<void> addHirePayment(
    String tripId,
    Map<String, dynamic> body, {
    required String idempotencyKey,
  }) => _api.post<dynamic>(
    _sub(tripId, 'supplier-payments'),
    body: body,
    idempotencyKey: idempotencyKey,
  );

  Future<void> updateHirePayment(
    String tripId,
    String paymentId,
    Map<String, dynamic> body, {
    required String idempotencyKey,
  }) => _api.patch<dynamic>(
    _sub(tripId, 'supplier-payments/${Uri.encodeComponent(paymentId)}'),
    body: body,
    idempotencyKey: idempotencyKey,
  );

  Future<void> deleteHirePayment(String tripId, String paymentId) =>
      _api.delete<dynamic>(
        _sub(tripId, 'supplier-payments/${Uri.encodeComponent(paymentId)}'),
      );

  /// Pickers for the create form.
  ///
  /// Parties and suppliers come back unpaginated — `pageParams()` returns null
  /// when the caller does not ask — so these are one call each, not a scroll.
  Future<List<PickOption>> parties() async {
    final res = await _api.get<Map<dynamic, dynamic>>('/parties');
    return PickOption.parties(res['data']);
  }

  Future<List<PickOption>> suppliers() async {
    final res = await _api.get<Map<dynamic, dynamic>>('/suppliers');
    return PickOption.suppliers(res['data']);
  }

  // ── drafts (F-144) ─────────────────────────────────────────────────────

  /// `GET /trips/drafts`, newest first. Per company, gated on `trips:read`.
  Future<List<SavedTripDraft>> drafts() async {
    final res = await _api.get<Map<dynamic, dynamic>>('/trips/drafts');
    return SavedTripDraft.decodeAll(res['data']);
  }

  /// `POST /trips/drafts`, gated on `trips:create`. With [draftId] it
  /// overwrites that draft (and restarts its 30 days); without, it makes a
  /// new one. Returns the draft's id.
  Future<String?> saveDraft(
    Map<String, Object?> formData, {
    String? draftId,
  }) async {
    final res = await _api.post<Map<dynamic, dynamic>>(
      '/trips/drafts',
      body: {'draft_id': ?draftId, 'form_data': formData},
    );
    final data = res['data'];
    return data is Map ? data['draft_id']?.toString() : null;
  }

  /// `DELETE /trips/drafts/:id`, gated on `trips:delete`.
  Future<void> deleteDraft(String id) =>
      _api.delete<dynamic>('/trips/drafts/${Uri.encodeComponent(id)}');

  // ── templates (F-141) ──────────────────────────────────────────────────

  /// `GET /trips/templates`, most used first. Gated on `trips:read`.
  ///
  /// Kept per signed-in person on the server, not per company
  /// (TripTemplateController reads `req.user.user_id`; BE-28): a template the
  /// owner saved is not in an accountant's list, or the other way round.
  Future<List<TripTemplate>> templates() async {
    final res = await _api.get<Map<dynamic, dynamic>>('/trips/templates');
    return TripTemplate.decodeAll(res['data']);
  }

  /// `POST /trips/templates`, gated on `trips:create`. The server keeps only
  /// the template fields of [formData] and refuses a name already used.
  Future<void> saveTemplate({
    required String name,
    String description = '',
    required Map<String, Object?> formData,
  }) => _api.post<dynamic>(
    '/trips/templates',
    body: {
      'name': name.trim(),
      'description': description.trim(),
      'form_data': formData,
    },
  );

  /// `DELETE /trips/templates/:id`, gated on `trips:delete`.
  Future<void> deleteTemplate(String id) =>
      _api.delete<dynamic>('/trips/templates/${Uri.encodeComponent(id)}');

  /// `POST /trips/templates/:id/use` — bumps the count the list is sorted by.
  /// Best effort, as on the web.
  Future<void> recordTemplateUse(String id) async {
    try {
      await _api.post<dynamic>(
        '/trips/templates/${Uri.encodeComponent(id)}/use',
        body: const <String, dynamic>{},
      );
    } catch (_) {}
  }

  /// `GET /trips/availability` — every lorry and driver, each flagged busy if
  /// it is already on an active trip overlapping this date. It returns all of
  /// them rather than only the free ones, so the UI labels rather than hides.
  Future<({List<PickOption> trucks, List<PickOption> drivers})> availability({
    required bool hired,
    String? supplierId,
    DateTime? startDate,
  }) async {
    final res = await _api.get<Map<dynamic, dynamic>>(
      '/trips/availability',
      query: {
        'ownership_mode': hired ? 'supplier' : 'self',
        if (hired && supplierId != null) 'supplier_id': supplierId,
        if (startDate != null)
          'start_date': startDate.toUtc().toIso8601String(),
      },
    );
    final data = res['data'];
    final m = data is Map ? data : const {};
    return (
      trucks: PickOption.trucks(m['trucks']),
      drivers: PickOption.drivers(m['drivers']),
    );
  }

  /// F4-08 — `POST /trips`. Requires `X-Idempotency-Key`; the server refuses
  /// the request outright without one.
  Future<Trip?> create(
    TripDraft draft, {
    required String idempotencyKey,
  }) async {
    final res = await _api.post<Map<dynamic, dynamic>>(
      '/trips',
      body: draft.toJson(),
      idempotencyKey: idempotencyKey,
    );
    final data = res['data'];
    return data is Map ? Trip.fromJson(data) : null;
  }

  /// F4-07 — `PATCH /trips/:id/status`.
  ///
  /// Forward one step. The server owns the ladder; the app sends the rung it
  /// believes comes next and lets the server refuse if it disagrees.
  ///
  /// [unloadingException] is only read on the move to Unloaded, where the
  /// server stores it as `Trip.unloading_exception`. Pass
  /// [UnloadingException.cleanJson] for a clean unloading.
  Future<void> advance(
    String id,
    TripStatus to, {
    required String idempotencyKey,
    Map<String, dynamic>? unloadingException,
  }) {
    return _api.patch<dynamic>(
      '/trips/${Uri.encodeComponent(id)}/status',
      body: {
        'status': to.wire,
        if (to == TripStatus.unloaded && unloadingException != null)
          'unloading_exception': unloadingException,
      },
      idempotencyKey: idempotencyKey,
    );
  }

  /// `PATCH /trips/:id/undo-status` — back one rung.
  ///
  /// The server drops the milestone for the rung being left, clears the end
  /// date or POD date that rung set, and re-marks the lorry and driver as on
  /// this trip when it lands back on an active rung.
  /// Mobile sheet #30. `DELETE /trips/:id`, gated on `trips:delete`.
  ///
  /// The server soft-deletes the trip with its charges, payments, expenses
  /// and papers, and refuses a trip that is in transit or unloading, or one
  /// already on an invoice. Online only: a delete must not sit in a queue
  /// where the person cannot see it fail.
  Future<void> deleteTrip(String id, {required String idempotencyKey}) =>
      _api.delete<dynamic>(
        '/trips/${Uri.encodeComponent(id)}',
        idempotencyKey: idempotencyKey,
      );

  Future<void> undo(String id, {required String idempotencyKey}) {
    return _api.patch<dynamic>(
      '/trips/${Uri.encodeComponent(id)}/undo-status',
      body: const <String, dynamic>{},
      idempotencyKey: idempotencyKey,
    );
  }

  /// `PATCH /trips/:id/milestone-date` — when the trip really reached [rung].
  ///
  /// For a move recorded late: "unloaded" tapped on Tuesday for a lorry that
  /// emptied on Sunday. Moving the Unloaded or POD date also moves the trip's
  /// end date or POD date, which the server derives from it.
  Future<void> setMilestoneDate(
    String id,
    TripStatus rung,
    DateTime at, {
    required String idempotencyKey,
  }) {
    return _api.patch<dynamic>(
      '/trips/${Uri.encodeComponent(id)}/milestone-date',
      body: {'status': rung.wire, 'at': at.toUtc().toIso8601String()},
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

  /// "Active" is the default, but it is still a filter: an account whose
  /// trips have all been delivered opens on an empty list, and telling that
  /// owner "trips you create will show up here" is both wrong and a dead end.
  bool get isFiltered => filter != TripFilter.all || search.trim().isNotEmpty;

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
  }) => TripListState(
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

final tripListProvider = NotifierProvider<TripListController, TripListState>(
  TripListController.new,
);

class TripListController extends Notifier<TripListState> {
  int _page = 1;

  /// Guards against a stale page landing after the filter changed under it.
  int _generation = 0;

  @override
  TripListState build() {
    // Nothing rebuilds this controller: the Trips branch of the shell is kept
    // alive, so build() runs once per launch. Without this the list showed
    // whatever it fetched at startup until somebody pulled down.
    listenForRevalidate(
      ref,
      ttl: AppDatabase.listTtl,
      fetchedAt: () => state.fetchedAt,
      refresh: () => refresh(background: true),
    );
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
    state = state.copyWith(
      trips: [for (final t in state.trips) t.id == updated.id ? updated : t],
    );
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

/// What a trip made. Refetched whenever the detail screen refreshes, which it
/// does after every change made on it.
final tripProfitProvider = FutureProvider.autoDispose
    .family<TripProfit?, String>(
      (ref, id) => ref.watch(tripRepositoryProvider).profit(id),
    );

/// Which tab of the detail screen is showing.
enum TripTab {
  charges('Charges'),
  payments('Payments'),
  expenses('Expenses'),

  /// Payments to a hired lorry's owner. Only on a hired trip.
  hire('Hire'),
  docs('Docs');

  const TripTab(this.label);

  final String label;
}

class LedgerState {
  const LedgerState({
    this.ledger,
    this.loading = false,
    this.denied = false,
    this.failed = false,
  });

  final Ledger? ledger;
  final bool loading;

  /// The role cannot read this ledger. A permanently empty tab with no
  /// explanation reads as "there is nothing here", which is a different and
  /// untrue claim.
  final bool denied;

  final bool failed;
}

/// One trip's three ledgers, each fetched the first time its tab is opened.
///
/// Keyed by trip id so moving between trips does not show the previous one's
/// rows for a frame.
final tripLedgersProvider =
    NotifierProvider.family<
      TripLedgersController,
      Map<TripTab, LedgerState>,
      String
    >(TripLedgersController.new);

class TripLedgersController
    extends FamilyNotifier<Map<TripTab, LedgerState>, String> {
  @override
  Map<TripTab, LedgerState> build(String tripId) => const {};

  /// Fetches a tab once. Re-opening a tab shows what was already loaded
  /// rather than flashing a spinner over rows that have not changed.
  Future<void> ensure(TripTab tab, {bool force = false}) async {
    final existing = state[tab];
    if (!force &&
        existing != null &&
        (existing.loading || existing.ledger != null)) {
      return;
    }
    state = {...state, tab: const LedgerState(loading: true)};

    try {
      final repo = ref.read(tripRepositoryProvider);
      final rows = switch (tab) {
        TripTab.charges => await repo.charges(arg),
        TripTab.payments => await repo.payments(arg),
        TripTab.expenses => await repo.expenses(arg),
        TripTab.hire => await repo.hirePayments(arg),
        TripTab.docs => <LedgerEntry>[],
      };
      state = {...state, tab: LedgerState(ledger: Ledger.of(rows))};
    } on ApiError catch (e) {
      state = {
        ...state,
        tab: LedgerState(denied: e.status == 403, failed: e.status != 403),
      };
    }
  }
}
