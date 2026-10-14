import 'package:awajahi/core/money/money.dart';
import 'package:awajahi/features/trips/models/trip.dart';
import 'package:flutter_test/flutter_test.dart';

/// `GET /trips` returns an aggregation, not a plain model read: the four
/// contact lookups come back as `null` rather than an empty object, and the
/// pnl block is computed in the pipeline. Status is an integer on the wire.

Map<String, dynamic> tripJson({
  Object? id = 'trip-1',
  Object? number = 'AWJ-2026-0184',
  Object? status = 2,
  String origin = 'Nagpur',
  String destination = 'Raipur',
  Object? amount = 68000,
  Map<String, dynamic>? pnl,
  Object? party = const {'party_id': 'p1', 'name': 'Sharma Transport Co.'},
  Object? driver,
  Object? supplier,
  Object? truckNo = 'MH 12 AB 1234',
  Object? lr,
  Object? start,
  Object? ownership,
  Object? weight,
  bool invoice = false,
}) => {
  'trip_id': id,
  'trip_number': number,
  'status': status,
  'route': {'origin': origin, 'destination': destination},
  'amount': amount,
  'pnl':
      pnl ??
      {
        'charges_to_bill': 4500,
        'charges_not_to_bill': 0,
        'total_payments': 40000,
        'balance': 32500,
      },
  'party': party,
  'driver': driver,
  'supplier': supplier,
  'truck_no': truckNo,
  'lr': lr,
  'start_date': start,
  'ownership_mode': ownership,
  'guaranteed_weight': weight,
  'invoice': invoice,
};

