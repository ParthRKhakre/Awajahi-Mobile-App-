import '../../auth/session.dart';

/// A role that can be assigned, from `GET /api/roles`.
///
/// **The payload is not a list.** That endpoint answers
/// `data: { system: [...], custom: [...] }` — the seven seeded roles, and any
/// this tenant wrote for itself. A tenant that overrides a system role gets
/// its own version in `custom` and the system one is filtered out server-side,
/// so the two arrays never collide on `role_id` and can simply be joined.
class RoleOption {
  const RoleOption({
    required this.roleId,
    required this.name,
    this.description,
    this.isSystem = true,
    this.assignedCount = 0,
    this.permissions = Permissions.empty,
  });

  /// What `PATCH /users/:id/role` and `POST /users/invite` expect as
  /// `role_name` — the id, not [name]. `operations_manager`, not
  /// "Operations Manager".
  final String roleId;

  final String name;
  final String? description;
  final bool isSystem;

  /// How many active members hold it. The server counts this per tenant.
  final int assignedCount;

  final Permissions permissions;

  /// Never assignable by invitation — the server rejects it outright with
  /// `INVALID_ROLE`, because ownership transfers are not an invite.
  bool get isOwner => roleId == 'owner';

  /// Roles the backend will refuse to save without a linked driver or
  /// supplier record. `models/User.js` throws on the membership, so an invite
  /// without one fails after the invitation row has already been written.
  bool get needsEntityLink => roleId == 'driver' || roleId == 'supplier';

  factory RoleOption.fromJson(Map<dynamic, dynamic> j) => RoleOption(
    roleId: j['role_id']?.toString() ?? '',
    name: j['name']?.toString().trim().isNotEmpty == true
        ? j['name'].toString().trim()
        : (j['role_id']?.toString() ?? ''),
    description: j['description']?.toString(),
    isSystem: j['is_system'] != false,
    assignedCount: switch (j['assigned_count']) {
      final int n => n,
      final num n => n.toInt(),
      final String s => int.tryParse(s) ?? 0,
      _ => 0,
    },
    permissions: Permissions.fromJson(j['permissions']),
  );

  /// Reads the `{system, custom}` shape, and a bare list as well.
  ///
  /// Not defensiveness for its own sake: assuming a flat list against this
  /// server yields an empty picker, which looks like a company with no roles
  /// rather than a decode that missed.
  static List<RoleOption> decode(Object? data) {
    final out = <RoleOption>[];

    void take(Object? part) {
      if (part is! List) return;
      for (final row in part.whereType<Map>()) {
        final r = RoleOption.fromJson(row);
        if (r.roleId.isNotEmpty) out.add(r);
      }
    }

    if (data is List) {
      take(data);
    } else if (data is Map) {
      take(data['system']);
      take(data['custom']);
    }

    // Custom first, then alphabetically: a tenant that wrote its own role did
    // so because the seeded ones did not fit, and it should not have to scroll
    // past all seven to find it.
    out.sort((a, b) {
      if (a.isSystem != b.isSystem) return a.isSystem ? 1 : -1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return out;
  }
}
