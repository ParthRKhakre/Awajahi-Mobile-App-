import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/net/api_client.dart';
import '../../core/providers.dart';
import '../auth/session.dart';
import '../../core/flags.dart';

/// F-160 — the company's roles: the built-in ones and any it made, each a
/// grid of what it may do to what (`config/resources.js`).

/// Every resource the server knows, in a reading order, with the word a
/// fleet owner would use.
const roleResources = <(String, String)>[
  ('dashboard', 'Home dashboard'),
  ('trips', 'Trips'),
  ('expenses', 'Expenses'),
  ('party_payments', 'Payments from customers'),
  ('supplier_payments', 'Payments to suppliers'),
  ('invoices', 'Invoices and bills'),
  ('reports', 'Reports'),
  ('documents', 'Documents'),
  ('compliance', 'Lorry papers'),
  ('trucks', 'Lorries'),
  ('drivers', 'Drivers'),
  ('parties', 'Customers'),
  ('suppliers', 'Suppliers'),
  ('shop_khata', 'Shop khata'),
  ('inventory', 'Inventory'),
  ('tools', 'Tools'),
  ('users', 'Team'),
  ('roles', 'Roles'),
  ('company_settings', 'Company settings'),
];

const roleActions = <(String, String)>[
  ('read', 'See'),
  ('create', 'Add'),
  ('update', 'Change'),
  ('delete', 'Delete'),
  ('export', 'Export'),
  ('share', 'Share'),
];

/// Never edited from the phone: changing them can lock the owner out of
/// their own company, and the server allows it (BE-37).
const lockedRoles = {'owner', 'admin'};

class RoleDef {
  const RoleDef({
    required this.id,
    required this.name,
    required this.permissions,
    this.description = '',
    this.isSystem = false,
    this.assigned = 0,
  });

  final String id;
  final String name;
  final String description;

  /// True for a built-in role the company has not changed.
  final bool isSystem;
  final Map<String, Set<String>> permissions;
  final int assigned;

  bool get everything => permissions['*']?.contains('*') ?? false;
  bool get locked => lockedRoles.contains(id) || everything;

  bool allows(String resource, String action) {
    if (everything) return true;
    final a = permissions[resource];
    return a != null && (a.contains('*') || a.contains(action));
  }

  /// "Trips, Expenses and 4 more" — what the role can at least see.
  String get reach {
    if (everything) return 'Everything';
    final seen = [
      for (final (k, label) in roleResources)
        if (allows(k, 'read')) label,
    ];
    if (seen.isEmpty) return 'Nothing yet';
    return seen.length <= 3
        ? seen.join(', ')
        : '${seen.take(2).join(', ')} and ${seen.length - 2} more';
  }

  static RoleDef fromJson(Map<dynamic, dynamic> j) => RoleDef(
    id: j['role_id']?.toString() ?? '',
    name: j['name']?.toString() ?? j['role_id']?.toString() ?? 'Role',
    description: j['description']?.toString() ?? '',
    isSystem: j['is_system'] == true,
    assigned: (j['assigned_count'] as num?)?.toInt() ?? 0,
    permissions: {
      if (j['permissions'] case final Map p)
        for (final e in p.entries)
          e.key.toString(): {
            if (e.value case final List acts)
              for (final a in acts) a.toString(),
          },
    },
  );
}

/// The grid as the server stores it: only resources with something ticked,
/// "see" always kept when anything else is (adding what you cannot see is
/// a role nobody can use), and never the `*` wildcard.
Map<String, List<String>> rolePayload(Map<String, Set<String>> grid) => {
  for (final (k, _) in roleResources)
    if ((grid[k] ?? const {}).isNotEmpty)
      k: [
        for (final (a, _) in roleActions)
          if (grid[k]!.contains(a) || a == 'read') a,
      ],
};

/// `Site supervisor` → `site_supervisor`, as the server's role_id rule
/// wants: a letter first, then letters, digits and underscores.
String roleIdFrom(String name) {
  var s = name
      .trim()
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), '_')
      .replaceAll(RegExp(r'^_+|_+$'), '');
  if (s.isEmpty || !RegExp('^[a-z]').hasMatch(s)) s = 'role_$s';
  return s.length > 63 ? s.substring(0, 63) : s;
}

/// Only the owner's and the admin's `*` grant edit roles on the phone. A
/// role holding `roles:update` can otherwise give itself anything, which
/// the server does not prevent (BE-37).
/// F-164: also off until BE-37 is deployed (see [Flags.customRoleEditing]).
bool canEditRoles(SessionAccess a) => Flags.customRoleEditing && a.isSuperuser;

class RolesRepository {
  RolesRepository(this._api);

  final ApiClient _api;

  Future<({List<RoleDef> system, List<RoleDef> custom})> list() async {
    final res = await _api.get<Map<dynamic, dynamic>>('/roles');
    final d = res['data'] is Map ? res['data'] as Map : const {};
    List<RoleDef> rows(Object? v) => [
      if (v is List)
        for (final r in v)
          if (r is Map) RoleDef.fromJson(r),
    ];
    return (system: rows(d['system']), custom: rows(d['custom']));
  }

  Future<void> create({
    required String name,
    String description = '',
    required Map<String, List<String>> permissions,
  }) => _api.post<dynamic>(
    '/roles',
    body: {
      'role_id': roleIdFrom(name),
      'name': name.trim(),
      'description': description.trim(),
      'permissions': permissions,
    },
  );

  Future<void> update(
    String id, {
    String? name,
    String? description,
    Map<String, List<String>>? permissions,
  }) => _api.patch<dynamic>(
    '/roles/${Uri.encodeComponent(id)}',
    body: {
      'name': ?name,
      'description': ?description,
      'permissions': ?permissions,
    },
  );

  /// Refused (409 ROLE_IN_USE) while anyone still has it.
  Future<void> delete(String id) =>
      _api.delete<dynamic>('/roles/${Uri.encodeComponent(id)}');
}

final rolesRepositoryProvider = Provider<RolesRepository>(
  (ref) => RolesRepository(ref.watch(apiClientProvider)),
);

final roleDefsProvider =
    FutureProvider.autoDispose<({List<RoleDef> system, List<RoleDef> custom})>(
      (ref) => ref.watch(rolesRepositoryProvider).list(),
    );
