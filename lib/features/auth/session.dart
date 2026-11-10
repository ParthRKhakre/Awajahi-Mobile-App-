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
    dashboard,
    trips,
    expenses,
    invoices,
    documents,
    compliance,
    tools,
    reports,
    trucks,
    drivers,
    parties,
    suppliers,
    shopKhata,
    partyPayments,
    supplierPayments,
    users,
    roles,
    companySettings,
    inventory,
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

  /// The permission-map half of the money rule.
  ///
  /// **Not the gate.** Gate on [SessionAccess.canSeeMoney], which also knows
  /// whether the session belongs to someone outside the company. This getter
  /// answers only what the role was granted, and there is deliberately no
  /// `canSeeMoney` on this class so the two can never be confused at a call
  /// site.
  ///
  /// `trips:read` is not the rule either. An operations role needs the trip —
  /// route, lorry, dates, status — without the rate it moved at, and a driver
  /// needs it least of all.
  ///
  /// **Both sides of the ledger, and that is the point.** What a trip is worth
  /// is what it billed less what it cost, so a role holding one side only is
  /// not being shown the economics — it is being shown its own paperwork.
  /// `invoices` alone was the rule until the role matrix arrived; two rows in
  /// it break that reading:
  ///
  /// - `supplier` is an outside party and holds `invoices:read` to see the
  ///   bills it raises on us. On `invoices` alone it was shown the P&L of the
  ///   trips it carries — our margin on that same supplier.
  /// - `driver` and `dispatcher` hold `expenses:read` to record diesel and
  ///   toll, and must never see what the load was booked at.
  ///
  /// Every role that should see money — owner, admin, manager,
  /// operations_manager, accountant — holds both.
  bool get grantsMoney => canRead(Res.invoices) && canRead(Res.expenses);

  Map<String, List<String>> toJson() =>
      _map.map((k, v) => MapEntry(k, v.toList()));
}

/// What the app gates on: the permission map, plus the one thing a permission
/// map cannot express.
///
/// `can(resource, action)` is fleet-wide by construction — `trips:read` is true
/// or false for the whole company, with no way to say *own* and no way to say
/// *outsider*. Two of the seven roles are outside parties, and both of them
/// hold a resource an insider holds for an entirely different reason.
///
/// The signal is [TenantMembership.linkedEntityId], which the backend
/// guarantees: `models/User.js` refuses to save a `driver` or `supplier`
/// membership without one. So an entity-linked session *is* an outside party,
/// and no permission map has to carry that fact.
///
/// This is what stops a tenant writing a custom role that grants a supplier
/// both halves of the ledger and walking straight back through the rule.
class SessionAccess {
  const SessionAccess({
    required this.permissions,
    required this.isEntityLinked,
    this.linkedEntityId,
  });

  /// The driver or supplier record an outside party is tied to. The backend
  /// names driver records `DRV-…` (lib/entityScope.js).
  final String? linkedEntityId;

  /// A driver's own login: the session opens on the driver home instead of
  /// the owner's tabs. Decided by the entity link, never by a role name,
  /// which a tenant can rename.
  bool get isDriver =>
      isEntityLinked && (linkedEntityId?.startsWith('DRV-') ?? false);

  /// Signed out, and the floor for any harness that has no session: no grants,
  /// and not an outsider either, so a permissions override alone still reads
  /// the way it did before this type existed.
  static const none = SessionAccess(
    permissions: Permissions.empty,
    isEntityLinked: false,
  );

  final Permissions permissions;

  /// Whether the active membership is tied to one driver or supplier record.
  ///
  /// Named for what the wire says rather than for what it means today. If a
  /// tenant ever links an insider to a branch or a depot, this stays true to
  /// the data and the gates that care get to decide for themselves.
  final bool isEntityLinked;

  bool get isSuperuser => permissions.isSuperuser;

  bool can(String resource, String action) => permissions.can(resource, action);

  bool canRead(String resource) => permissions.canRead(resource);

  /// Whether this role may see the company's bank accounts — names, numbers,
  /// which one money moved through. Mirrors the backend's canViewBankDetails
  /// (lib/bankAccountSummary.js): whoever manages the accounts, or picks one
  /// when recording a payment. A driver files expenses and is not on that
  /// list.
  ///
  /// The app has to apply this itself for one call: GET /bank-accounts has no
  /// authorise() and answers any member, full account numbers included.
  ///
  /// Stricter than the server in one way: an outside party never qualifies.
  /// A supplier's role can carry supplier_payments:read to see what it was
  /// paid, and that is no reason to show it the company's accounts.
  bool get canSeeBankDetails =>
      !isEntityLinked &&
      (isSuperuser ||
          canRead(Res.companySettings) ||
          canRead(Res.partyPayments) ||
          canRead(Res.supplierPayments));

  /// Whether this role may add, edit, switch off or pick the default bank
  /// account. The write level of the same grants [canSeeBankDetails] reads —
  /// what lib/bankAccountSummary.js canManageBankAccounts says in the
  /// fix/route-permissions PR. Until that is merged the server lets any
  /// member write, so this gate is the only one there is.
  bool get canManageBankAccounts =>
      !isEntityLinked &&
      (isSuperuser ||
          can(Res.companySettings, Act.update) ||
          can(Res.partyPayments, Act.create) ||
          can(Res.supplierPayments, Act.create));

  /// Whether this session may see what the fleet earns — the freight on a
  /// trip, the rolled-up P&L, the charges ledger that itemises them, and the
  /// company-wide figures behind the Money tab.
  ///
  /// Both halves of [Permissions.grantsMoney], and not an outside party.
  ///
  /// **Gate the widget on this, never on the value being zero.** The server
  /// omits `amount` and `pnl` for a role that cannot see them;
  /// `Money.from(null)` returns zero and `TripPnl.fromJson` of a missing map
  /// returns `TripPnl.zero`, so an omitted figure decodes to a perfectly
  /// valid `₹0` — which tells a driver his trip is worth nothing rather than
  /// telling him it is none of his business.
  ///
  /// Still not a boundary. BE-14 and BE-15 are: until they land the figures
  /// are in the response body and this only declines to draw them.
  bool get canSeeMoney => permissions.grantsMoney && !isEntityLinked;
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

  factory TenantMembership.fromJson(Map<dynamic, dynamic> j) =>
      TenantMembership(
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

  /// The membership whose role and entity link are in force.
  ///
  /// Matched on [activeTenantId], which is the owner id of the tenant being
  /// worked in. Null for a session the server sent no memberships for, where
  /// `activeTenantId` has fallen back to [userId].
  TenantMembership? get activeMembership {
    for (final m in memberships) {
      if (m.ownerId == activeTenantId) return m;
    }
    return null;
  }

  /// The driver or supplier record this session is tied to, if any.
  ///
  /// `switch-tenant` does not return it, but it does not have to: the
  /// membership list is unchanged by a switch and `activeTenantId` moves, so
  /// the lookup above finds the new one.
  String? get linkedEntityId => activeMembership?.linkedEntityId;

  /// Whether this session belongs to someone outside the company. See
  /// [SessionAccess.isEntityLinked].
  bool get isEntityLinked => linkedEntityId?.isNotEmpty ?? false;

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
      memberships:
          (j['tenant_memberships'] as List?)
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
  }) => SessionUser(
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
