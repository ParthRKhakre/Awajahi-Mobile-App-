import 'package:awajahi/features/trips/models/trip_draft.dart';
import 'package:flutter_test/flutter_test.dart';

/// The lorry -> driver link. `Truck.current_driver_id` has always been in the
/// /trips/availability payload; nothing read it until the create form began
/// offering the driver as soon as the lorry is chosen.
void main() {
  group('lorry carries its usual driver', () {
    test('current_driver_id is decoded onto the option', () {
      final trucks = PickOption.trucks([
        {
          'truck_no': 'MH 12 AB 1234',
          'truck_type': 'Trailer',
          'current_driver_id': 'drv-7',
        },
      ]);
      expect(trucks.single.linkedId, 'drv-7');
    });

    test('a lorry with no usual driver carries null, not an empty string', () {
      final trucks = PickOption.trucks([
        {'truck_no': 'MH 12 AB 1234', 'current_driver_id': null},
        {'truck_no': 'CG 04 EF 9012'},
        {'truck_no': 'AA 01 ZZ 0001', 'current_driver_id': '  '},
      ]);
      for (final t in trucks) {
        expect(t.linkedId, isNull, reason: t.label);
      }
    });

    test('drivers carry no link of their own', () {
      final drivers = PickOption.drivers([
        {'driver_id': 'drv-7', 'name': 'Ramesh', 'contact_number': '98220...'},
      ]);
      expect(drivers.single.linkedId, isNull);
      expect(drivers.single.id, 'drv-7');
    });

    test('the busy flag still survives alongside the link', () {
      final trucks = PickOption.trucks([
        {
          'truck_no': 'MH 12 AB 1234',
          'current_driver_id': 'drv-7',
          'busy': true,
        },
      ]);
      expect(trucks.single.busy, isTrue);
      expect(trucks.single.linkedId, 'drv-7');
    });
  });

  group('draft tracks where the driver came from', () {
    const base = TripDraft();

    test('an inferred driver is flagged as inferred', () {
      final d = base.copyWith(
        truckNo: 'MH 12 AB 1234',
        driverId: 'drv-7',
        driverName: 'Ramesh',
        driverFromLorry: true,
      );
      expect(d.driverFromLorry, isTrue);
    });

    test('choosing by hand clears the flag', () {
      final d = base
          .copyWith(driverId: 'drv-7', driverFromLorry: true)
          .copyWith(driverId: 'drv-9', driverFromLorry: false);
      expect(d.driverId, 'drv-9');
      expect(d.driverFromLorry, isFalse);
    });

    test('clearing the driver cannot leave the flag set', () {
      // Switching ownership clears the driver. A guess about a lorry that is
      // no longer selected must not survive it.
      final d = base
          .copyWith(driverId: 'drv-7', driverFromLorry: true)
          .copyWith(clearDriver: true);
      expect(d.driverId, isNull);
      expect(d.driverFromLorry, isFalse);
    });

    test('the driver stays optional either way', () {
      expect(base.copyWith(truckNo: 'MH 12 AB 1234').step2Done, isTrue);
    });
  });
}
