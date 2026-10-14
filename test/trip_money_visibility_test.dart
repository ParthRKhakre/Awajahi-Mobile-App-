import 'package:awajahi/core/theme/app_theme.dart';
import 'package:awajahi/features/auth/auth_controller.dart';
import 'package:awajahi/features/auth/session.dart';
import 'package:awajahi/features/trips/models/trip.dart';
import 'package:awajahi/features/trips/widgets/trip_bits.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// Phase 2 of the driver role — freight and P&L gated on the role.
///
/// A decode test cannot catch what this catches. When the server omits
/// `amount` and `pnl` for a role that may not see them, `Money.from(null)`
/// returns zero and `TripPnl.fromJson` of a missing map returns
/// `TripPnl.zero`, so the payload decodes perfectly and the card then renders
/// a confident **₹0** — telling a driver his trip is worth nothing rather
/// than telling him it is none of his business.
///
/// So the assertion has to be made against rendered pixels, on a permission
/// map, not against a decoded value.

/// The §2 grant. No `dashboard`, no `invoices`, no money anywhere.
final driver = Permissions.fromJson({
  'trips': ['read', 'update'],
  'expenses': ['read', 'create'],
  'documents': ['read', 'create', 'share'],
  'compliance': ['read'],
  'trucks': ['read'],
  'approvals': ['read'],
});

/// Runs trips all day and must not see the rate they moved at.
final dispatcher = Permissions.fromJson({
  'trips': ['read', 'create', 'update'],
  'expenses': ['read', 'create'],
  'trucks': ['read'],
  'parties': ['read'],
});

final owner = Permissions.fromJson({
  '*': ['*'],
});

/// The Manager row of the seeded matrix, trimmed to the resources this file
/// cares about. Reads invoices, and runs the spending — both sides.
final manager = Permissions.fromJson({
  'dashboard': ['read'],
  'trips': ['read', 'create', 'update'],
  'expenses': ['read', 'create', 'update'],
  'invoices': ['read'],
});

/// The Accountant row. The money role proper.
final accountant = Permissions.fromJson({
  'dashboard': ['read'],
  'trips': ['read'],
  'invoices': ['read', 'create', 'update', 'export'],
  'expenses': ['read', 'create', 'update', 'export'],
  'reports': ['read', 'export'],
});

/// The Supplier row, and the reason this gate needs both sides.
///
/// A supplier is an outside party — we hire its lorry and we pay it — holding
/// `invoices:read` so it can see the bills it raises on us. On `invoices`
/// alone it was shown the freight we billed our customer and the P&L of every
/// trip it carried: our margin on that supplier, in the supplier's own app.
final supplier = Permissions.fromJson({
  'trips': ['read'],
  'invoices': ['read'],
});

/// What `GET /trips` sends a role that may see the money.
Map<String, dynamic> fullTrip() => {
  'trip_id': 'trip-1',
  'trip_number': 'AWJ-2026-0184',
  'fm_no': 'FM/2026/0042',
  'status': 2,
  'route': {'origin': 'Nagpur', 'destination': 'Raipur'},
  'amount': 68000,
  'pnl': {
    'charges_to_bill': 4500,
    'charges_not_to_bill': 0,
    'total_payments': 40000,
    'balance': 32500,
  },
  'party': {'party_id': 'p1', 'name': 'Sharma Transport Co.'},
  'driver': {'driver_id': 'drv-7', 'name': 'Ravi Kumar'},
  'truck_no': 'MH 12 AB 1234',
};

/// What BE-15 will send an entity-linked role: no amount, no pnl, no party.
Map<String, dynamic> projectedTrip() => {
  'trip_id': 'trip-1',
  'trip_number': 'AWJ-2026-0184',
  'fm_no': 'FM/2026/0042',
  'status': 2,
  'route': {'origin': 'Nagpur', 'destination': 'Raipur'},
  'driver': {'driver_id': 'drv-7', 'name': 'Ravi Kumar'},
  'truck_no': 'MH 12 AB 1234',
};

