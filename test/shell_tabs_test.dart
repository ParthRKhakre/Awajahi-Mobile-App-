import 'package:awajahi/features/auth/session.dart';
import 'package:awajahi/features/shell/app_shell.dart';
import 'package:flutter_test/flutter_test.dart';

/// The tab bar calls `goBranch(i)` with the index into [kTabs], so that order
/// has to match the `StatefulShellBranch` order in `core/router.dart`. Nothing
/// in the type system connects the two, and getting it wrong sends every tab
/// to the wrong screen — which is exactly the kind of fault that looks like a
/// routing mystery rather than an off-by-one.
///
/// Reordering [kTabs] fails this test. Reorder the branches in the same commit.
/// Every gate reads a [SessionAccess] now, not a bare permission map.
///
/// Five of the seven roles are staff; driver and supplier are entity-linked by
/// the backend, which refuses to save either membership without a
/// `linked_entity_id`. So the wrapper a fixture gets here is not decoration —
/// it is the same fact the server enforces.
SessionAccess staff(Permissions p) =>
    SessionAccess(permissions: p, isEntityLinked: false);

SessionAccess outside(Permissions p) =>
    SessionAccess(permissions: p, isEntityLinked: true);

void main() {
  group('tab bar', () {
    test('paths are in the branch order the router declares', () {
      expect(kTabs.map((t) => t.path).toList(), [
        '/',
        '/trips',
        '/money',
        '/more',
      ]);
    });

    test('no path is declared twice', () {
      final paths = kTabs.map((t) => t.path).toList();
      expect(paths.toSet(), hasLength(paths.length));
    });

    test('every gate names a resource the backend actually knows', () {
      // A typo here is a tab that silently never renders for anyone — the
      // permission map simply has no such key, so canRead is always false.
      for (final tab in kTabs) {
        for (final resource in tab.requires) {
          expect(
            Res.all,
            contains(resource),
            reason: '${tab.label} is gated on an unknown resource',
          );
        }
      }
    });

    test('Money needs both sides of the ledger', () {
      // `expenses` alone is held by a driver recording diesel and by a
      // dispatcher. Gating the tab on it opened the fleet's cash position to
      // both — the tab is the company overview, not their own entries.
      final money = kTabs.firstWhere((t) => t.path == '/money');
      expect(money.requires, unorderedEquals({Res.invoices, Res.expenses}));
    });

    test('the bar stays at four — Compliance and Challans live on Home', () {
      // A fifth tab crowds every label to roughly 60dp on a 360dp phone.
      // Both sections are reachable from Home cards that have room to carry
      // their own state, which a tab does not.
      expect(kTabs, hasLength(4));
      expect(kTabs.map((t) => t.path), isNot(contains('/compliance')));
      expect(kTabs.map((t) => t.path), isNot(contains('/challans')));
    });

    test('More is always visible, whatever the role', () {
      final more = kTabs.firstWhere((t) => t.path == '/more');
      expect(more.requires, isEmpty);
      expect(more.visibleTo(staff(Permissions.empty)), isTrue);
    });

    test('a role with no permissions still gets a usable bar', () {
      final visible = kTabs
          .where((t) => t.visibleTo(staff(Permissions.empty)))
          .toList();
      expect(visible, isNotEmpty);
      expect(visible.single.path, '/more');
    });
  });

  /// Phase 1 of the driver role. `landingPath` replaced a hard `'/'` in the
  /// router's AuthSignedIn redirect.
  ///
  /// The bar already reflowed correctly for a role with no `dashboard` — that
  /// is the group above. What it could not do was stop the router from sending
  /// that role to the Home branch anyway, which put a driver on a screen full
  /// of denied cards with no tab selected.
  group('landing path', () {
    /// The §2 grant: no dashboard, no invoices, no money anywhere.
    final driver = Permissions.fromJson({
      'trips': ['read', 'update'],
      'expenses': ['read', 'create'],
      'documents': ['read', 'create', 'share'],
      'compliance': ['read'],
      'trucks': ['read'],
      'approvals': ['read'],
    });

    final dispatcher = Permissions.fromJson({
      'trips': ['read', 'create', 'update'],
      'expenses': ['read', 'create'],
      'documents': ['read', 'create', 'share'],
      'trucks': ['read'],
      'drivers': ['read'],
      'parties': ['read'],
    });

    final owner = Permissions.fromJson({
      '*': ['*'],
    });

    /// An outside party, and the row that broke the old money gate: a supplier
    /// reads `invoices` to see the bills it raises on us, and nothing else.
    final supplier = Permissions.fromJson({
      'trips': ['read'],
      'invoices': ['read'],
    });

    test('an owner still lands on Home', () {
      expect(landingPath(staff(owner)), '/');
    });

    test('a driver lands on Trips, not on a Home they cannot read', () {
      expect(driver.canRead(Res.dashboard), isFalse);
      expect(landingPath(outside(driver)), '/trips');
    });

    test('a dispatcher lands on Trips too', () {
      expect(landingPath(staff(dispatcher)), '/trips');
    });

    test('a supplier lands on Trips as well', () {
      expect(landingPath(outside(supplier)), '/trips');
    });

    test('a role with nothing at all lands on More', () {
      // More is ungated, so this is the floor rather than a special case.
      expect(landingPath(staff(Permissions.empty)), '/more');
    });

    test('a role with money but no dashboard lands on Money', () {
      final accounts = Permissions.fromJson({
        'expenses': ['read'],
        'invoices': ['read'],
      });
      expect(landingPath(staff(accounts)), '/money');
    });

    test('neither a driver nor a supplier gets a Money tab', () {
      // Each holds one side of the ledger for a reason of their own — the
      // driver records diesel, the supplier reads its own bills — and neither
      // reason is a claim on the fleet's cash position, which is what that tab
      // opens on.
      final money = kTabs.firstWhere((t) => t.path == '/money');
      expect(driver.canRead(Res.expenses), isTrue);
      expect(supplier.canRead(Res.invoices), isTrue);
      expect(money.visibleTo(outside(driver)), isFalse);
      expect(money.visibleTo(outside(supplier)), isFalse);
    });

    test('an outside party holding both halves still gets no Money tab', () {
      // The case the permission map cannot catch, and the reason the gate is
      // not the map alone. Roles are tenant-defined: nothing stops a customer
      // writing one that hands a supplier both invoices and expenses, and on
      // the map that reads exactly like an accountant.
      final generous = Permissions.fromJson({
        'trips': ['read'],
        'invoices': ['read'],
        'expenses': ['read'],
      });
      final money = kTabs.firstWhere((t) => t.path == '/money');

      expect(money.visibleTo(staff(generous)), isTrue);
      expect(money.visibleTo(outside(generous)), isFalse);
      expect(landingPath(outside(generous)), '/trips');
    });

    test('never returns a tab the role cannot open', () {
      // The property that matters. A path here that the role cannot read is
      // the original bug wearing a different number.
      for (final access in [
        staff(owner),
        outside(driver),
        staff(dispatcher),
        outside(supplier),
        staff(Permissions.empty),
      ]) {
        final path = landingPath(access);
        final tab = kTabs.firstWhere((t) => t.path == path);
        expect(
          tab.visibleTo(access),
          isTrue,
          reason: 'landed on $path, which this role cannot read',
        );
      }
    });

    test('follows kTabs rather than hardcoding a path', () {
      // Reordering the bar must move the landing with it. If this ever needs
      // updating in the same commit as a kTabs reorder, that is the point.
      expect(landingPath(staff(owner)), kTabs.first.path);
    });
  });
}
