import '../../core/error/api_error.dart';
import '../../core/net/api_client.dart';
import 'session.dart';

/// F0-05 … F0-10.
///
/// Every method here returns a decoded value or throws [ApiError]. None of them
/// touch UI state — the controller owns that.
class AuthRepository {
  AuthRepository(this._api);

  final ApiClient _api;

  /// `{success, user, requiresPasswordChange, csrfToken}` + three Set-Cookie
  /// headers. The csrfToken is adopted by [ApiClient] automatically.
  Future<SessionUser> login({
    required String email,
    required String password,
  }) async {
    final res = await _api.post<Map<dynamic, dynamic>>(
      '/auth/login',
      body: {'email': email.trim(), 'password': password},
    );
    return _user(res);
  }

  /// F-145. `POST /auth/register` — a new owner and their company in one
  /// call, logged straight in: the server answers exactly as a login does
  /// (`user` plus the csrf token, cookies set), so the session is adopted the
  /// same way.
  Future<SessionUser> register({
    required String name,
    required String companyName,
    required String email,
    required String phone,
    required String password,
  }) async {
    final res = await _api.post<Map<dynamic, dynamic>>(
      '/auth/register',
      body: {
        'name': name.trim(),
        'company_name': companyName.trim(),
        'email': email.trim(),
        'phone': phone,
        'password': password,
      },
    );
    return _user(res);
  }

  /// Phone must be E.164 — `+919822041567`.
  Future<OtpSession> sendOtp(String phoneE164) async {
    final res = await _api.post<Map<dynamic, dynamic>>(
      '/auth/otp/send',
      body: {'phone': phoneE164},
    );
    return OtpSession.fromJson(res);
  }

  Future<SessionUser> verifyOtp({
    required String phoneE164,
    required String sessionId,
    required String otp,
  }) async {
    final res = await _api.post<Map<dynamic, dynamic>>(
      '/auth/otp/verify',
      body: {'phone': phoneE164, 'sessionId': sessionId, 'otp': otp},
    );
    return _user(res);
  }

  /// Re-reads the user from the database, so a role or permission change made
  /// on the web takes effect on the next cold start without a re-login.
  Future<SessionUser> me() async {
    final res = await _api.get<Map<dynamic, dynamic>>('/auth/me');
    return _user(res);
  }

  /// Always 200, even with no cookie — so a failure here is never worth
  /// blocking the user on. The local wipe is what actually matters.
  Future<void> logout() async {
    try {
      await _api.post<dynamic>('/auth/logout');
    } on ApiError {
      // Best effort. The caller clears the jar and cache regardless.
    }
  }

  /// Unlocks a `must_change_password` session.
  ///
  /// This revokes **every** refresh token for the user, including this
  /// client's, so the caller must force a re-login immediately afterwards.
  /// That is not a quirk to work around — the forced-password screen says so
  /// up front for exactly this reason.
  Future<void> changePassword({
    String? currentPassword,
    required String newPassword,
  }) async {
    await _api.post<dynamic>(
      '/auth/change-password',
      body: {'currentPassword': ?currentPassword, 'newPassword': newPassword},
    );
  }

  Future<void> forgotPassword(String email) async {
    await _api.post<dynamic>(
      '/auth/forgot-password',
      body: {'email': email.trim()},
    );
  }

  /// Returns the flattened tenant payload, not a `user` object — this endpoint
  /// is one of the flattened-envelope shapes.
  ///
  /// Note it rotates only the access and csrf cookies and reuses the existing
  /// refresh cookie, so a cookie jar is mandatory here too.
  Future<({String tenantId, String roleName, Permissions permissions})>
  switchTenant(String tenantId) async {
    final res = await _api.post<Map<dynamic, dynamic>>(
      '/auth/switch-tenant',
      body: {'tenant_id': tenantId},
    );
    return (
      tenantId: res['activeTenantId']?.toString() ?? tenantId,
      roleName: res['roleName']?.toString() ?? '',
      permissions: Permissions.fromJson(res['permissions']),
    );
  }

  SessionUser _user(Map<dynamic, dynamic> res) {
    final raw = res['user'];
    if (raw is! Map) {
      throw ApiError(
        code: ApiErrorCode.unknown,
        message: 'The server sent back a session we could not read.',
      );
    }
    final user = SessionUser.fromJson(raw);
    // login/otp-verify report this alongside the user rather than inside it.
    if (res['requiresPasswordChange'] == true && !user.mustChangePassword) {
      return user.copyWith(mustChangePassword: true);
    }
    return user;
  }
}
