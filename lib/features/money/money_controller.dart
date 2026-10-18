import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/db/database.dart';
import '../../core/refresh.dart';
import '../../core/error/api_error.dart';
import '../../core/net/api_client.dart';
import '../../core/providers.dart';
import '../auth/auth_controller.dart';
import 'models/bank_account.dart';
import 'models/money_overview.dart';
import 'models/report.dart';
import 'models/statement_import.dart';

/// F6-01 … F6-06.
class MoneyRepository {
  MoneyRepository(this._api, this._db, this._tenantId);

  final ApiClient _api;
  final AppDatabase _db;
  final String _tenantId;

  /// Only the default period is cached — the one the screen opens on.
  static const overviewCacheKey = 'money:overview';

  Future<({MoneyOverview overview, DateTime fetchedAt})?> readCache() async {
    final row = await _db.readCache(overviewCacheKey, _tenantId);
    if (row == null) return null;
    return (
      overview: MoneyOverview.fromJson(row.data),
      fetchedAt: row.fetchedAt,
    );
  }

  /// `GET /api/money-overview?start_date&end_date`.
  Future<MoneyOverview> overview(MoneyPeriod period) async {
    final r = period.range();
    final res = await _api.get<Map<dynamic, dynamic>>(
      '/money-overview',
      query: {'start_date': r.from, 'end_date': r.to},
    );
    final data = res['data'];
    if (period == MoneyPeriod.thisMonth) {
      await _db.writeCache(overviewCacheKey, _tenantId, data);
    }
    return MoneyOverview.fromJson(data);
  }

  /// `GET /api/expenses`.
  ///
  /// Paginates properly in Mongo **as long as no search term is sent** —
  /// BE-03 fixed that path, and left the search path loading the tenant's
  /// whole history into Node because its matcher works on labels that only
  /// exist after enrichment. So this filters and never searches.
  Future<TransactionPage> transactions({
    required int page,
    TxDirection direction = TxDirection.out,
    String? category,
    ({String from, String to})? range,
    int limit = 20,
  }) async {
    final res = await _api.get<Map<dynamic, dynamic>>(
      '/expenses',
      query: {
        'page': page,
        'limit': limit,
        'type': direction.wire,
        'category': ?category,
        if (range != null) ...{'from_date': range.from, 'to_date': range.to},
      },
    );
    return TransactionPage.fromJson(res);
  }

  /// `POST /api/expenses/:id/void`. Soft, and reversible only by someone with
  /// database access — so the screen asks first.
  Future<void> voidExpense(String id, {required String idempotencyKey}) {
    return _api.post<dynamic>(
      '/expenses/${Uri.encodeComponent(id)}/void',
      idempotencyKey: idempotencyKey,
    );
  }

  /// `GET /bank-accounts`, active ones only, numbers masked on arrival.
  ///
  /// Deliberately not cached. The endpoint returns full account numbers and
  /// balances, and none of that should be sitting in the app's database —
  /// callers gate on SessionAccess.canSeeBankDetails before asking, because
  /// the server does not.
  Future<List<BankAccountSummary>> bankAccounts() async {
    final res = await _api.get<Map<dynamic, dynamic>>('/bank-accounts');
    final data = res['data'];
    return [
      if (data is List)
        for (final row in data)
          if (BankAccountSummary.fromAccount(row) case final a? when a.active)
            a,
    ];
  }

  /// F-157. Reads a statement without saving anything. A locked PDF comes
  /// back as [ApiErrorCode.passwordRequired]; send it again with [password].
  /// Reading can take a while — a scanned PDF goes through the AI.
  Future<List<StatementLine>> parseStatement(
    File file, {
    String? password,
  }) async {
    final res = await _api.postMultipart<Map<dynamic, dynamic>>(
      '/expenses/parse-statement',
      file: file,
      fileField: 'file',
      fields: {'password': ?password},
      contentType: statementMime(file.path),
      receiveTimeout: const Duration(minutes: 3),
    );
    return StatementLine.decodeAll(res['transactions']);
  }

  /// F-157. `POST /expenses/confirm-import`: every ticked line becomes a
  /// draft against [bankAccountId], waiting in To approve.
  ///
  /// Not idempotent on the server — sending it twice makes every draft
  /// twice — so callers do not retry it on their own.
  Future<void> confirmStatement(
    String bankAccountId,
    List<StatementLine> lines,
  ) => _api.post<dynamic>(
    '/expenses/confirm-import',
    body: {
      'bank_account_id': bankAccountId,
      'transactions': [for (final l in lines) l.toJson()],
    },
  );

