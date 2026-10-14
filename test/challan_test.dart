import 'package:awajahi/features/challan/models/challan.dart';
import 'package:flutter_test/flutter_test.dart';

/// `Truck.data.challans` is `[Schema.Types.Mixed]` — no schema, no validation,
/// whatever the compliance provider happened to return. These tests pin the
/// decoding against the shapes actually seen, and against the ways it can fail.
void main() {
  _rollupSuite();

  group('provider dates are day-first', () {
    test('12/02/2025 02:58 is 12 February, not 2 December', () {
      final d = Challan.parseProviderDate('12/02/2025 02:58');
      expect(d, isNotNull);
      expect(d!.day, 12);
      expect(d.month, 2);
      expect(d.year, 2025);
    });

    test('a bare day-first date with no time', () {
      final d = Challan.parseProviderDate('05/09/2026')!;
      expect((d.day, d.month, d.year), (5, 9, 2026));
    });

    test('an ISO date is read year-first', () {
      final d = Challan.parseProviderDate('2026-08-14')!;
      expect((d.day, d.month, d.year), (14, 8, 2026));
    });

    test('DateTime.parse would get the provider format wrong', () {
      // The exact reason this helper exists.
      expect(DateTime.tryParse('12/02/2025 02:58'), isNull);
      expect(Challan.parseProviderDate('12/02/2025 02:58'), isNotNull);
    });

    test('junk and absence are null, never an exception', () {
      expect(Challan.parseProviderDate(null), isNull);
      expect(Challan.parseProviderDate(''), isNull);
      expect(Challan.parseProviderDate('not a date'), isNull);
      expect(Challan.parseProviderDate('99/99/9999'), isNull);
    });
  });

  group('unpaid matching mirrors the web app exactly', () {
    Challan withStatus(String? s) =>
        Challan.fromJson({'challan_number': 'X1', 'status': s});

    test('all four unpaid words', () {
      for (final s in ['unpaid', 'pending', 'due', 'outstanding']) {
        expect(withStatus(s).isUnpaid, isTrue, reason: s);
      }
    });

    test('case and surrounding space do not matter', () {
      expect(withStatus('  PENDING  ').isUnpaid, isTrue);
      expect(withStatus('Unpaid').isUnpaid, isTrue);
    });

    test('anything else is paid', () {
      expect(withStatus('Paid').isUnpaid, isFalse);
      expect(withStatus('Disposed').isUnpaid, isFalse);
    });

    test('a missing status is neither unpaid nor paid', () {
      // It is not counted as owing money, and it is not put in the paid
      // history either — inventing a state from an absent field is how a
      // fleet owner ends up with a total that does not match the web app.
      expect(withStatus(null).isUnpaid, isFalse);
      expect(withStatus(null).isPaid, isFalse);
      expect(withStatus('').isPaid, isFalse);
    });
  });

  group('field decoding is forgiving', () {
    test('reads the provider spelling and the British one', () {
      expect(
        Challan.fromJson({'offense': 'Over-speeding'}).offence,
        'Over-speeding',
      );
      expect(
        Challan.fromJson({'offence': 'Signal jump'}).offence,
        'Signal jump',
      );
    });

    test('amount arrives as a string or a number', () {
      expect(Challan.fromJson({'amount': 16000}).amount.format(), '₹16,000');
      expect(
        Challan.fromJson({'amount': '16000.00'}).amount.format(),
        '₹16,000',
      );
      expect(Challan.fromJson({'amount': '2,000'}).amount.format(), '₹2,000');
    });

    test('an unparseable amount degrades to zero rather than throwing', () {
      expect(
        Challan.fromJson({
          'challan_number': 'X',
          'amount': 'N/A',
        }).amount.isZero,
        isTrue,
      );
    });

    test('alternate key spellings', () {
      final c = Challan.fromJson({
        'challan_no': 'CH99',
        'challan_date': '01/07/2026',
        'violation': 'Overloading',
        'fine_amount': 5000,
      });
      expect(c.number, 'CH99');
      expect(c.offence, 'Overloading');
      expect(c.amount.format(), '₹5,000');
      expect(c.date!.month, 7);
    });

    test('the raw record is kept so an unknown field is still recoverable', () {
      final c = Challan.fromJson({'challan_number': 'X', 'future_field': 42});
      expect(c.raw['future_field'], 42);
    });

    test('an empty record is flagged undecodable, not rendered', () {
      expect(Challan.fromJson({}).isUndecodable, isTrue);
      expect(Challan.fromJson({'status': 'Pending'}).isUndecodable, isTrue);
      expect(Challan.fromJson({'challan_number': 'X'}).isUndecodable, isFalse);
    });
  });

  group('truck decoding', () {
    Map<String, dynamic> truck({
      String no = 'MH 12 AB 1234',
      String? chassis = 'MAT448067P9C',
      String? engine = '40M8C1234567',
      List<Map<String, dynamic>>? challans,
      Object? pendingAmount,
      int pendingCount = 0,
      String? lastChecked,
    }) => {
      'truck_no': no,
      'data': {
        'chassis': chassis,
        'engine': engine,
        'challans': challans ?? const [],
        'challan_pending_count': pendingCount,
        'challan_total_pending_amount': pendingAmount ?? 0,
        'challan_last_checked': lastChecked,
      },
    };

    test('a lorry without chassis or engine cannot be checked at all', () {
      // GET /api/compliance/challan/:truckNo passes both to the provider.
      expect(
        TruckChallans.fromTruckJson(truck(chassis: null)).needsIdentity,
        isTrue,
      );
      expect(
        TruckChallans.fromTruckJson(truck(engine: '')).needsIdentity,
        isTrue,
      );
      expect(TruckChallans.fromTruckJson(truck()).needsIdentity, isFalse);
    });

    test('never checked is distinct from checked-and-clear', () {
      final never = TruckChallans.fromTruckJson(truck());
      expect(never.neverChecked, isTrue);
      expect(
        never.isClear,
        isFalse,
        reason: 'unknown is not the same as clear',
      );

      final clear = TruckChallans.fromTruckJson(
        truck(lastChecked: DateTime.now().toUtc().toIso8601String()),
      );
      expect(clear.neverChecked, isFalse);
      expect(clear.isClear, isTrue);
    });

    test('staleness follows the 30-day server cache', () {
      final fresh = DateTime.now().toUtc().subtract(const Duration(days: 6));
      final old = DateTime.now().toUtc().subtract(const Duration(days: 34));
      expect(
        TruckChallans.fromTruckJson(
          truck(lastChecked: fresh.toIso8601String()),
        ).isStale,
        isFalse,
      );
      expect(
        TruckChallans.fromTruckJson(
          truck(lastChecked: old.toIso8601String()),
        ).isStale,
        isTrue,
      );
    });

    test('undecodable challan rows are dropped, the rest survive', () {
      final t = TruckChallans.fromTruckJson(
        truck(
          challans: [
            {'challan_number': 'A', 'status': 'Pending', 'amount': 2000},
            {}, // provider sent an empty object
            {'challan_number': 'B', 'status': 'Paid', 'amount': 1000},
          ],
        ),
      );
      expect(t.challans.length, 2);
      expect(t.unpaid.length, 1);
      expect(t.paid.length, 1);
    });

    test('a non-list challans field does not blow up the lorry', () {
      final t = TruckChallans.fromTruckJson({
        'truck_no': 'MH 12 AB 1234',
        'data': {'challans': 'unexpected'},
      });
      expect(t.challans, isEmpty);
      expect(t.truckNo, 'MH 12 AB 1234');
    });

    test('a truck with no data block at all', () {
      final t = TruckChallans.fromTruckJson({'truck_no': 'MH 09 CD 5678'});
      expect(t.challans, isEmpty);
      expect(t.needsIdentity, isTrue);
      expect(t.neverChecked, isTrue);
    });
  });

  group('fleet summary', () {
    List<TruckChallans> fleet() => [
      TruckChallans.fromTruckJson({
        'truck_no': 'MH 12 AB 1234',
        'data': {
          'chassis': 'C1',
          'engine': 'E1',
          'challan_pending_count': 3,
          'challan_total_pending_amount': 19000,
          'challan_last_checked': DateTime.now()
              .toUtc()
              .subtract(const Duration(days: 2))
              .toIso8601String(),
          'challans': [
            {
              'challan_number': 'A',
              'status': 'Pending',
              'amount': 16000,
              'date': '14/07/2026',
            },
            {
              'challan_number': 'B',
              'status': 'Pending',
              'amount': 2000,
              'date': '18/08/2026',
            },
            {
              'challan_number': 'C',
              'status': 'Pending',
              'amount': 1000,
              'date': '02/08/2026',
            },
          ],
        },
      }),
      TruckChallans.fromTruckJson({
        'truck_no': 'CG 04 EF 9012',
        'data': {
          'chassis': 'C2',
          'engine': 'E2',
          'challan_pending_count': 2,
          'challan_total_pending_amount': 13500,
          'challan_last_checked': DateTime.now()
              .toUtc()
              .subtract(const Duration(days: 6))
              .toIso8601String(),
          'challans': [
            {
              'challan_number': 'D',
              'status': 'Pending',
              'amount': 10000,
              'date': '11/08/2026',
            },
            {
              'challan_number': 'E',
              'status': 'Pending',
              'amount': 3500,
              'date': '27/07/2026',
            },
          ],
        },
      }),
      // Clear, and checked.
      TruckChallans.fromTruckJson({
        'truck_no': 'MH 14 LM 2211',
        'data': {
          'chassis': 'C3',
          'engine': 'E3',
          'challan_last_checked': DateTime.now().toUtc().toIso8601String(),
          'challans': [],
        },
      }),
      // Cannot be checked at all.
      TruckChallans.fromTruckJson({
        'truck_no': 'CG 07 PQ 4455',
        'data': {'challans': []},
      }),
    ];

    test('totals reconcile', () {
      final s = FleetChallanSummary.from(fleet());
      expect(s.totalPending.format(), '₹32,500');
      expect(s.pendingCount, 5);
      expect(s.affectedCount, 2);
      expect(s.fleetSize, 4);
      expect(s.needIdentityCount, 1);
    });

    test('oldest unpaid challan is found across lorries', () {
      final s = FleetChallanSummary.from(fleet());
      expect(s.oldest!.day, 14);
      expect(s.oldest!.month, 7);
    });

    test('worst lorry first', () {
      final s = FleetChallanSummary.from(fleet());
      expect(s.withPending.first.truckNo, 'MH 12 AB 1234');
      expect(s.withPending.last.truckNo, 'CG 04 EF 9012');
    });

    test('a fleet that has never been checked is not "all clear"', () {
      final s = FleetChallanSummary.from([
        TruckChallans.fromTruckJson({
          'truck_no': 'MH 12 AB 1234',
          'data': {'challans': []},
        }),
      ]);
      expect(s.nothingChecked, isTrue);
      expect(s.allClear, isFalse);
    });

    test('all clear needs every lorry checkable and checked', () {
      final s = FleetChallanSummary.from([
        TruckChallans.fromTruckJson({
          'truck_no': 'MH 14 LM 2211',
          'data': {
            'chassis': 'C',
            'engine': 'E',
            'challan_last_checked': DateTime.now().toUtc().toIso8601String(),
            'challans': [],
          },
        }),
      ]);
      expect(s.allClear, isTrue);
    });

    test('falls back to summing rows when the server rollup is missing', () {
      // Records written before challan_total_pending_amount existed.
      final s = FleetChallanSummary.from([
        TruckChallans.fromTruckJson({
          'truck_no': 'MH 09 CD 5678',
          'data': {
            'chassis': 'C',
            'engine': 'E',
            'challan_last_checked': DateTime.now().toUtc().toIso8601String(),
            'challans': [
              {'challan_number': 'X', 'status': 'Pending', 'amount': 5000},
              {'challan_number': 'Y', 'status': 'Pending', 'amount': 4000},
            ],
          },
        }),
      ]);
      expect(s.totalPending.format(), '₹9,000');
      expect(s.pendingCount, 2);
    });
  });
}

