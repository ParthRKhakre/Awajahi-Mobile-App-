import 'package:awajahi/features/team/models/team_member.dart';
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
      expect(TeamMember.fromJson(row(role: 'accountant')).roleName,
          'accountant');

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
    test('an invited member falls back to their contact details', () {
      // They have no name on the user record until they accept, and an empty
      // line in the list is worse than the number that was invited.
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
        'Operations manager',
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
}