  /// F-147. Everything waiting for approval, money in and out, expenses and
  /// payments together — statement imports and the rest, as the web's
  /// Statements and Drafts views show them between them.
  Future<List<Transaction>> drafts() async {
    final res = await _api.get<Map<dynamic, dynamic>>(
      '/expenses',
      query: {'type': 'all', 'status': 'draft', 'limit': 300},
    );
    return TransactionPage.fromJson(res).rows.where((t) => t.draft).toList();
  }

  /// `POST /expenses/bulk-status`. Approving posts each draft to the books;
  /// rejecting deletes it. The server touches only rows still in draft, so
  /// sending the same ids again is harmless.
  Future<void> decideDrafts(List<String> ids, {required bool approve}) =>
      _api.post<dynamic>(
        '/expenses/bulk-status',
        body: {'expense_ids': ids, 'status': approve ? 'submitted' : 'voided'},
      );

  /// F-146. Every account, switched-off ones too, in full — for the Bank
  /// accounts screen. Not cached, for the reason [bankAccounts] gives.
  Future<List<BankAccount>> allBankAccounts() async {
    final res = await _api.get<Map<dynamic, dynamic>>('/bank-accounts');
    final data = res['data'];
    return sortAccounts([
      if (data is List)
        for (final row in data) ?BankAccount.fromJson(row),
    ]);
  }

  /// `POST /bank-accounts`. The server makes it the default when it is the
  /// only active account.
  Future<void> createBankAccount(Map<String, Object?> body) =>
      _api.post<dynamic>('/bank-accounts', body: body);

  /// `PATCH /bank-accounts/:id` with only the changed fields.
  Future<void> updateBankAccount(String id, Map<String, Object?> body) => _api
      .patch<dynamic>('/bank-accounts/${Uri.encodeComponent(id)}', body: body);

  /// `POST /bank-accounts/:id/set-default` — the server clears the old one.
  Future<void> setDefaultBankAccount(String id) => _api.post<dynamic>(
    '/bank-accounts/${Uri.encodeComponent(id)}/set-default',
  );

  /// Deletes the row outright, the way the web now does in place of voiding.
  /// The server soft-deletes the document and its ledger entries and
  /// recomputes any driver balance it touched; to everyone using the app it
  /// is gone.
  ///
  /// Sent directly rather than queued. A queued delete would leave the row on
  /// screen claiming to exist until the outbox drained, and "deleted" should
  /// only be said once it is true.
  ///
  /// A 404 is treated as done: it means a previous attempt already landed —
  /// a timeout after the server committed — or someone removed it on the web.
  Future<void> deleteTransaction(Transaction tx) async {
    try {
      await _api.delete<dynamic>(tx.deletePath);
    } on ApiError catch (e) {
      if (e.status == 404) return;
      rethrow;
    }
  }

  /// `GET /reports` — what this tenant can run.
  Future<List<ReportMeta>> reports() async {
    final res = await _api.get<Map<dynamic, dynamic>>('/reports');
    return ReportMeta.decode(res['reports']);
  }

  /// `GET /reports/:key`. Answers at the top level, not under `data`.
  Future<ReportResult> report(
    String key, {
    String? view,
    String? period,
    int page = 1,
    int? limit,
  }) async {
    final res = await _api.get<Map<dynamic, dynamic>>(
      '/reports/${Uri.encodeComponent(key)}',
      query: {'page': page, 'view': ?view, 'period': ?period, 'limit': ?limit},
    );
    return ReportResult.fromJson(res);
  }

  /// F-152. Every row of a report for a PDF, fetched 200 at a time — the
  /// engine's page cap — up to [cap]. The first page's columns, totals and
  /// period come along.
  Future<({ReportResult first, List<Map<String, Object?>> rows})> allRows(
    String key, {
    String? view,
    String? period,
    int cap = 2000,
  }) async {
    final first = await report(
      key,
      view: view,
      period: period,
      limit: reportPageCap,
    );
    final rows = [...first.rows];
    var page = 1;
    while (page < first.totalPages && rows.length < cap) {
      page++;
      final next = await report(
        key,
        view: view,
        period: period,
        page: page,
        limit: reportPageCap,
      );
      rows.addAll(next.rows);
    }
    return (first: first, rows: rows.take(cap).toList());
  }

