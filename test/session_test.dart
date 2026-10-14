import 'package:awajahi/features/auth/session.dart';
import 'package:flutter_test/flutter_test.dart';

/// The session is now persisted so a cold start with no signal can rehydrate
/// instead of signing the user out — otherwise opening the app in a dead zone
/// locks a fleet owner out of their own cached challans and compliance, which
/// is exactly when they need them.
///
/// That round trip goes through toJson/fromJson, so it has to be lossless.

void main() {
  SessionUser sample({
    bool mustChange = false,
    Map<String, List<String>> perms = const {
      '*': ['*'],
    },
    List<Map<String, dynamic>> memberships = const [],
  }) => SessionUser.fromJson({
    'user_id': 'USR-1',
    'name': 'Rajesh Deshmukh',
    'email': 'rajesh@balajiroadlines.in',
    'phone': '+919822041567',
    'role_name': 'owner',
    'active_tenant_id': 'TEN-9',
    'tenant_memberships': memberships,
    'permissions': perms,
    'must_change_password': mustChange,
    'is_premium': true,
  });

  group('session survives a round trip through the cache', () {
    test('every field comes back', () {
      final restored = SessionUser.fromJson(sample().toJson());
      expect(restored.userId, 'USR-1');
      expect(restored.name, 'Rajesh Deshmukh');
      expect(restored.email, 'rajesh@balajiroadlines.in');
      expect(restored.phone, '+919822041567');
      expect(restored.roleName, 'owner');
      expect(restored.activeTenantId, 'TEN-9');
      expect(restored.isPremium, isTrue);
    });

    test('permissions survive, including superuser', () {
      final restored = SessionUser.fromJson(sample().toJson());
      expect(restored.permissions.isSuperuser, isTrue);
      expect(restored.permissions.canRead(Res.trucks), isTrue);
    });

    test('a scoped role keeps its exact grants', () {
      final scoped = sample(
        perms: {
          'trucks': ['read'],
          'expenses': ['read', 'create'],
        },
      );
      final restored = SessionUser.fromJson(scoped.toJson());
      expect(restored.permissions.isSuperuser, isFalse);
      expect(restored.permissions.canRead(Res.trucks), isTrue);
      expect(restored.permissions.can(Res.trucks, Act.update), isFalse);
      expect(restored.permissions.can(Res.expenses, Act.create), isTrue);
      expect(restored.permissions.canRead(Res.invoices), isFalse);
    });

    test(
      'must_change_password survives — a rehydrated session must still be pinned',
      () {
        // Otherwise a cold start offline would let someone past the blocking
        // screen, and every gated route would 403.
        final restored = SessionUser.fromJson(
          sample(mustChange: true).toJson(),
        );
        expect(restored.mustChangePassword, isTrue);
      },
    );

    test('tenant memberships survive', () {
      final multi = sample(
        memberships: [
          {'owner_id': 'TEN-9', 'role_name': 'owner', 'status': 'active'},
          {'owner_id': 'TEN-4', 'role_name': 'manager', 'status': 'active'},
        ],
      );
      final restored = SessionUser.fromJson(multi.toJson());
      expect(restored.memberships.length, 2);
      expect(restored.hasMultipleTenants, isTrue);
      expect(restored.memberships.last.roleName, 'manager');
    });
  });

  group('permission gating', () {
    test('a missing resource is denied, never defaulted open', () {
      const p = Permissions({
        'trucks': {'read'},
      });
      expect(p.canRead(Res.invoices), isFalse);
      expect(p.can(Res.invoices, Act.delete), isFalse);
    });

    test('a wildcard action grants everything on that resource only', () {
      const p = Permissions({
        'trucks': {'*'},
      });
      expect(p.can(Res.trucks, Act.delete), isTrue);
      expect(p.can(Res.drivers, Act.read), isFalse);
    });

    test('an empty permission set denies everything', () {
      expect(Permissions.empty.canRead(Res.dashboard), isFalse);
      expect(Permissions.empty.isSuperuser, isFalse);
    });

    test('malformed permissions decode to empty rather than throwing', () {
      expect(Permissions.fromJson(null).isSuperuser, isFalse);
      expect(Permissions.fromJson('nonsense').canRead(Res.trucks), isFalse);
      expect(
        Permissions.fromJson({'trucks': 'read'}).canRead(Res.trucks),
        isFalse,
      );
    });
  });

  test('a session with no tenant falls back to the user id', () {
    // Cache rows are tenant-scoped, so an empty tenant would collide across
    // accounts on a shared device.
    final u = SessionUser.fromJson({
      'user_id': 'USR-2',
      'active_tenant_id': '',
    });
    expect(u.activeTenantId, 'USR-2');
    expect(u.activeTenantId.isNotEmpty, isTrue);
  });
}
