import 'package:awajahi/features/trips/models/cities.dart';
import 'package:awajahi/features/trips/models/trip.dart';
import 'package:flutter_test/flutter_test.dart';

/// What a trip is called on screen, and the city suggestions behind From/To.

Trip _trip({Object? fmNo, Object? tripNumber = 'TRIP-1', String id = 'id-1'}) =>
    Trip.fromJson({
      'trip_id': id,
      'trip_number': tripNumber,
      'fm_no': fmNo,
      'status': 0,
      'route': {'origin': 'Nagpur', 'destination': 'Raipur'},
      'amount': 50000,
    });

void main() {
  group('reference', () {
    test('the FM number wins when the server sends one', () {
      final t = _trip(fmNo: 'FM/2026/0042');
      expect(t.fmNo, 'FM/2026/0042');
      expect(t.reference, 'FM/2026/0042');
      expect(t.hasFmNo, isTrue);
    });

    test('camelCase fm_no is read too', () {
      final t = Trip.fromJson({
        'trip_id': 'id-1',
        'fmNo': 'FM-9',
        'status': 0,
        'route': {'origin': 'A', 'destination': 'B'},
        'amount': 1,
      });
      expect(t.reference, 'FM-9');
    });

    test('falls back to the trip number, and says it is not an FM', () {
      final t = _trip();
      expect(t.hasFmNo, isFalse);
      expect(t.reference, 'TRIP-1');
    });

    test('an empty or blank fm_no is not an FM number', () {
      expect(_trip(fmNo: '').hasFmNo, isFalse);
      expect(_trip(fmNo: '   ').hasFmNo, isFalse);
      expect(_trip(fmNo: '   ').reference, 'TRIP-1');
    });

    test('falls all the way back to the id rather than rendering blank', () {
      final t = _trip(tripNumber: null);
      expect(t.reference, 'id-1');
      expect(t.reference, isNotEmpty);
    });

    test('a server that never sends fm_no behaves exactly as before', () {
      final t = Trip.fromJson({
        'trip_id': 'id-1',
        'trip_number': 'AWJ-2026-0182',
        'status': 2,
        'route': {'origin': 'A', 'destination': 'B'},
        'amount': 1,
      });
      expect(t.fmNo, isNull);
      expect(t.reference, t.number);
    });
  });

  group('cities', () {
    test('the list has no duplicates and no blanks', () {
      expect(kIndianCities.toSet(), hasLength(kIndianCities.length));
      expect(kIndianCities.where((c) => c.trim().isEmpty), isEmpty);
    });

    test('covers the corridors the app fixtures use', () {
      for (final city in ['Nagpur', 'Raipur', 'Mumbai', 'Delhi']) {
        expect(kIndianCities, contains(city));
      }
    });
  });
}