  /// F-152. `GET /reports/:key/export?format=xlsx|csv`. A small report comes
  /// back as the file; a large one (over 5,000 rows) as `202 { job_id }`,
  /// built in the background — polled every [every] until its signed S3
  /// link is ready, as the web does.
  Future<List<int>> exportReport(
    String key, {
    required String format,
    String? view,
    String? period,
    Duration every = const Duration(milliseconds: 1500),
    int attempts = 40,
  }) async {
    final res = await _api.getFileOrJson(
      '/reports/${Uri.encodeComponent(key)}/export',
      query: {'format': format, 'view': ?view, 'period': ?period},
    );
    final jobId = res.json?['job_id']?.toString();
    if (res.status != 202 && jobId == null) return res.bytes;
    if (jobId == null) {
      throw const FormatException('Export started without a job');
    }

    for (var i = 0; i < attempts; i++) {
      await Future<void>.delayed(every);
      final poll = await _api.get<Map<dynamic, dynamic>>(
        '/reports/export/jobs/${Uri.encodeComponent(jobId)}',
      );
      final job = poll['job'] is Map ? poll['job'] as Map : const {};
      switch (job['status']?.toString()) {
        case 'ready':
          final url = job['download_url']?.toString() ?? '';
          return _api.fetchSigned(url);
        case 'failed':
          throw ApiError.fromResponse({
            'message': job['error_message'] ?? 'The export failed',
          }, status: 500);
      }
    }
    throw ApiError.fromResponse({
      'message': 'The export is taking too long. Try again in a minute.',
    }, status: 504);
  }
}

/// The report engine's `MAX_LIMIT`.
const reportPageCap = 200;

final moneyRepositoryProvider = Provider<MoneyRepository>((ref) {
  return MoneyRepository(
    ref.watch(apiClientProvider),
    ref.watch(databaseProvider),
    ref.watch(tenantIdProvider),
  );
});

class MoneyState {
  const MoneyState({
    this.overview,
    this.period = MoneyPeriod.thisMonth,
    this.loading = false,
    this.error,
    this.offline = false,
    this.fetchedAt,
  });

  final MoneyOverview? overview;
  final MoneyPeriod period;
  final bool loading;
  final ApiError? error;
  final bool offline;
  final DateTime? fetchedAt;

  bool get hasData => overview != null;

  MoneyState copyWith({
    MoneyOverview? overview,
    bool clearOverview = false,
    MoneyPeriod? period,
    bool? loading,
    ApiError? error,
    bool clearError = false,
    bool? offline,
    DateTime? fetchedAt,
  }) => MoneyState(
    // Explicit, because `overview ?? this.overview` cannot express
    // "drop it": switching period must not leave the old period's figure
    // sitting under the new chip.
    overview: clearOverview ? null : (overview ?? this.overview),
    period: period ?? this.period,
    loading: loading ?? this.loading,
    error: clearError ? null : (error ?? this.error),
    offline: offline ?? this.offline,
    fetchedAt: fetchedAt ?? this.fetchedAt,
  );
}

final moneyControllerProvider = NotifierProvider<MoneyController, MoneyState>(
  MoneyController.new,
);

class MoneyController extends Notifier<MoneyState> {
  int _generation = 0;

  @override
  MoneyState build() {
    listenForRevalidate(
      ref,
      ttl: AppDatabase.dashboardTtl,
      fetchedAt: () => state.fetchedAt,
      refresh: () => refresh(background: true),
    );
    Future.microtask(load);
    return const MoneyState(loading: true);
  }

  MoneyRepository get _repo => ref.read(moneyRepositoryProvider);

  Future<void> load() async {
    final cached = await _repo.readCache();
    if (cached != null) {
      state = state.copyWith(
        overview: cached.overview,
        fetchedAt: cached.fetchedAt,
        loading: false,
        clearError: true,
      );
    }
    await refresh(background: cached != null);
  }

  Future<void> refresh({bool background = false}) async {
    final gen = ++_generation;
    state = state.copyWith(
      loading: !background && !state.hasData,
      clearError: background,
    );
    try {
      final o = await _repo.overview(state.period);
      if (gen != _generation) return;
      state = state.copyWith(
        overview: o,
        loading: false,
        offline: false,
        fetchedAt: DateTime.now().toUtc(),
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

  void setPeriod(MoneyPeriod p) {
    if (p == state.period) return;
    // The cached figure belongs to the old period; showing it under the new
    // chip would be a wrong number rather than a stale one.
    state = state.copyWith(period: p, clearOverview: true, loading: true);
    refresh();
  }
}

/// The reports catalogue. Fetched once and kept — it changes when the server
/// deploys, not while someone is looking at it.
final reportsListProvider = FutureProvider<List<ReportMeta>>((ref) {
  return ref.watch(moneyRepositoryProvider).reports();
});

/// One report, keyed by `key|view`.
/// A null [period] is the report's own default (this FY for all four).
final reportProvider =
    FutureProvider.family<
      ReportResult,
      ({String key, String? view, String? period, int page})
    >((ref, arg) {
      return ref
          .watch(moneyRepositoryProvider)
          .report(arg.key, view: arg.view, period: arg.period, page: arg.page);
    });
