import 'package:awajahi/core/money/money.dart';
import 'package:awajahi/features/capture/models/payment_split.dart';
import 'package:awajahi/features/trips/models/trip.dart';
import 'package:flutter_test/flutter_test.dart';

/// `POST /payments/split` — one customer payment shared across trips.

Trip trip(String id, {String? party = 'p1', num balance = 0}) => Trip.fromJson({
  'trip_id': id,
  'trip_number': id,
  'status': 4,
  'route': {'origin': 'Nagpur', 'destination': 'Raipur'},
  'amount': 50000,
  'party': party == null ? null : {'party_id': party, 'name': 'Sharma'},
  'pnl': {'balance': balance},
});

Money rs(num r) => Money.fromPaise((r * 100).round());

void main() {
  group('auto allocation', () {
    test('clears each trip in turn', () {
      expect(autoAllocate(rs(70000), [rs(45000), rs(25000)]), [
        rs(45000),
        rs(25000),
      ]);
    });

    test('extra goes on the last trip', () {
      expect(autoAllocate(rs(80000), [rs(45000), rs(25000)]), [
        rs(45000),
        rs(35000),
      ]);
    });

    test('short money leaves later trips at zero', () {
      // splitProblem then refuses it rather than sending a zero line, which
      // the server would silently drop while still counting it.
      expect(autoAllocate(rs(30000), [rs(45000), rs(25000)]), [
        rs(30000),
        Money.zero,
      ]);
    });

    test('a trip owing nothing takes nothing unless it is last', () {
      expect(autoAllocate(rs(1000), [rs(0), rs(-500), rs(0)]), [
        Money.zero,
        Money.zero,
        rs(1000),
      ]);
    });

    test('always adds up to the total', () {
      final shares = autoAllocate(rs(12345.67), [rs(5000), rs(3000), rs(1)]);
      expect(shares.fold<int>(0, (a, s) => a + s.paise), rs(12345.67).paise);
    });
  });

  group('problems', () {
    final a = trip('a', balance: 45000);
    final b = trip('b', balance: 25000);

    test('a matching split is fine', () {
      expect(
        splitProblem(
          total: rs(70000),
          trips: [a, b],
          shares: [rs(45000), rs(25000)],
        ),
        isNull,
      );
    });

    test('one trip is not a split', () {
      expect(
        splitProblem(total: rs(100), trips: [a], shares: [rs(100)]),
        isNotNull,
      );
    });

    test('says how much is left to share out', () {
      expect(
        splitProblem(
          total: rs(70000),
          trips: [a, b],
          shares: [rs(45000), rs(20000)],
        ),
        contains('5,000'),
      );
      expect(
        splitProblem(
          total: rs(70000),
          trips: [a, b],
          shares: [rs(45000), rs(20000)],
        ),
        contains('still to share out'),
      );
    });

    test('says when the shares come to more than was received', () {
      expect(
        splitProblem(
          total: rs(70000),
          trips: [a, b],
          shares: [rs(50000), rs(25000)],
        ),
        contains('more than received'),
      );
    });

    test('a zero line is refused', () {
      expect(
        splitProblem(
          total: rs(100),
          trips: [a, b],
          shares: [rs(100), Money.zero],
        ),
        'Every trip needs an amount',
      );
    });

    test('another customer\'s trip is refused before the server does', () {
      final other = trip('c', party: 'p2', balance: 100);
      expect(
        splitProblem(
          total: rs(200),
          trips: [a, other],
          shares: [rs(100), rs(100)],
        ),
        'Every trip has to be for the same customer',
      );
    });

    test('a trip with no customer cannot anchor a split', () {
      final orphan = trip('d', party: null);
      expect(
        splitProblem(
          total: rs(200),
          trips: [orphan, a],
          shares: [rs(100), rs(100)],
        ),
        contains('no customer'),
      );
    });
  });

  test('body matches what recordSplitPayment reads', () {
    final body = splitPaymentBody(
      partyId: 'p1',
      total: rs(70000.5),
      trips: [trip('a'), trip('b')],
      shares: [rs(45000), rs(25000.5)],
      paymentType: 'upi',
      date: DateTime.utc(2026, 10, 4, 6),
      refNo: '  UTR123 ',
      notes: '',
    );
    expect(body['party_id'], 'p1');
    expect(body['total_amount'], 70000.5);
    expect(body['payment_type'], 'upi');
    expect(body['date'], '2026-10-04T06:00:00.000Z');
    expect(body['ref_no'], 'UTR123');
    expect(body.containsKey('notes'), isFalse);
    expect(body['splits'], [
      {'trip_id': 'a', 'amount': 45000},
      {'trip_id': 'b', 'amount': 25000.5},
    ]);
  });
}
