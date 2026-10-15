import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/db/database.dart';
import '../../core/money/money.dart';
import '../../core/net/api_client.dart';
import '../../core/outbox/outbox.dart';
import '../../core/providers.dart';
import '../../core/refresh.dart';
import '../../core/time/ist.dart';
import '../auth/auth_controller.dart';
import 'models/shop.dart';

/// Phase 12 — the running account at the shop.
///
/// ## Amounts go out as numbers
///
/// `credit` and `payment` are plain `Number` on `ShopKhataAccount`, in rupees,
/// which the server rounds to two places when it recomputes the cached
/// balance. [Money] holds integer paise, so the conversion happens here and
/// exactly here — [_rupees] is the only place in this feature that turns paise
/// back into a decimal.
///
/// ## These writes carry their own idempotency key
///
/// Like `/api/inventory/*`, this route group mounts no idempotency middleware,
/// so the `X-Idempotency-Key` header the outbox sends is read by nobody. Unlike
/// inventory, there is something to do about it: `ShopKhataAccount` has an
/// `idempotency_key` field under a **unique sparse index**, and `postTransaction`
/// spreads `...req.body` straight into the document. So a key put in the body
/// is stored, and Mongo refuses the second row carrying it.
///
/// That makes a replayed ledger line impossible rather than merely unlikely,
/// which is the right trade for money. The cost is a replay after a lost
/// response failing loudly — the outbox marks the row failed although the first
/// attempt landed. For a ledger that is the safe direction: a line the owner
/// has to look at beats a line counted twice, and the refresh right behind it
/// shows what actually happened.
class KhataRepository {
  KhataRepository(this._api, this._db, this._outbox, this._tenantId);

  final ApiClient _api;
  final AppDatabase _db;
  final Outbox _outbox;
  final String _tenantId;

  static const shopsKey = 'khata:shops';

  static String ledgerKeyFor(String shopId) => 'khata:ledger:$shopId';

  /// Paise back to the rupee decimal the `Number` column wants.
  ///
  /// An exact rupee goes out as an int so the body reads `4200` rather than
  /// `4200.0`; anything with paise goes out as a double, which Dart renders
  /// with the shortest round-tripping decimal — `8.07`, never `8.0699999`.
  static num _rupees(Money m) =>
      m.paise % 100 == 0 ? m.paise ~/ 100 : m.paise / 100;

  Future<({List<Shop> rows, DateTime fetchedAt})?> readShopsCache() async {
    final row = await _db.readCache(shopsKey, _tenantId);
    if (row == null) return null;
    return (rows: Shop.decode(row.data), fetchedAt: row.fetchedAt);
  }

  /// `GET /api/shop-khata`, gated on `shop_khata:read`.
  ///
  /// Unpaginated and sorted by name server-side. A transporter holds accounts
  /// with a handful of shops, not thousands, so it caches whole and the screen
  /// then works at a fuel pump with no signal.
  Future<List<Shop>> fetchShops() async {
    final res = await _api.get<Map<dynamic, dynamic>>('/shop-khata');
    final data = res['data'];
    await _db.writeCache(shopsKey, _tenantId, data);
    return Shop.decode(data);
  }

  Future<({ShopLedgerPage page, DateTime fetchedAt})?> readLedgerCache(
    String shopId,
  ) async {
    final row = await _db.readCache(ledgerKeyFor(shopId), _tenantId);
    if (row == null || row.data is! Map) return null;
    return (
      page: ShopLedgerPage.fromJson(row.data as Map),
      fetchedAt: row.fetchedAt,
    );
  }

  /// `GET /api/shop-khata/:shop_id/ledger?page=&limit=`.
  ///
  /// Only the first page is cached. A shop's ledger is read newest first and
  /// the rows that matter offline are the recent ones; caching every page a
  /// user happened to scroll to would grow without bound for no gain.
  Future<ShopLedgerPage> fetchLedger(
    String shopId, {
    int page = 1,
    int limit = 50,
  }) async {
    final res = await _api.get<Map<dynamic, dynamic>>(
      '/shop-khata/${Uri.encodeComponent(shopId)}/ledger',
      query: {'page': page, 'limit': limit},
    );
    if (page == 1) {
      await _db.writeCache(ledgerKeyFor(shopId), _tenantId, res);
    }
    return ShopLedgerPage.fromJson(res);
  }

