import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/error/api_error.dart';
import '../../core/providers.dart';
import 'auth_repository.dart';
import 'session.dart';

sealed class AuthState {
  const AuthState();
}

/// Cold start, before `GET /auth/me` answers. The splash screen owns this.
class AuthRestoring extends AuthState {
  const AuthRestoring();
}

class AuthSignedOut extends AuthState {
  const AuthSignedOut({this.notice});

  /// Shown once on the login screen — "You were signed out on another device."
  final String? notice;
}

/// `must_change_password` is set. Every `authorise()`-gated route will 403
/// until this is cleared, so the router pins the user to the blocking screen.
class AuthMustChangePassword extends AuthState {
  const AuthMustChangePassword(this.user);

  final SessionUser user;
}

class AuthSignedIn extends AuthState {
  const AuthSignedIn(this.user);

  final SessionUser user;
}

final authRepositoryProvider = Provider<AuthRepository>(
  (ref) => AuthRepository(ref.watch(apiClientProvider)),
);

final authControllerProvider = NotifierProvider<AuthController, AuthState>(
  AuthController.new,
);

/// The signed-in user, or null. Convenience for widgets that only need the
/// user and not the whole state machine.
final sessionProvider = Provider<SessionUser?>((ref) {
  final s = ref.watch(authControllerProvider);
  return switch (s) {
    AuthSignedIn(:final user) => user,
    AuthMustChangePassword(:final user) => user,
    _ => null,
  };
});

/// Scopes every cache row and outbox row. Never empty for a signed-in user.
final tenantIdProvider = Provider<String>(
  (ref) => ref.watch(sessionProvider)?.activeTenantId ?? '_anon',
);

final permissionsProvider = Provider<Permissions>(
  (ref) => ref.watch(sessionProvider)?.permissions ?? Permissions.empty,
);

/// What every gate reads.
///
/// Built on top of [permissionsProvider] rather than straight off the session,
/// so a harness that overrides the permission map — `main_preview.dart`, and
/// every widget test written before this type existed — keeps working
/// unchanged and simply reads as an insider.
final accessProvider = Provider<SessionAccess>(
  (ref) => SessionAccess(
    permissions: ref.watch(permissionsProvider),
    isEntityLinked: ref.watch(sessionProvider)?.isEntityLinked ?? false,
    linkedEntityId: ref.watch(sessionProvider)?.linkedEntityId,
  ),
);

class AuthController extends Notifier<AuthState> {
  @override
  AuthState build() {
    // The client can lose the session from inside an interceptor, far away
    // from any widget. Route that back into this state machine.
    final api = ref.read(apiClientProvider);
    api.onSessionLost = () {
      if (state is! AuthSignedOut) {
        state = const AuthSignedOut(
          notice: 'Your session expired. Log in again.',
        );
      }
    };
    api.onPasswordChangeRequired = () {
      final user = ref.read(sessionProvider);
      if (user != null && state is! AuthMustChangePassword) {
        state = AuthMustChangePassword(user.copyWith(mustChangePassword: true));
      }
    };
    return const AuthRestoring();
  }

  AuthRepository get _repo => ref.read(authRepositoryProvider);

  /// Where the last known session is kept so a cold start with no signal can
  /// rehydrate. Scoped outside any tenant, because the tenant is one of the
  /// things being restored.
  static const _sessionKey = 'session:user';
  static const _sessionScope = '_session';

  Future<void> _persist(SessionUser user) => ref
      .read(databaseProvider)
      .writeCache(_sessionKey, _sessionScope, user.toJson());

  Future<SessionUser?> _lastKnownSession() async {
    final row = await ref
        .read(databaseProvider)
        .readCache(_sessionKey, _sessionScope);
    final data = row?.data;
    if (data is! Map) return null;
    try {
      return SessionUser.fromJson(data);
    } catch (_) {
      return null;
    }
  }

  /// F0-09 — cold start.
  Future<void> restore() async {
    try {
      await _adopt(await _repo.me());
      return;
    } on ApiError catch (e) {
      // A dropped connection is not a signed-out user. Signing them out here
      // would lock a fleet owner out of their own cached challans and
      // compliance the moment they open the app in a dead zone — which is
      // exactly when they need it.
      //
      // The cookie jar still holds the session; if it has actually expired,
      // the first real request 401s, the refresh fails, and onSessionLost
      // drops us to login properly.
      if (e.isTransport) {
        final cached = await _lastKnownSession();
        if (cached != null) {
          state = cached.mustChangePassword
              ? AuthMustChangePassword(cached)
              : AuthSignedIn(cached);
          return;
        }
      }
      state = AuthSignedOut(
        notice: e.isTransport ? "Couldn't reach the server." : null,
      );
    }
  }

  Future<void> _adopt(SessionUser user) async {
    await _persist(user);
    state = user.mustChangePassword
        ? AuthMustChangePassword(user)
        : AuthSignedIn(user);
  }

  Future<void> loginWithPassword(String email, String password) async {
    final user = await _repo.login(email: email, password: password);
    await _adopt(user);
  }

  /// F-145. A new owner's account and company, signed in at once.
  Future<void> register({
    required String name,
    required String companyName,
    required String email,
    required String phone,
    required String password,
  }) async {
    final user = await _repo.register(
      name: name,
      companyName: companyName,
      email: email,
      phone: phone,
      password: password,
    );
    await _adopt(user);
  }

  Future<OtpSession> sendOtp(String phoneE164) => _repo.sendOtp(phoneE164);

  Future<void> verifyOtp({
    required String phoneE164,
    required String sessionId,
    required String otp,
  }) async {
    final user = await _repo.verifyOtp(
      phoneE164: phoneE164,
      sessionId: sessionId,
      otp: otp,
    );
    await _adopt(user);
  }

  /// F0-08. On success the server has revoked every refresh token including
  /// ours, so there is no "signed in with the new password" state to fall
  /// into — we go straight back to login, which is what the screen promised.
  Future<void> changePassword({
    String? currentPassword,
    required String newPassword,
  }) async {
    await _repo.changePassword(
      currentPassword: currentPassword,
      newPassword: newPassword,
    );
    await _wipeLocal();
    state = const AuthSignedOut(
      notice: 'Password changed. Log in with your new one.',
    );
  }

  /// F0-10. Clearing the cache is not optional — cache rows are tenant-scoped,
  /// but the outbox is not re-pointed, so anything still queued belongs to the
  /// tenant it was created under and is left alone.
  Future<void> switchTenant(String tenantId) async {
    final user = ref.read(sessionProvider);
    if (user == null) return;
    final result = await _repo.switchTenant(tenantId);
    final db = ref.read(databaseProvider);
    await db.clearCache(user.activeTenantId);
    final switched = user.copyWith(
      activeTenantId: result.tenantId,
      roleName: result.roleName,
      permissions: result.permissions,
    );
    await _persist(switched);
    state = AuthSignedIn(switched);
  }

  Future<void> logout() async {
    await _repo.logout();
    await _wipeLocal();
    state = const AuthSignedOut();
  }

  Future<void> _wipeLocal() async {
    final user = ref.read(sessionProvider);
    final db = ref.read(databaseProvider);
    await ref.read(apiClientProvider).clearSession();
    // Must include the persisted session, or the next cold start would
    // rehydrate a user who deliberately logged out.
    await db.evictCache(_sessionKey, _sessionScope);
    if (user != null) await db.clearCache(user.activeTenantId);
  }
}
