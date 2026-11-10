import 'package:awajahi/core/flags.dart';
import 'package:awajahi/core/theme/app_theme.dart';
import 'package:awajahi/features/auth/auth_controller.dart';
import 'package:awajahi/features/auth/session.dart';
import 'package:awajahi/features/team/roles.dart';
import 'package:awajahi/features/team/screens/roles_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// F-160 — custom roles, against roleController and config/resources.js.

final manager = RoleDef.fromJson({
  'role_id': 'manager',
  'name': 'Manager',
  'is_system': true,
  'assigned_count': 2,
  'permissions': {
    'trips': ['read', 'create', 'update'],
    'expenses': ['read'],
  },
});

final owner = RoleDef.fromJson({
  'role_id': 'owner',
  'name': 'Owner',
  'is_system': true,
  'permissions': {
    '*': ['*'],
  },
});

class FakeRoles implements RolesRepository {
  final created = <(String, Map<String, List<String>>)>[];

  @override
  Future<void> create({
    required String name,
    String description = '',
    required Map<String, List<String>> permissions,
  }) async => created.add((name, permissions));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

SessionAccess access(Map<String, Object?> g) =>
    SessionAccess(permissions: Permissions.fromJson(g), isEntityLinked: false);

Future<void> pump(
  WidgetTester tester,
  Widget home, {
  required SessionAccess a,
  FakeRoles? roles,
}) => tester.pumpWidget(
  ProviderScope(
    overrides: [
      accessProvider.overrideWithValue(a),
      rolesRepositoryProvider.overrideWithValue(roles ?? FakeRoles()),
    ],
    child: MaterialApp(theme: buildAppTheme(Brightness.dark), home: home),
  ),
);

void main() {
  // These screens are switched off for release (F-164); the tests cover
  // them for the day they come back.
  setUp(() => Flags.customRoleEditing = true);
  tearDown(() => Flags.customRoleEditing = false);

  test('reading a role', () {
    expect(manager.allows('trips', 'update'), isTrue);
    expect(manager.allows('trips', 'delete'), isFalse);
    expect(manager.reach, 'Trips, Expenses');
    expect(owner.everything, isTrue);
    expect(owner.locked, isTrue);
    expect(owner.reach, 'Everything');
  });

  test('the payload keeps "see" with anything else and drops empties', () {
    expect(
      rolePayload({
        'trips': {'create'},
        'expenses': {},
      }),
      {
        'trips': ['read', 'create'],
      },
    );
  });

  test('role ids as the server wants them', () {
    expect(roleIdFrom('Site Supervisor'), 'site_supervisor');
    expect(roleIdFrom('  2nd shift!! '), 'role_2nd_shift');
  });

  test('only the owner edits roles on the phone', () {
    expect(
      canEditRoles(
        access({
          '*': ['*'],
        }),
      ),
      isTrue,
    );
    expect(
      canEditRoles(
        access({
          'roles': ['read', 'update'],
        }),
      ),
      isFalse,
    );
  });

  testWidgets('a new role from a built-in one, with one more grant', (
    tester,
  ) async {
    final roles = FakeRoles();
    await pump(
      tester,
      RoleEditor(startFrom: [owner, manager]),
      a: access({
        '*': ['*'],
      }),
      roles: roles,
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Name'),
      'Site supervisor',
    );
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    // The owner's everything-grant is never offered to copy.
    expect(find.text('Owner'), findsNothing);
    await tester.tap(find.text('Manager').last);
    await tester.pumpAndSettle();

    final deleteExpenses = find.byKey(const ValueKey('perm-expenses-delete'));
    await tester.scrollUntilVisible(
      deleteExpenses,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(deleteExpenses);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Make the role'));
    await tester.pumpAndSettle();

    final (name, perms) = roles.created.single;
    expect(name, 'Site supervisor');
    expect(perms['trips'], ['read', 'create', 'update']);
    expect(perms['expenses'], ['read', 'delete']);
    expect(perms.containsKey('*'), isFalse);
  });

  testWidgets('the owner role is shown, never editable', (tester) async {
    await pump(
      tester,
      RoleEditor(role: owner),
      a: access({
        '*': ['*'],
      }),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('can do everything'), findsOneWidget);
    expect(find.text('Save'), findsNothing);
  });

  testWidgets('a role editor without the owner grant sees, not changes', (
    tester,
  ) async {
    await pump(
      tester,
      RoleEditor(role: manager),
      a: access({
        'roles': ['read', 'update'],
      }),
    );
    await tester.pumpAndSettle();
    expect(find.text('Save'), findsNothing);
    final chip = tester.widget<FilterChip>(
      find.byKey(const ValueKey('perm-trips-read')),
    );
    expect(chip.selected, isTrue);
    expect(chip.onSelected, isNull);
  });
}
