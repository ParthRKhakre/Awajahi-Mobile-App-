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
    test('an FM number that already says FM is not prefixed again', () {
      // Tenants commonly number memos FM/2026/0042 or FM-001. Prefixing
      // blindly printed "FM FM/2026/0042", which reads as a broken card.
      for (final n in ['FM/2026/0042', 'FM-001', 'FM 001', 'fm/9', 'FM123']) {
        expect(_trip(fmNo: n).referenceLabel, n, reason: n);
      }
    });

    test('a bare number gains the prefix', () {
      expect(_trip(fmNo: '0042').referenceLabel, 'FM 0042');
      expect(_trip(fmNo: '2026/0042').referenceLabel, 'FM 2026/0042');
    });

    test('a word merely starting with the letters fm still gets it', () {
      // "FMX" is not an FM prefix, it is the start of a word.
      expect(_trip(fmNo: 'FMX-9').referenceLabel, 'FM FMX-9');
    });

    test('a fallback is never labelled FM', () {
      // The trip number is not a freight memo, and saying so would be a claim
      // about a document that does not exist.
      expect(_trip().referenceLabel, 'TRIP-1');
      expect(_trip(tripNumber: null).referenceLabel, 'id-1');
    });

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

  group('milestones', () {
    Trip withMilestones(Object? raw, {int status = 2}) => Trip.fromJson({
      'trip_id': 'id-1',
      'status': status,
      'route': {'origin': 'A', 'destination': 'B'},
      'amount': 1,
      'milestone_dates': raw,
    });

    test('decodes and orders oldest first', () {
      final t = withMilestones([
        {'status': 2, 'at': '2026-08-24T10:38:00Z', 'note': 'In-Transit'},
        {'status': 0, 'at': '2026-08-22T04:00:00Z', 'note': 'Trip created'},
        {'status': 1, 'at': '2026-08-23T06:00:00Z'},
      ]);
      expect(t.milestones.map((m) => m.status.wire).toList(), [0, 1, 2]);
      expect(t.milestones.first.note, 'Trip created');
      expect(t.milestones[1].note, isNull);
    });

    test('statusChangedAt is when the current rung was reached', () {
      final t = withMilestones([
        {'status': 0, 'at': '2026-08-22T04:00:00Z'},
        {'status': 2, 'at': '2026-08-24T10:38:00Z'},
      ]);
      expect(t.statusChangedAt, DateTime.utc(2026, 8, 24, 10, 38));
    });

    test('a re-advanced rung reports the later visit, not the first', () {
      // Reverting pops the entry, but a trip moved back and forward again
      // through a different path can carry two. The later one is where the
      // trip actually is.
      final t = withMilestones([
        {'status': 2, 'at': '2026-08-24T10:00:00Z'},
        {'status': 2, 'at': '2026-08-26T09:00:00Z'},
      ]);
      expect(t.statusChangedAt, DateTime.utc(2026, 8, 26, 9));
    });

    test('a rung never reached has no milestone', () {
      final t = withMilestones([
        {'status': 0, 'at': '2026-08-22T04:00:00Z'},
      ]);
      expect(t.milestoneFor(TripStatus.podReceived), isNull);
    });

    test('an entry with no usable timestamp is dropped, not rendered', () {
      final t = withMilestones([
        {'status': 1, 'at': null},
        {'status': 2, 'at': 'not a date'},
        {'status': 0, 'at': '2026-08-22T04:00:00Z'},
      ]);
      expect(t.milestones, hasLength(1));
      expect(t.milestones.single.status, TripStatus.loading);
    });

    test('a server that sends nothing yields an empty list, not a throw', () {
      expect(withMilestones(null).milestones, isEmpty);
      expect(withMilestones('nonsense').milestones, isEmpty);
      expect(withMilestones([]).statusChangedAt, isNull);
    });
  });
}