/// The client-side rollup used for the optimistic update when a payment is
/// queued offline. It must predict exactly what BE-04 will compute
/// server-side — if it does not, the fleet total changes under the owner the
/// moment sync lands.
///
/// These cases mirror backend/tests/challanPayment.test.js one for one.
void _rollupSuite() {
  group('optimistic rollups mirror the server', () {
    test('pending is status == Unpaid, exactly', () {
      final r = recomputeRollups([
        {'status': 'Unpaid', 'amount': 16000},
        {'status': 'Paid', 'amount': 2000},
        {'status': 'Disposed', 'amount': 999},
        {'status': '', 'amount': 555},
        {'amount': 777},
      ]);
      expect(r.pendingCount, 1);
      expect(r.totalPending, 16000);
      expect(r.hasPending, isTrue);
    });

    test('an unparseable amount contributes zero, never NaN', () {
      final r = recomputeRollups([
        {'status': 'Unpaid', 'amount': 1000},
        {'status': 'Unpaid'},
        {'status': 'Unpaid', 'amount': 'N/A'},
      ]);
      expect(r.pendingCount, 3);
      expect(r.totalPending, 1000);
      expect(r.totalPending.isNaN, isFalse);
    });

    test('string amounts add up', () {
      // Same fixture as backend/tests/challanPayment.test.js, with the first
      // row already settled — so both sides must arrive at 2500 + 500.50.
      final r = recomputeRollups([
        {'status': 'Paid', 'amount': 1000},
        {'status': 'Unpaid', 'amount': '2500'},
        {'status': 'Unpaid', 'amount': '500.50'},
      ]);
      expect(r.totalPending, 3000.5);
      expect(r.pendingCount, 2);
    });

    test('nothing owed clears the flag', () {
      final r = recomputeRollups([
        {'status': 'Paid', 'amount': 16000},
      ]);
      expect(r.pendingCount, 0);
      expect(r.totalPending, 0);
      expect(r.hasPending, isFalse);
    });

    test('junk entries are skipped rather than throwing', () {
      final r = recomputeRollups([
        'not a map',
        null,
        42,
        {'status': 'Unpaid', 'amount': 5},
      ]);
      expect(r.pendingCount, 1);
      expect(r.totalPending, 5);
    });

    test('an empty array is not "pending"', () {
      final r = recomputeRollups([]);
      expect(r.hasPending, isFalse);
      expect(r.totalPending, 0);
    });
  });
}