/// Every gate reads a [SessionAccess]. Driver and supplier memberships are
/// entity-linked by the backend — `models/User.js` refuses to save either
/// without a `linked_entity_id` — so wrapping those fixtures in [outside] is
/// the same fact the server enforces, not a test convenience.
SessionAccess staff(Permissions p) =>
    SessionAccess(permissions: p, isEntityLinked: false);

SessionAccess outside(Permissions p) =>
    SessionAccess(permissions: p, isEntityLinked: true);

Future<void> pumpCard(
  WidgetTester tester,
  Permissions perms,
  Map<String, dynamic> json, {
  bool entityLinked = false,
}) => tester.pumpWidget(
  ProviderScope(
    overrides: [
      permissionsProvider.overrideWithValue(perms),
      accessProvider.overrideWithValue(
        SessionAccess(permissions: perms, isEntityLinked: entityLinked),
      ),
    ],
    child: MaterialApp(
      theme: buildAppTheme(Brightness.dark),
      home: Scaffold(
        body: TripCard(trip: Trip.fromJson(json), onTap: () {}),
      ),
    ),
  ),
);

/// Every money figure on this card is a plain `Text`, so no `findRichText` is
/// needed — and the route line, which is the one `Text.rich` on the card,
/// never contains a rupee sign to confuse this either way.
Finder rupees() => find.textContaining('₹');