  /// `POST /api/shop-khata`, gated on `shop_khata:create`.
  ///
  /// Direct rather than queued. A shop is a thing other records point at, and
  /// the line the user is about to post needs its `shop_id` — queuing the shop
  /// would leave the ledger entry with nothing to attach to.
  Future<Shop> createShop({
    required String name,
    String? contactNumber,
    String? address,
    String? gstNumber,
    String? panNumber,
  }) async {
    final res = await _api.post<Map<dynamic, dynamic>>(
      '/shop-khata',
      body: {
        'name': name.trim(),
        if (contactNumber != null && contactNumber.trim().isNotEmpty)
          'contact_number': contactNumber.trim(),
        if (address != null && address.trim().isNotEmpty)
          'address': address.trim(),
        // Both are validated server-side against a real GSTIN/PAN pattern, so
        // an empty string is not the same as an absent key — it fails.
        if (gstNumber != null && gstNumber.trim().isNotEmpty)
          'gst_number': gstNumber.trim().toUpperCase(),
        if (panNumber != null && panNumber.trim().isNotEmpty)
          'pan_number': panNumber.trim().toUpperCase(),
      },
    );
    await _db.evictCache(shopsKey, _tenantId);
    return Shop.fromJson(res['data'] as Map);
  }

  /// `POST /api/shop-khata/:shop_id/transactions`, gated on
  /// `shop_khata:create`.
  ///
  /// Queued: buying diesel on credit is something that has already happened by
  /// the time anyone opens the app, and the pump is exactly where the signal
  /// is not.
  ///
  /// **Exactly one of `credit` and `payment` is sent, and it is always above
  /// zero.** `ShopKhataAccountSchema.pre('validate')` throws a raw `Error`
  /// when that is not true — not a validation error, so the server has no
  /// clean way to say what went wrong. The form guarantees it instead.
  ///
  /// **A payment with a lorry books a truck expense too.** `postTransaction`
  /// calls `createShopExpense` fire-and-forget when the line is a payment and
  /// carries `lorry_number`: if a truck with that plate exists, an `Expense`
  /// is written against it, with the original credit's reason as the
  /// sub-category. It does not roll back and it is not reported. So the lorry
  /// field is not a note — it is a second record — and the form says so where
  /// the field is, not in a help page.
  Future<void> postEntry(String shopId, ShopEntryDraft draft) {
    return _outbox.enqueue(
      tenantId: _tenantId,
      method: 'POST',
      path: '/shop-khata/${Uri.encodeComponent(shopId)}/transactions',
      body: {
        draft.kind.field: _rupees(draft.amount),
        // The other column is sent as an explicit zero rather than left out.
        // The schema defaults both to 0, so it changes nothing on the server —
        // it is here so the body reads as the rule it has to satisfy.
        draft.kind.opposite.field: 0,
        'date': apiDate(draft.date),
        if (draft.reason != null && draft.reason!.trim().isNotEmpty)
          'reason': draft.reason!.trim(),
        if (draft.lorryNumber != null && draft.lorryNumber!.trim().isNotEmpty)
          'lorry_number': draft.lorryNumber!.trim().toUpperCase(),
        if (draft.paymentMode != null) 'payment_mode': draft.paymentMode!.wire,
        if (draft.referenceNo != null && draft.referenceNo!.trim().isNotEmpty)
          'reference_no': draft.referenceNo!.trim(),
        // The thing that makes a replay impossible rather than unlikely. See
        // the note on this class: the route has no idempotency middleware, but
        // the column has a unique index and the controller spreads the body.
        'idempotency_key': ApiClient.newIdempotencyKey(),
      },
      label: draft.outboxLabel,
    );
  }

