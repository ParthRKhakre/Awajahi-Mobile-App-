import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/db/database.dart';
import '../../core/net/api_client.dart';
import '../../core/providers.dart';
import '../../core/refresh.dart';
import '../auth/auth_controller.dart';
import 'models/role_option.dart';
import 'models/team_member.dart';

/// Phase 10 — who is in this company, what role they hold, and changing it.
///
/// Reads cache and work offline. The three writes do not: see [invite].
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

  /// `GET /api/roles`, gated on `roles:read`. Not cached: it is read when a
  /// picker opens, and a role assigned from a stale list is a 400 from the
  /// server rather than a wrong screen.
  Future<List<RoleOption>> roles() async {
    final res = await _api.get<Map<dynamic, dynamic>>('/roles');
    return RoleOption.decode(res['data']);
  }

  /// `POST /api/users/invite`, gated on `users:create`.
  ///
  /// Sent directly rather than through the outbox. Every other queued write in
  /// this app is something the person in front of you already did — the fuel
  /// was bought, the payment was taken — so recording it later is honest. An
  /// invitation is not: it is a thing that happens when it reaches the server,
  /// and queuing it would tell an owner somebody has access when nobody has
  /// been emailed.
  ///
  /// Returns true when the number already had an Awajahi account. With the
  /// BE-30 fix the server then adds the company to that account, leaves its
  /// password alone and tells its owner by email — no password is sent.
  /// Against a server without the fix the flag is absent, so this is false.
  Future<bool> invite({
    required String phone,
    required String email,
    required String roleName,
    String? name,
    String? linkedEntityId,
  }) async {
    final res = await _api.post<dynamic>(
      '/users/invite',
      body: {
        'phone': phone.trim(),
        'email': email.trim(),
        'role_name': roleName,
        if (name != null && name.trim().isNotEmpty) 'name': name.trim(),
        if (linkedEntityId != null && linkedEntityId.isNotEmpty)
          'linked_entity_id': linkedEntityId,
      },
    );
    await _db.evictCache(cacheKey, _tenantId);
    final data = res is Map ? res['data'] : null;
    return data is Map && data['existing_account'] == true;
  }

  /// `PATCH /api/users/:id/role`, gated on `users:update`.
  Future<void> changeRole(String userId, String roleName) async {
    await _api.patch<dynamic>(
      '/users/${Uri.encodeComponent(userId)}/role',
      body: {'role_name': roleName},
    );
    await _db.evictCache(cacheKey, _tenantId);
  }

  /// `DELETE /api/users/:id/access`, gated on `users:delete`.
  ///
  /// The membership is marked `revoked`, not deleted, so the person keeps any
  /// other tenant they belong to and the row stays visible here as "No
  /// access".
  Future<void> revoke(String userId) async {
    await _api.delete<dynamic>('/users/${Uri.encodeComponent(userId)}/access');
    await _db.evictCache(cacheKey, _tenantId);
  }
}

/// Read when a picker opens rather than watched by the screen, so a company
/// that never invites anybody never asks for it.
final rolesProvider = FutureProvider.autoDispose<List<RoleOption>>((ref) {
  return ref.watch(teamRepositoryProvider).roles();
});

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

/// What the invite screen says once the server has the invitation.
String invitedMessage(String who, {required bool existingAccount}) =>
    existingAccount
    ? 'Added $who. They already have an Awajahi account, so they log in with '
          'their own password — we have emailed them that they were added.'
    : 'Invited $who. Their password has been emailed.';