void main() {
  group('the money rule', () {
    test('an owner can', () {
      expect(staff(owner).canSeeMoney, isTrue);
    });

    test('a manager can', () {
      expect(staff(manager).canSeeMoney, isTrue);
    });

    test('an accountant can', () {
      expect(staff(accountant).canSeeMoney, isTrue);
    });

    test('a supplier cannot, despite reading invoices', () {
      // The row this rule exists for. `invoices:read` is how a supplier sees
      // its own bills; it is not permission to see our margin on it.
      expect(supplier.can(Res.invoices, Act.read), isTrue);
      expect(staff(supplier).canSeeMoney, isFalse);
    });

    test('a driver cannot', () {
      expect(staff(driver).canSeeMoney, isFalse);
    });

    test('a dispatcher cannot, despite full trip access', () {
      // The point of the whole helper: trips:read is not the money gate.
      expect(dispatcher.can(Res.trips, Act.read), isTrue);
      expect(dispatcher.can(Res.trips, Act.update), isTrue);
      expect(staff(dispatcher).canSeeMoney, isFalse);
    });

    test('one side of the ledger is never enough', () {
      // Stated as the property rather than role by role, so a new role that
      // holds half of it inherits the answer instead of a new bug.
      final invoicesOnly = Permissions.fromJson({
        'invoices': ['read'],
      });
      final expensesOnly = Permissions.fromJson({
        'expenses': ['read', 'create'],
      });
      expect(staff(invoicesOnly).canSeeMoney, isFalse);
      expect(staff(expensesOnly).canSeeMoney, isFalse);
      expect(
        staff(
          Permissions.fromJson({
            'invoices': ['read'],
            'expenses': ['read'],
          }),
        ).canSeeMoney,
        isTrue,
      );
    });

    test('a role with nothing cannot', () {
      expect(staff(Permissions.empty).canSeeMoney, isFalse);
    });

    test('an outside party cannot, whatever the map says', () {
      // Roles are tenant-defined. Nothing stops a customer writing one that
      // hands a supplier both invoices and expenses, and on the map that reads
      // exactly like an accountant — so the map cannot be the whole gate.
      final generous = Permissions.fromJson({
        'trips': ['read'],
        'invoices': ['read'],
        'expenses': ['read'],
      });

      expect(generous.grantsMoney, isTrue);
      expect(staff(generous).canSeeMoney, isTrue);
      expect(outside(generous).canSeeMoney, isFalse);
    });

    test('the map half is separate from the gate', () {
      // `grantsMoney` deliberately does not know about the entity link, and
      // there is no `canSeeMoney` on Permissions, so a call site cannot reach
      // for the weaker answer by accident.
      expect(owner.grantsMoney, isTrue);
      expect(supplier.grantsMoney, isFalse);
      expect(driver.grantsMoney, isFalse);
    });
  });

  group('trip card', () {
    testWidgets('shows freight and balance to an owner', (tester) async {
      await pumpCard(tester, owner, fullTrip());

      expect(find.text('Freight'), findsOneWidget);
      expect(find.text('Balance'), findsOneWidget);
      expect(rupees(), findsWidgets);
    });

    testWidgets('shows a driver no rupee figure at all', (tester) async {
      await pumpCard(tester, driver, fullTrip(), entityLinked: true);

      expect(rupees(), findsNothing);
      expect(find.text('Freight'), findsNothing);
      expect(find.text('Balance'), findsNothing);
    });

    testWidgets('hides it from a dispatcher too', (tester) async {
      await pumpCard(tester, dispatcher, fullTrip());

      expect(rupees(), findsNothing);
    });

    testWidgets('hides it from a supplier, who is not in the company at all', (
      tester,
    ) async {
      // Rendered against the *full* payload on purpose. BE-15 is not live, so
      // the server still sends a supplier every figure; the card is the only
      // thing standing between it and our margin.
      await pumpCard(tester, supplier, fullTrip(), entityLinked: true);

      expect(rupees(), findsNothing);
      expect(find.text('Freight'), findsNothing);
      expect(find.text('Balance'), findsNothing);

      // Still a usable trip card, which is the whole reason a supplier has a
      // login: it can see the load it is carrying.
      expect(find.text('MH 12 AB 1234'), findsOneWidget);
    });

    testWidgets('hides it from an outsider the map would have let through', (
      tester,
    ) async {
      // The tenant-defined role from the rule group, rendered. This is the one
      // a decode test, a permission test and a careful reviewer all miss: the
      // map says accountant, the membership says supplier.
      await pumpCard(
        tester,
        Permissions.fromJson({
          'trips': ['read'],
          'invoices': ['read'],
          'expenses': ['read'],
        }),
        fullTrip(),
        entityLinked: true,
      );

      expect(rupees(), findsNothing);
      expect(find.text('Freight'), findsNothing);
    });

    testWidgets('still shows it to an accountant', (tester) async {
      await pumpCard(tester, accountant, fullTrip());

      expect(find.text('Freight'), findsOneWidget);
      expect(rupees(), findsWidgets);
    });

    testWidgets('a driver still gets the trip itself', (tester) async {
      // Gating money must not gut the card: the plate, the route, the memo
      // number and the rung are what a driver opens the app for.
      await pumpCard(tester, driver, projectedTrip(), entityLinked: true);

      expect(find.text('MH 12 AB 1234'), findsOneWidget);
      expect(find.text('FM/2026/0042'), findsOneWidget);
      expect(find.text('In-Transit'), findsOneWidget);

      // The route is one Text.rich span, so read it off the widget rather
      // than through a text finder — same approach as route_line_test.
      final route = tester.widget<RouteLine>(find.byType(RouteLine));
      expect(route.origin, 'Nagpur');
      expect(route.destination, 'Raipur');
    });

    testWidgets('the projected payload alone is not the gate', (tester) async {
      // This is the trap, pinned. Same payload BE-15 sends a driver, rendered
      // for a role that may see money: it decodes to a valid zero and the card
      // states it as fact. Nothing about the payload says "hidden" — which is
      // why the gate is the permission and never the value.
      await pumpCard(tester, owner, projectedTrip());

      expect(find.text('Freight'), findsOneWidget);
      expect(find.text('₹0'), findsWidgets);
    });

    testWidgets('a genuine zero still shows for a role that may see it', (
      tester,
    ) async {
      // The other side of it: a settled trip really is ₹0 balance, and an
      // owner must still see that rather than have it mistaken for hidden.
      await pumpCard(tester, owner, {
        ...fullTrip(),
        'amount': 0,
        'pnl': {
          'charges_to_bill': 0,
          'charges_not_to_bill': 0,
          'total_payments': 0,
          'balance': 0,
        },
      });

      expect(find.text('Freight'), findsOneWidget);
      expect(rupees(), findsWidgets);
    });
  });
}