  /// `DELETE /api/shop-khata/:shop_id/transactions/:account_id`, gated on
  /// `shop_khata:delete`.
  ///
  /// Direct, not queued, for the same reason as [deleteShop]: the server can
  /// refuse it (`CREDIT_HAS_SETTLEMENTS`) and the person deleting needs that
  /// answer now, not as a failed row in Pending an hour later.
  ///
  /// It does more than remove the line. Deleting a payment rolls back what it
  /// settled on its credit line and voids the expense it was mirrored into;
  /// both balances are then recomputed. So the shop list, the ledger and the
  /// books are all stale afterwards, and the caller refreshes all three.
  ///
  /// Returns true when the line went but its expense was left alone: for a
  /// line older than `expense_id`, a fixed server matches the expense by
  /// lorry, day, amount and notes, and voids none when two match equally
  /// (`expense_unresolved`). Older servers never send the flag.
  Future<bool> deleteEntry(String shopId, String accountId) async {
    final res = await _api.delete<dynamic>(
      '/shop-khata/${Uri.encodeComponent(shopId)}/transactions/'
      '${Uri.encodeComponent(accountId)}',
    );
    await _db.evictCache(ledgerKeyFor(shopId), _tenantId);
    await _db.evictCache(shopsKey, _tenantId);
    return expenseUnresolved(res);
  }

  static bool expenseUnresolved(Object? body) =>
      body is Map && body['expense_unresolved'] == true;

  /// `DELETE /api/shop-khata/:shop_id`, gated on `shop_khata:delete`.
  ///
  /// Refused with 409 `SHOP_HAS_LEDGER` once the shop has a single line
  /// against it, which is the server telling the truth: an account with
  /// history is not a thing to delete. The app surfaces that message rather
  /// than pretending the button failed.
  Future<void> deleteShop(String shopId) async {
    await _api.delete<dynamic>('/shop-khata/${Uri.encodeComponent(shopId)}');
    await _db.evictCache(shopsKey, _tenantId);
  }
}

final khataRepositoryProvider = Provider<KhataRepository>((ref) {
  return KhataRepository(
    ref.watch(apiClientProvider),
    ref.watch(databaseProvider),
    ref.watch(outboxProvider),
    ref.watch(tenantIdProvider),
  );
});

class ShopsState {
  const ShopsState({
    this.rows = const [],
    this.loading = false,
    this.failed = false,
    this.fetchedAt,
    this.offline = false,
  });

  final List<Shop> rows;
  final bool loading;
  final bool failed;
  final DateTime? fetchedAt;
  final bool offline;

  bool get hasData => rows.isNotEmpty;

  /// Most owed first.
  List<Shop> get sorted => [...rows]..sort(Shop.compare);

  /// What the whole khata comes to.
  ///
  /// Summed across shops rather than read from anywhere: no endpoint answers
  /// it, and the per-shop `cached.balance` figures are the only source there
  /// is. Shops that owe *us* net off, which is the arithmetic an owner does in
  /// their head anyway.
  Money get totalOwed => Money.sum(rows.map((s) => s.balance));

  int get owingCount => rows.where((s) => !s.isSettled && !s.shopOwesUs).length;
}

final shopsProvider = NotifierProvider<ShopsController, ShopsState>(
  ShopsController.new,
);

class ShopsController extends Notifier<ShopsState> {
  @override
  ShopsState build() {
    listenForRevalidate(
      ref,
      ttl: AppDatabase.listTtl,
      fetchedAt: () => state.fetchedAt,
      refresh: () => refresh(background: true),
    );
    Future.microtask(load);
    return const ShopsState(loading: true);
  }

  Future<void> load() async {
    final cached = await ref.read(khataRepositoryProvider).readShopsCache();
    if (cached != null && cached.rows.isNotEmpty) {
      state = ShopsState(rows: cached.rows, fetchedAt: cached.fetchedAt);
    }
    await refresh(background: cached != null);
  }

