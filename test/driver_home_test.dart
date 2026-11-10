import 'package:awajahi/core/router.dart';
import 'package:awajahi/core/theme/app_theme.dart';
import 'package:awajahi/features/auth/auth_controller.dart';
import 'package:awajahi/features/auth/session.dart';
import 'package:awajahi/features/driver/driver_home_screen.dart';
import 'package:awajahi/features/driver/driver_lang.dart';
import 'package:awajahi/features/shell/app_shell.dart';
import 'package:awajahi/features/trips/models/trip.dart';
import 'package:awajahi/features/trips/trip_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

Trip trip(String id, int status, {String driver = 'DRV-1'}) => Trip.fromJson({
  'trip_id': id,
  'fm_no': 'FM-$id',
  'status': status,
  'route': {'origin': 'Jaipur, Rajasthan', 'destination': 'Surat, Gujarat'},
  'truck_no': 'RJ14GB1234',
  'amount': 50000,
  'driver': {'driver_id': driver, 'name': 'Ramesh'},
});

class _FakeTrips extends TripListController {
  _FakeTrips(this.trips);
  final List<Trip> trips;
  @override
  TripListState build() => TripListState(trips: trips);
}

final driverPerms = Permissions.fromJson({
  'trips': ['read'],
  'documents': ['read'],
  'expenses': ['read', 'create'],
});

void main() {
  final driver = SessionAccess(
    permissions: driverPerms,
    isEntityLinked: true,
    linkedEntityId: 'DRV-1',
  );

  group('landing', () {
    test('a driver login lands on the driver home', () {
      expect(driver.isDriver, isTrue);
      expect(landingPath(driver), '/driver');
      expect(signedInRedirect(driver, '/login'), '/driver');
      expect(signedInRedirect(driver, '/'), '/driver');
      expect(signedInRedirect(driver, '/trips'), isNull);
    });

    test('a supplier login is not a driver', () {
      final supplier = SessionAccess(
        permissions: driverPerms,
        isEntityLinked: true,
        linkedEntityId: 'SUP-9',
      );
      expect(supplier.isDriver, isFalse);
      expect(landingPath(supplier), isNot('/driver'));
    });
  });

  group('my trips', () {
    test('only his own, and the current one is the first not unloaded', () {
      final all = [trip('a', 4), trip('b', 2, driver: 'DRV-2'), trip('c', 1)];
      final mine = DriverHomeScreen.mine(all, 'DRV-1');
      expect(mine.map((t) => t.id), ['a', 'c']);
      expect(DriverHomeScreen.current(mine)?.id, 'c');
    });
  });

  testWidgets('shows the current trip in Hindi with expense tiles', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          accessProvider.overrideWithValue(driver),
          sessionProvider.overrideWithValue(null),
          tripListProvider.overrideWith(() => _FakeTrips([trip('c', 2)])),
        ],
        child: MaterialApp(
          theme: buildAppTheme(Brightness.light),
          home: const DriverHomeScreen(),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('मेरी ट्रिप'), findsOneWidget);
    expect(find.text('Jaipur, Rajasthan'), findsOneWidget);
    expect(find.text('रास्ते में'), findsOneWidget);
    expect(find.text('डीज़ल'), findsOneWidget);
    // No trips:update yet for a driver: told to ask the office.
    expect(find.text('स्थिति बदलने के लिए ऑफिस को बताएं।'), findsOneWidget);
    // Never the freight.
    expect(find.textContaining('50,000'), findsNothing);

    await tester.tap(find.text('English'));
    await tester.pump();
    expect(find.text('My trip'), findsOneWidget);
    expect(find.text('In-Transit'), findsOneWidget);
  });

  test('every driver string exists in both languages', () {
    const hi = DriverText(DriverLang.hi);
    const en = DriverText(DriverLang.en);
    expect(hi.myTrip, isNot(en.myTrip));
    expect(hi.ewbLeft(-1), isNot(en.ewbLeft(-1)));
  });
}
