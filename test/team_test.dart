import 'package:awajahi/features/auth/session.dart';
import 'package:awajahi/features/team/models/role_option.dart';
import 'package:awajahi/features/team/models/team_member.dart';
import 'package:awajahi/features/team/team_controller.dart';
import 'package:flutter_test/flutter_test.dart';

/// Phase 10, read half. `GET /api/users` is built by
/// `userService.listTenantMembers`, which projects a membership down to eight
/// fields — and renames one of them on the way.

Map<String, Object?> row({
  String id = 'u1',
  String name = 'Ravi Kumar',
  String? role = 'manager',
  String? phone = '9876543210',
  String? email,
  String? status = 'active',
  String? linked,
  String? grantedAt,
}) => {
  'user_id': id,
  'name': name,
  'role': role,
  'phone': phone,
  'email': email,
  'status': status,
  'linked_entity_id': linked,
  'granted_at': grantedAt,
};

void main() {
  group('decode', () {
    test('reads the list shape the users endpoint actually sends', () {
      final m = TeamMember.fromJson(row(grantedAt: '2026-08-27T04:00:00.000Z'));

      expect(m.userId, 'u1');
      expect(m.displayName, 'Ravi Kumar');
      expect(m.roleName, 'manager');
      expect(m.phone, '9876543210');
      expect(m.isActive, isTrue);
      expect(m.grantedAt!.toIso8601String(), startsWith('2026-08-27'));
    });

    test('the role arrives under `role`, not `role_name`', () {
      // The list endpoint projects `role: m?.role_name`, so this one field is
      // spelled differently here than in the session payload. Reading only
      // `role_name` would put every row on this screen under "No role".
      expect(
        TeamMember.fromJson(row(role: 'accountant')).roleName,
        'accountant',
      );

      // And a server that tidies that up must not empty the screen.
      final tidied = TeamMember.fromJson({
        'user_id': 'u2',
        'name': 'Imran',
        'role_name': 'accountant',
      });
      expect(tidied.roleName, 'accountant');
    });

    test('a row with no user_id is dropped', () {
      final rows = TeamMember.decode([
        row(id: 'u1'),
        {'name': 'nobody'},
        row(id: 'u2'),
      ]);
      expect(rows.map((r) => r.userId), ['u1', 'u2']);
    });

    test('anything that is not a list decodes to nothing', () {
      expect(TeamMember.decode(null), isEmpty);
      expect(TeamMember.decode({'data': []}), isEmpty);
      expect(TeamMember.decode('users'), isEmpty);
    });
  });

  group('what the row says', () {
    test('a member with no name falls back to their contact details', () {
      // They have no name on the user record until they accept, and an empty
      // line in the list is worse than the number that was invited.
      //
      // The `invited` status itself is defensive rather than observed: this
      // backend writes the membership as `active` the moment the invitation
      // is sent, so an unaccepted invite is indistinguishable from a member
      // in this payload. Kept because the branch costs nothing and a server
      // that starts reporting it should not need an app change.
      final m = TeamMember.fromJson(row(name: '', status: 'invited'));
      expect(m.displayName, '9876543210');
      expect(m.isPending, isTrue);
      expect(m.isActive, isFalse);
    });

    test('email is the next fallback, then a placeholder', () {
      expect(
        TeamMember.fromJson(
          row(name: '', phone: null, email: 'a@b.com'),
        ).displayName,
        'a@b.com',
      );
      expect(
        TeamMember.fromJson(row(name: '', phone: null)).displayName,
        'Invited member',
      );
    });

    test('a seeded role id is spaced and capitalised, not renamed', () {
      // It has to match what whoever assigned it saw on the web, so the id is
      // shown as written rather than mapped to a friendlier word.
      expect(
        TeamMember.fromJson(row(role: 'operations_manager')).roleLabel,
        'Operations Manager',
      );
      expect(TeamMember.fromJson(row(role: 'owner')).roleLabel, 'Owner');
      expect(TeamMember.fromJson(row(role: '')).roleLabel, 'No role');
    });

    test('an entity link marks an outside party', () {
      // The backend's own definition: models/User.js refuses to save a driver
      // or supplier membership without one.
      expect(
        TeamMember.fromJson(row(role: 'supplier', linked: 'sup-3')).isOutsider,
        isTrue,
      );
      expect(TeamMember.fromJson(row(role: 'manager')).isOutsider, isFalse);
      // Present but empty is not a link.
      expect(TeamMember.fromJson(row(linked: '')).isOutsider, isFalse);
    });

    test('a missing status is an older server, not a revoked member', () {
      // That endpoint only ever listed active members before status existed.
      // Reading null as inactive would show a whole company as "No access".
      expect(TeamMember.fromJson(row(status: null)).isActive, isTrue);
      expect(TeamMember.fromJson(row(status: null)).isPending, isFalse);
    });
  });

  /// `GET /api/roles` does not answer a list. It answers
  /// `{ system: [...], custom: [...] }`, and reading it as a list yields an
  /// empty picker — which looks like a company with no roles rather than a
  /// decode that missed.
  group('roles', () {
    Map<String, Object?> role(
      String id, {
      String? name,
      bool system = true,
      Object? count = 0,
      Map<String, Object?>? perms,
    }) => {
      'role_id': id,
      'name': name ?? id,
      'description': 'does things',
      'is_system': system,
      'assigned_count': count,
      'permissions':
          perms ??
          {
            'trips': ['read'],
          },
    };

    test('reads the system and custom arrays as one list', () {
      final rows = RoleOption.decode({
        'system': [role('manager'), role('driver')],
        'custom': [role('yard_clerk', system: false)],
      });
      expect(rows.map((r) => r.roleId), containsAll(['manager', 'driver']));
      expect(rows, hasLength(3));
    });

    test('a custom role sorts above the seeded ones', () {
      // A tenant that wrote its own role did so because the seeded ones did
      // not fit; it should not be below all seven.
      final rows = RoleOption.decode({
        'system': [role('accountant'), role('manager')],
        'custom': [role('yard_clerk', name: 'Yard clerk', system: false)],
      });
      expect(rows.first.roleId, 'yard_clerk');
      expect(rows.first.isSystem, isFalse);
    });

    test('a bare list still decodes', () {
      // Defensive on purpose: the failure mode of guessing wrong here is a
      // silent empty picker, not an error.
      expect(RoleOption.decode([role('manager')]), hasLength(1));
      expect(RoleOption.decode(null), isEmpty);
      expect(RoleOption.decode('roles'), isEmpty);
    });

    test('a row with no role_id is dropped', () {
      expect(
        RoleOption.decode({
          'system': [
            {'name': 'nameless'},
          ],
        }),
        isEmpty,
      );
    });

    test('owner is never assignable', () {
      // The server rejects it with INVALID_ROLE, so it is filtered out of
      // both pickers rather than offered and refused.
      expect(
        RoleOption.decode({
          'system': [role('owner')],
        }).single.isOwner,
        isTrue,
      );
      expect(
        RoleOption.decode({
          'system': [role('manager')],
        }).single.isOwner,
        isFalse,
      );
    });

    test('driver and supplier need a linked record', () {
      // models/User.js throws on the membership, and it throws *after* the
      // invitation row is written — so the form has to ask.
      final rows = RoleOption.decode({
        'system': [role('driver'), role('supplier'), role('accountant')],
      });
      final byId = {for (final r in rows) r.roleId: r};
      expect(byId['driver']!.needsEntityLink, isTrue);
      expect(byId['supplier']!.needsEntityLink, isTrue);
      expect(byId['accountant']!.needsEntityLink, isFalse);
    });

    test('assigned_count survives whatever shape the count arrives in', () {
      expect(
        RoleOption.decode({
          'system': [role('a', count: 3)],
        }).single.assignedCount,
        3,
      );
      expect(
        RoleOption.decode({
          'system': [role('b', count: '4')],
        }).single.assignedCount,
        4,
      );
      expect(
        RoleOption.decode({
          'system': [role('c', count: null)],
        }).single.assignedCount,
        0,
      );
    });

    test('permissions come through as a usable map', () {
      // Same shape as the session's, so a role can be inspected with the same
      // type the gates read.
      final r = RoleOption.decode({
        'system': [
          role(
            'accountant',
            perms: {
              'invoices': ['read', 'export'],
              'expenses': ['read'],
            },
          ),
        ],
      }).single;
      expect(r.permissions.canRead(Res.invoices), isTrue);
      expect(r.permissions.can(Res.invoices, Act.export), isTrue);
      expect(r.permissions.canRead(Res.trips), isFalse);
    });
  });

  test('the invite message says when the number already had an account', () {
    expect(
      invitedMessage('Ravi', existingAccount: false),
      'Invited Ravi. Their password has been emailed.',
    );
    expect(
      invitedMessage('Ravi', existingAccount: true),
      contains('log in with their own password'),
    );
  });
}
