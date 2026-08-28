/// The shape `GET /auth/me`, `POST /auth/login` and `POST /auth/otp/verify`
/// all return under `user`.
library;

/// RBAC vocabulary from `backend/config/resources.js`.
///
/// Listed here so a typo in a gate is a compile error rather than a control
/// that silently never renders. BE-13 is exactly that bug on the web side:
/// `authorise('settings','update')` names a resource that is not in RESOURCES,
/// so every non-owner role gets a permanent silent 403.
abstract final class Res {
  static const dashboard = 'dashboard';
  static const trips = 'trips';
  static const expenses = 'expenses';
  static const invoices = 'invoices';
  static const documents = 'documents';
  static const compliance = 'compliance';
  static const tools = 'tools';
  static const reports = 'reports';
  static const trucks = 'trucks';
  static const drivers = 'drivers';
  static const parties = 'parties';
  static const suppliers = 'suppliers';
  static const shopKhata = 'shop_khata';
  static const partyPayments = 'party_payments';
  static const supplierPayments = 'supplier_payments';
  static const users = 'users';
  static const roles = 'roles';
  static const companySettings = 'company_settings';
  static const inventory = 'inventory';

  static const all = {
    dashboard, trips, expenses, invoices, documents, compliance, tools,
    reports, trucks, drivers, parties, suppliers, shopKhata, partyPayments,
    supplierPayments, users, roles, companySettings, inventory,
  };
}

abstract final class Act {
  static const read = 'read';
  static const create = 'create';
  static const update = 'update';
  static const delete = 'delete';
  static const export = 'export';
  static const share = 'share';
}

/// Wraps the `permissions` object from the session.
///
/// Every gate in the UI reads this. Never a hardcoded role check — roles are
/// tenant-defined and a `role_name == 'owner'` comparison will be wrong the
/// first time a customer renames one.
class Permissions {
  const Permissions(this._map);

  final Map<String, Set<String>> _map;

  static const empty = Permissions({});

  /// `{"*": ["*"]}` is owner/admin.
  static Permissions fromJson(Object? json) {
    if (json is! Map) return empty;
    final out = <String, Set<String>>{};
    json.forEach((k, v) {
      if (v is List) {
        out[k.toString()] = v.map((e) => e.toString()).toSet();
      }
    });
    return Permissions(out);
  }

  bool get isSuperuser => _map['*']?.contains('*') ?? false;

  bool can(String resource, String action) {
    if (isSuperuser) return true;
    final actions = _map[resource];
    if (actions == null) return false;
    return actions.contains('*') || actions.contains(action);
  }

  bool canRead(String resource) => can(resource, Act.read);

  Map<String, List<String>> toJson() =>
      _map.map((k, v) => MapEntry(k, v.toList()));
}

class TenantMembership {
  const TenantMembership({
    required this.ownerId,
    required this.roleName,
    this.companyName,
    this.linkedEntityId,
    this.status,
  });

  /// The company this membership is *in*. Null against a server that predates
  /// it, in which case the switcher falls back to the role — which is the
  /// state that made a switcher useless in the first place.
  final String? companyName;

  /// What to show in the switcher: the company where it is known, the role
  /// otherwise, and never an empty row.
  String get label {
    final n = companyName?.trim();
    if (n != null && n.isNotEmpty) return n;
    final r = roleName.trim();
    return r.isEmpty ? 'Company' : '${r[0].toUpperCase()}${r.substring(1)}';
  }

  bool get isActive => status == null || status == 'active';

  final String ownerId;
  final String roleName;
  final String? linkedEntityId;
  final String? status;

  factory TenantMembership.fromJson(Map<dynamic, dynamic> j) => TenantMembership(
        ownerId: j['owner_id']?.toString() ?? '',
        roleName: j['role_name']?.toString() ?? '',
        companyName: j['company_name']?.toString(),
        linkedEntityId: j['linked_entity_id']?.toString(),
        status: j['status']?.toString(),
      );

  Map<String, dynamic> toJson() => {
        'owner_id': ownerId,
        'role_name': roleName,
        'company_name': companyName,
        'linked_entity_id': linkedEntityId,
        'status': status,
      };
}

class SessionUser {
  const SessionUser({
    required this.userId,
    required this.name,
    required this.email,
    required this.phone,
    required this.roleName,
    required this.activeTenantId,
    required this.memberships,
    required this.permissions,
    required this.mustChangePassword,
    required this.isPremium,
  });

  final String userId;
  final String name;
  final String email;
  final String phone;
  final String roleName;

  /// Scopes every cache row. Falls back to [userId] so a single-tenant session
  /// still has a stable, non-empty key.
  final String activeTenantId;

  final List<TenantMembership> memberships;
  final Permissions permissions;

  /// `true` makes every `authorise()`-gated route return 403
  /// PASSWORD_CHANGE_REQUIRED. Only `/auth/me`, `/auth/switch-tenant` and
  /// `/auth/change-password` still work, so the app must show the blocking
  /// screen rather than a Home full of errors.
  final bool mustChangePassword;

  final bool isPremium;

  bool get hasMultipleTenants => memberships.length > 1;

  factory SessionUser.fromJson(Map<dynamic, dynamic> j) {
    final id = j['user_id']?.toString() ?? '';
    return SessionUser(
      userId: id,
      name: j['name']?.toString() ?? '',
      email: j['email']?.toString() ?? '',
      phone: j['phone']?.toString() ?? '',
      roleName: j['role_name']?.toString() ?? '',
      activeTenantId: j['active_tenant_id']?.toString().isNotEmpty == true
          ? j['active_tenant_id'].toString()
          : id,
      memberships: (j['tenant_memberships'] as List?)
              ?.whereType<Map>()
              .map(TenantMembership.fromJson)
              .toList() ??
          const [],
      permissions: Permissions.fromJson(j['permissions']),
      mustChangePassword: j['must_change_password'] == true,
      isPremium: j['is_premium'] == true,
    );
  }

  Map<String, dynamic> toJson() => {
        'user_id': userId,
        'name': name,
        'email': email,
        'phone': phone,
        'role_name': roleName,
        'active_tenant_id': activeTenantId,
        'tenant_memberships': memberships.map((m) => m.toJson()).toList(),
        'permissions': permissions.toJson(),
        'must_change_password': mustChangePassword,
        'is_premium': isPremium,
      };

  SessionUser copyWith({
    String? activeTenantId,
    String? roleName,
    Permissions? permissions,
    bool? mustChangePassword,
  }) =>
      SessionUser(
        userId: userId,
        name: name,
        email: email,
        phone: phone,
        roleName: roleName ?? this.roleName,
        activeTenantId: activeTenantId ?? this.activeTenantId,
        memberships: memberships,
        permissions: permissions ?? this.permissions,
        mustChangePassword: mustChangePassword ?? this.mustChangePassword,
        isPremium: isPremium,
      );
}

/// Result of `POST /auth/otp/send`.
///
/// An unregistered phone gets a synthetic `syn-` prefixed session that always
/// fails verification. That is deliberate anti-enumeration: the app must treat
/// it exactly like a wrong code — same copy, same attempt counter, same
/// timing — or this screen becomes a way to test whether a number is
/// registered.
class OtpSession {
  const OtpSession({required this.sessionId, required this.expiresAt});

  final String sessionId;
  final DateTime? expiresAt;

  factory OtpSession.fromJson(Map<dynamic, dynamic> j) => OtpSession(
        sessionId: j['sessionId']?.toString() ?? '',
        expiresAt: DateTime.tryParse(j['expiresAt']?.toString() ?? ''),
      );
}