  Future<void> refresh({bool background = false}) async {
    if (!background) {
      state = ShopsState(
        rows: state.rows,
        loading: !state.hasData,
        fetchedAt: state.fetchedAt,
      );
    }
    try {
      final rows = await ref.read(khataRepositoryProvider).fetchShops();
      state = ShopsState(rows: rows, fetchedAt: DateTime.now().toUtc());
    } catch (_) {
      state = ShopsState(
        rows: state.rows,
        failed: !state.hasData,
        offline: state.hasData,
        fetchedAt: state.fetchedAt,
      );
    }
  }
}

class LedgerState {
  const LedgerState({
    this.entries = const [],
    this.total = 0,
    this.page = 1,
    this.limit = 50,
    this.loading = false,
    this.loadingMore = false,
    this.failed = false,
    this.fetchedAt,
    this.offline = false,
  });

  final List<ShopEntry> entries;
  final int total;
  final int page;
  final int limit;
  final bool loading;
  final bool loadingMore;
  final bool failed;
  final DateTime? fetchedAt;
  final bool offline;

  bool get hasData => entries.isNotEmpty;
  bool get hasMore => entries.length < total;
}

final shopLedgerProvider =
    NotifierProvider.family<LedgerController, LedgerState, String>(
      LedgerController.new,
    );

class LedgerController extends FamilyNotifier<LedgerState, String> {
  @override
  LedgerState build(String arg) {
    listenForRevalidate(
      ref,
      ttl: AppDatabase.listTtl,
      fetchedAt: () => state.fetchedAt,
      refresh: () => refresh(background: true),
    );
    Future.microtask(load);
    return const LedgerState(loading: true);
  }

  Future<void> load() async {
    final cached = await ref.read(khataRepositoryProvider).readLedgerCache(arg);
    if (cached != null && cached.page.entries.isNotEmpty) {
      state = LedgerState(
        entries: cached.page.entries,
        total: cached.page.total,
        page: cached.page.page,
        limit: cached.page.limit,
        fetchedAt: cached.fetchedAt,
      );
    }
    await refresh(background: cached != null);
  }

  /// Always reloads page one.
  ///
  /// A ledger is read newest first and a refresh exists because something was
  /// posted, so the new line is on page one by definition. Keeping the pages
  /// already scrolled would mean stitching a changed list around them.
  Future<void> refresh({bool background = false}) async {
    if (!background) {
      state = LedgerState(
        entries: state.entries,
        total: state.total,
        loading: !state.hasData,
        fetchedAt: state.fetchedAt,
      );
    }
    try {
      final page = await ref.read(khataRepositoryProvider).fetchLedger(arg);
      state = LedgerState(
        entries: page.entries,
        total: page.total,
        page: page.page,
        limit: page.limit,
        fetchedAt: DateTime.now().toUtc(),
      );
    } catch (_) {
      state = LedgerState(
        entries: state.entries,
        total: state.total,
        page: state.page,
        limit: state.limit,
        failed: !state.hasData,
        offline: state.hasData,
        fetchedAt: state.fetchedAt,
      );
    }
  }

  Future<void> loadMore() async {
    if (state.loadingMore || !state.hasMore) return;
    state = LedgerState(
      entries: state.entries,
      total: state.total,
      page: state.page,
      limit: state.limit,
      loadingMore: true,
      fetchedAt: state.fetchedAt,
    );
    try {
      final next = await ref
          .read(khataRepositoryProvider)
          .fetchLedger(arg, page: state.page + 1, limit: state.limit);
      state = LedgerState(
        entries: [...state.entries, ...next.entries],
        total: next.total,
        page: next.page,
        limit: next.limit,
        fetchedAt: state.fetchedAt,
      );
    } catch (_) {
      state = LedgerState(
        entries: state.entries,
        total: state.total,
        page: state.page,
        limit: state.limit,
        offline: true,
        fetchedAt: state.fetchedAt,
      );
    }
  }
}