void main() {
  group('status ladder', () {
    test('decodes the integer the wire actually sends', () {
      expect(TripStatus.from(0), TripStatus.loading);
      expect(TripStatus.from(2), TripStatus.inTransit);
      expect(TripStatus.from(5), TripStatus.podReceived);
    });

    test('an out-of-range or junk code holds at the start, never crashes', () {
      // Showing a trip as further along than it is would be worse than
      // showing it as not started.
      expect(TripStatus.from(9), TripStatus.loading);
      expect(TripStatus.from(-1), TripStatus.loading);
      expect(TripStatus.from(null), TripStatus.loading);
      expect(TripStatus.from('nonsense'), TripStatus.loading);
    });

    test('a numeric string still decodes — Mongo has sent both', () {
      expect(TripStatus.from('3'), TripStatus.unloading);
    });

    test('active means anything before the truck has unloaded', () {
      expect(TripStatus.loading.isActive, isTrue);
      expect(TripStatus.unloading.isActive, isTrue);
      expect(TripStatus.unloaded.isActive, isFalse);
      expect(TripStatus.podReceived.isActive, isFalse);
    });

    test('next is exactly one rung, and runs out at the top', () {
      expect(TripStatus.loading.next, TripStatus.loaded);
      expect(TripStatus.unloaded.next, TripStatus.podReceived);
      expect(TripStatus.podReceived.next, isNull);
    });

    test('every rung has a button label that says what happens', () {
      for (final s in TripStatus.values) {
        expect(s.advanceLabel, isNotEmpty);
      }
      expect(TripStatus.loading.advanceLabel, 'Mark loaded');
      expect(TripStatus.unloaded.advanceLabel, 'POD received');
    });
  });

  group('trip decode', () {
    test('reads the six facts the list card shows', () {
      final t = Trip.fromJson(tripJson());
      expect(t.number, 'AWJ-2026-0184');
      expect(t.status, TripStatus.inTransit);
      expect(t.route, 'Nagpur  →  Raipur');
      expect(t.truckNo, 'MH 12 AB 1234');
      expect(t.party!.name, 'Sharma Transport Co.');
      expect(t.freight, Money.fromRupees(68000));
    });

    test('freight is rupees — Trip.amount, not amount_paise', () {
      final t = Trip.fromJson(tripJson(amount: 68000));
      expect(t.freight.format(), '₹68,000');
    });

    test('a missing trip_number falls back to the id, never blank', () {
      final t = Trip.fromJson(tripJson(number: null));
      expect(t.number, 'trip-1');
      final u = Trip.fromJson(tripJson(number: ''));
      expect(u.number, 'trip-1');
    });

    test('the four lookups are null when the row is missing', () {
      final t = Trip.fromJson(
        tripJson(party: null, driver: null, supplier: null),
      );
      expect(t.party, isNull);
      expect(t.driver, isNull);
      expect(t.supplier, isNull);
    });

    test('a lookup that came back nameless counts as missing', () {
      // An aggregation can produce {party_id: 'x'} with no name; a card
      // rendering an empty string reads as a broken row.
      final t = Trip.fromJson(
        tripJson(party: {'party_id': 'p1', 'name': '  '}),
      );
      expect(t.party, isNull);
    });

    test('a hired lorry is distinguishable', () {
      expect(Trip.fromJson(tripJson(ownership: 'supplier')).isHired, isTrue);
      expect(Trip.fromJson(tripJson(ownership: 'self')).isHired, isFalse);
      expect(Trip.fromJson(tripJson(ownership: null)).isHired, isFalse);
    });

    test('a half-known route still renders without a stray arrow', () {
      final t = Trip.fromJson(tripJson(destination: ''));
      expect(t.route, 'Nagpur');
    });

    test('an unparseable date is null rather than the epoch', () {
      expect(Trip.fromJson(tripJson(start: 'not a date')).startDate, isNull);
      expect(Trip.fromJson(tripJson(start: null)).startDate, isNull);
    });
  });

  group('pnl', () {
    test('decodes the aggregation block', () {
      final t = Trip.fromJson(tripJson());
      expect(t.pnl.chargesToBill, Money.fromRupees(4500));
      expect(t.pnl.payments, Money.fromRupees(40000));
      expect(t.pnl.balance, Money.fromRupees(32500));
    });

    test('Decimal128 sums arriving as Strings decode the same', () {
      // $sum over a Decimal128 charge amount serialises to a String.
      final t = Trip.fromJson(
        tripJson(
          pnl: {
            'charges_to_bill': '4500.50',
            'charges_not_to_bill': '0',
            'total_payments': '40000.00',
            'balance': '32500.50',
          },
        ),
      );
      expect(t.pnl.chargesToBill.format(), '₹4,500.50');
      expect(t.pnl.balance.format(), '₹32,500.50');
    });

    test('a missing pnl block is zero, not a crash', () {
      final t = Trip.fromJson(tripJson(pnl: null)..remove('pnl'));
      expect(t.pnl.balance, Money.zero);
      expect(t.hasBalance, isFalse);
    });

    test('the receipt adds up: billable minus received minus deducted', () {
      // The detail screen sums what is on screen rather than trusting
      // balance, so the two must agree for a well-formed row.
      final t = Trip.fromJson(
        tripJson(
          pnl: {
            'charges_to_bill': 4500,
            'charges_not_to_bill': 2000,
            'total_payments': 40000,
            'balance': 30500,
          },
        ),
      );
      final billable = t.freight.paise + t.pnl.chargesToBill.paise;
      final due =
          billable - t.pnl.payments.paise - t.pnl.chargesNotToBill.paise;
      expect(Money.fromPaise(due), t.pnl.balance);
    });

    test('a settled trip has no balance', () {
      final t = Trip.fromJson(
        tripJson(
          pnl: {
            'charges_to_bill': 0,
            'charges_not_to_bill': 0,
            'total_payments': 68000,
            'balance': 0,
          },
        ),
      );
      expect(t.hasBalance, isFalse);
    });

    test('an overpaid trip goes negative rather than clamping', () {
      final t = Trip.fromJson(
        tripJson(
          pnl: {
            'charges_to_bill': 0,
            'charges_not_to_bill': 0,
            'total_payments': 70000,
            'balance': -2000,
          },
        ),
      );
      expect(t.pnl.balance.paise, lessThan(0));
      expect(t.hasBalance, isTrue);
    });
  });

  group('page', () {
    Map<String, dynamic> page(List rows, {int total = 40, int p = 1}) => {
      'trips': rows,
      'total': total,
      'page': p,
      'limit': 20,
    };

    test('decodes the envelope the service returns', () {
      final r = TripPage.fromJson(page([tripJson(), tripJson(id: 't2')]));
      expect(r.trips.length, 2);
      expect(r.total, 40);
      expect(r.page, 1);
    });

    test('rows with no id are dropped rather than drawn blank', () {
      final r = TripPage.fromJson(
        page([tripJson(), tripJson(id: null)..remove('trip_id'), 'garbage']),
      );
      expect(r.trips.length, 1);
    });

    test('more pages exist while fewer rows have been seen than the total', () {
      final r = TripPage.fromJson(page([tripJson()], total: 40));
      expect(r.hasMoreAfter(20), isTrue);
      expect(r.hasMoreAfter(40), isFalse);
    });

    test('an empty page ends the scroll even if the total disagrees', () {
      // Rows deleted between two fetches leave total stale; trusting it alone
      // would spin forever on an empty page.
      final r = TripPage.fromJson(page([], total: 40));
      expect(r.hasMoreAfter(3), isFalse);
    });

    test('a malformed payload yields an empty page, not a throw', () {
      expect(TripPage.fromJson(null).trips, isEmpty);
      expect(TripPage.fromJson('nope').trips, isEmpty);
      expect(TripPage.fromJson({'trips': 'not a list'}).trips, isEmpty);
    });
  });

  group('filters', () {
    test(
      'each chip maps to exactly one query value the server understands',
      () {
        expect(TripFilter.active.wire, 'active');
        expect(TripFilter.completed.wire, 'completed');
        expect(TripFilter.inTransit.wire, '2');
        // All omits the parameter entirely rather than sending an empty string,
        // which the controller would treat as a status of NaN.
        expect(TripFilter.all.wire, isNull);
      },
    );

    test(
      'rung-backed chips carry their status so the row reads as one ramp',
      () {
        expect(TripFilter.inTransit.rung, TripStatus.inTransit);
        expect(TripFilter.completed.rung, TripStatus.podReceived);
        expect(TripFilter.active.rung, isNull);
        expect(TripFilter.all.rung, isNull);
      },
    );
  });

  /// 0.9.10. The create form has always sent `guaranteed_weight` and nothing
  /// read it back, so a trip booked on a phone showed its weight nowhere. The
  /// field was on the wire the whole time — `listTripsEnriched` ends in
  /// `$addFields` with no `$project`, so the document is returned whole.
  group('guaranteed weight', () {
    test('is read back off the trip', () {
      expect(
        Trip.fromJson(tripJson(weight: '25 MT')).guaranteedWeight,
        '25 MT',
      );
    });

    test('stays the text the fleet typed', () {
      // A String on the server too. "25 MT" and "25" are both ordinary, and
      // parsing either into a number would have the app inventing a unit
      // nobody entered.
      expect(Trip.fromJson(tripJson(weight: '25')).guaranteedWeight, '25');
      expect(
        Trip.fromJson(tripJson(weight: '18.5 tonnes')).guaranteedWeight,
        '18.5 tonnes',
      );
    });

    test('absent and empty both read as no weight', () {
      // An older server omits it; the create form sends the key only when it
      // is filled in. Neither should put an empty row on the details card.
      expect(Trip.fromJson(tripJson()).guaranteedWeight, isNull);
      expect(Trip.fromJson(tripJson(weight: '')).guaranteedWeight, isNull);
    });
  });

  /// `GET /trips/:id` adds `document_count` — trip documents plus freight
  /// memos naming the trip. The list endpoint does not send it at all.
  group('document count', () {
    test('is read off the detail response', () {
      expect(
        Trip.fromJson({...tripJson(), 'document_count': 3}).documentCount,
        3,
      );
      expect(
        Trip.fromJson({...tripJson(), 'document_count': 0}).documentCount,
        0,
      );
    });

    test('absent stays unknown rather than zero', () {
      // A list row has never been asked. Reading it as 0 would hide the badge
      // for the right reason by accident and say "no papers" for the wrong one.
      expect(Trip.fromJson(tripJson()).documentCount, isNull);
    });

    test('junk is unknown, not a count', () {
      expect(
        Trip.fromJson({...tripJson(), 'document_count': 'x'}).documentCount,
        isNull,
      );
      expect(
        Trip.fromJson({...tripJson(), 'document_count': -1}).documentCount,
        isNull,
      );
      expect(
        Trip.fromJson({...tripJson(), 'document_count': '4'}).documentCount,
        4,
      );
    });
  });
}
