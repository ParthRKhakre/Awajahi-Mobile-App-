import 'package:awajahi/features/contacts/models/contact.dart';
import 'package:awajahi/features/contacts/models/telemetry.dart';
import 'package:awajahi/features/contacts/screens/contact_form_screen.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Contact', () {
    test('a customer shows contact_number, which is what Party stores', () {
      final c = Contact.fromJson({
        'party_id': 'P-1',
        'name': 'Shree Cement',
        'contact_number': '9876543210',
        'balance': 0,
      }, ContactKind.customers);
      expect(c.phone, '9876543210');
      expect(c.raw['party_id'], 'P-1');
    });

    test('a driver carries availability, and none when unset', () {
      final on = Contact.fromJson({
        'driver_id': 'DRV-1',
        'name': 'Ramesh',
        'availability_status': 'bench',
      }, ContactKind.drivers);
      expect(on.availability, DriverAvailability.bench);
      final old = Contact.fromJson({
        'driver_id': 'DRV-2',
        'name': 'Suresh',
      }, ContactKind.drivers);
      expect(old.availability, isNull);
    });

    test('a lorry is addressed by its plate', () {
      final l = Contact.fromJson({
        'truck_no': 'MH40AB1234',
        'model': 'Tata 4018',
      }, ContactKind.lorries);
      expect(l.routeId, 'MH40AB1234');
    });
  });

  group('ContactRules', () {
    test('match the server patterns, spaces and dashes ignored', () {
      expect(
        ContactRules.check('98765 43210', ContactRules.phone, 'x'),
        isNull,
      );
      expect(ContactRules.check('12345', ContactRules.phone, 'x'), isNotNull);
      expect(
        ContactRules.check('MH 40 AB 1234', ContactRules.truckNo, 'x'),
        isNull,
      );
      expect(
        ContactRules.check('MH40AB12', ContactRules.truckNo, 'x'),
        isNotNull,
      );
      expect(
        ContactRules.check('27AAPFU0939F1ZV', ContactRules.gstin, 'x'),
        isNull,
      );
      expect(ContactRules.check('ABCDE1234F', ContactRules.pan, 'x'), isNull);
      // Empty is "not given", which is fine for an optional field.
      expect(ContactRules.check('', ContactRules.pan, 'x'), isNull);
    });
  });

  group('Telemetry.fromJson', () {
    test('fuel falls back to level over capacity, as the web does', () {
      final t = Telemetry.fromJson({
        'latest': {
          'receivedAt': '2026-10-14T06:30:00.000Z',
          'primaryFuelLevel': 150,
          'primaryFuelTankCapacity': 400,
          'defLevel': 12,
          'speed': 48,
          'ignitionOn': true,
          'gpsLatitude': 21.14,
          'gpsLongitude': 79.08,
          'odometer': 182345.6,
        },
        'current_trip': {
          'trip_id': 'TRP-1',
          'trip_number': 'T-0179',
          'origin': 'Nagpur',
          'destination': 'Raipur',
          'total_distance_km': 290,
          'distance_covered_km': 120,
          'progress_percent': 41,
        },
      })!;
      expect(t.fuelPercent, 38);
      expect(t.fuelLitres, 150);
      expect(t.defPercent, 12);
      expect(t.moving, isTrue);
      expect(t.hasPosition, isTrue);
      expect(t.trip!.percent, 41);
    });

    test('a device percentage wins over the computed one', () {
      final t = Telemetry.fromJson({
        'latest': {
          'receivedAt': '2026-10-14T06:30:00.000Z',
          'fuelLevelPercent': 72,
          'primaryFuelLevel': 10,
          'primaryFuelTankCapacity': 400,
        },
      })!;
      expect(t.fuelPercent, 72);
    });

    test('no device: no reading, but the trip still comes through', () {
      final t = Telemetry.fromJson({
        'latest': null,
        'current_trip': {
          'trip_id': 'TRP-1',
          'total_distance_km': 0,
          'progress_percent': 0,
        },
      })!;
      expect(t.hasReading, isFalse);
      // No planned distance: no bar, rather than an empty one.
      expect(t.trip!.percent, isNull);
      expect(
        Telemetry.fromJson({'latest': null, 'current_trip': null}),
        isNull,
      );
    });

    test('0,0 is no position', () {
      final t = Telemetry.fromJson({
        'latest': {
          'receivedAt': '2026-10-14T06:30:00.000Z',
          'gpsLatitude': 0,
          'gpsLongitude': 0,
        },
      })!;
      expect(t.hasPosition, isFalse);
    });
  });

  test('DailyStats adds up the harsh events and spots an empty day', () {
    final s = DailyStats.fromJson({
      'running_kms': 312.4,
      'running_hrs': 7.5,
      'fuel_consumed': 98.2,
      'mileage': 3.18,
      'harsh_acc': 2,
      'harsh_break': 3,
      'rash_turns': 1,
      'diesel_theft': 0,
    })!;
    expect(s.harshEvents, 6);
    expect(s.isEmpty, isFalse);
    expect(DailyStats.fromJson({})!.isEmpty, isTrue);
  });

  test('MileageLog newest first, unreadable rows dropped', () {
    final logs = MileageLog.decodeAll([
      {
        'log_id': 'A',
        'date': '2026-10-01',
        'odometer_reading': 1000,
        'litres': 100,
      },
      {
        'log_id': 'B',
        'date': '2026-10-10',
        'odometer_reading': 1400,
        'litres': 110,
        'computed_kmpl': 4,
      },
      {'log_id': 'C', 'litres': 5},
    ]);
    expect(logs.map((l) => l.id), ['B', 'A']);
    expect(logs.first.kmpl, 4);
  });
}
