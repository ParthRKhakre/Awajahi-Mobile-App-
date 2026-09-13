import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/db/database.dart';
import '../../core/net/api_client.dart';
import '../../core/providers.dart';
import '../../core/refresh.dart';
import '../auth/auth_controller.dart';
import 'models/team_member.dart';

/// Phase 10, read half — who is in this company and what role they hold.
///
/// Writes (invite, change role, revoke) are not here yet. They exist on the
/// backend and are reachable on the web.
class TeamRepository {
  TeamRepository(this._api, this._db, this._tenantId);

  final ApiClient _api;
  final AppDatabase _db;
  final String _tenantId;

  static const cacheKey = 'team:members';

  Future<({List<TeamMember> rows, DateTime fetchedAt})?> readCache() async {
    final row = await _db.readCache(cacheKey, _tenantId);
    if (row == null) return null;
    return (rows: TeamMember.decode(row.data), fetchedAt: row.fetchedAt);
  }

  /// `GET /api/users`, gated on `users:read` server-side. Unpaginated — a
  /// company's staff list is tens of rows, not thousands — so it caches whole
  /// and the screen then works with no signal.
  Future<List<TeamMember>> fetch() async {
    final res = await _api.get<Map<dynamic, dynamic>>('/users');
    final data = res['data'];
    await _db.writeCache(cacheKey, _tenantId, data);
    return TeamMember.decode(data);
  }
}

final teamRepositoryProvider = Provider<TeamRepository>((ref) {
  return TeamRepository(
    ref.watch(apiClientProvider),
    ref.watch(databaseProvider),
    ref.watch(tenantIdProvider),
  );
});

class TeamState {
  const TeamState({
    this.rows = const [],
    this.loading = false,
    this.failed = false,
    this.fetchedAt,
    this.offline = false,
  });

  final List<TeamMember> rows;
  final bool loading;
  final bool failed;
  final DateTime? fetchedAt;
  final bool offline;

  bool get hasData => rows.isNotEmpty;
}

final teamProvider = NotifierProvider<TeamController, TeamState>(
  TeamController.new,
);

class TeamController extends Notifier<TeamState> {
  @override
  TeamState build() {
    listenForRevalidate(
      ref,
      ttl: AppDatabase.listTtl,
      fetchedAt: () => state.fetchedAt,
      refresh: () => refresh(background: true),
    );
    Future.microtask(load);
    return const TeamState(loading: true);
  }

  Future<void> load() async {
    final repo = ref.read(teamRepositoryProvider);
    final cached = await repo.readCache();
    if (cached != null && cached.rows.isNotEmpty) {
      state = TeamState(rows: cached.rows, fetchedAt: cached.fetchedAt);
    }
    await refresh(background: cached != null);
  }

  Future<void> refresh({bool background = false}) async {
    if (!background) {
      state = TeamState(
        rows: state.rows,
        loading: !state.hasData,
        fetchedAt: state.fetchedAt,
      );
    }
    try {
      final rows = await ref.read(teamRepositoryProvider).fetch();
      state = TeamState(rows: rows, fetchedAt: DateTime.now().toUtc());
    } catch (_) {
      state = TeamState(
        rows: state.rows,
        failed: !state.hasData,
        offline: state.hasData,
        fetchedAt: state.fetchedAt,
      );
    }
  }
}
