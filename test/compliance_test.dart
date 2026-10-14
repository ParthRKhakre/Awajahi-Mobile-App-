import 'package:awajahi/core/time/ist.dart';
import 'package:awajahi/features/compliance/models/compliance.dart';
import 'package:flutter_test/flutter_test.dart';

/// Compliance is decoded from the same `GET /api/trucks?excludeMarket=true`
/// payload the challan screens use — six expiry dates that were always in that
/// response and never read. These tests pin the decode, the source-provenance
/// rule, and the one distinction that matters most: unknown is not valid.

String _iso(int days) =>
    DateTime.now().toUtc().add(Duration(days: days)).toIso8601String();

Map<String, dynamic> truck({
  String no = 'MH 12 AB 1234',
  Map<String, dynamic>? dates,
  Map<String, dynamic>? sources,
  bool blacklisted = false,
  List<String>? reasons,
  String? lastApiCheck,
  int apiCheckCount = 0,
  Map<String, dynamic>? extra,
}) => {
  'truck_no': no,
  'data': {
    ...?dates,
    'sources': ?sources,
    'blacklist_status': blacklisted,
    'blacklist_details': ?reasons,
    'last_api_check': lastApiCheck,
    'api_check_count': apiCheckCount,
    ...?extra,
  },
};

void main() {
  group('the six fields, and only those six', () {
    test('every lorry gets all six rows whether recorded or not', () {
      final t = TruckCompliance.fromTruckJson(truck());
      expect(t.dates.length, 6);
      expect(t.dates.map((d) => d.doc.label).toList(), [
        'RC',
        'Insurance',
        'Road Tax',
        'PUC',
        'Permit',
        'National Permit',
      ]);
      // A missing document is a row saying "Not on record", never an absent
      // row — plenty of lorries genuinely have no national permit.
      expect(t.recorded, isEmpty);
      expect(t.missing.length, 6);
    });

    test('field names match the model exactly', () {
      expect(ComplianceDoc.rc.field, 'rc_expiry_date');
      expect(ComplianceDoc.insurance.field, 'vehicle_insurance_upto');
      expect(ComplianceDoc.roadTax.field, 'vehicle_tax_upto');
      expect(ComplianceDoc.puc.field, 'pucc_upto');
      expect(ComplianceDoc.permit.field, 'permit_valid_upto');
      expect(ComplianceDoc.nationalPermit.field, 'national_permit_upto');
    });

    test(
      'there is no "fitness" field — RC is what the trade calls fitness',
      () {
        final fields = ComplianceDoc.values.map((d) => d.field).toList();
        expect(fields.any((f) => f.contains('fitness')), isFalse);
      },
    );

    test(
      'an unparseable date degrades to not-recorded rather than throwing',
      () {
        final t = TruckCompliance.fromTruckJson(
          truck(dates: {'rc_expiry_date': 'not a date', 'pucc_upto': ''}),
        );
        expect(t.dates.first.isRecorded, isFalse);
        expect(t.recorded, isEmpty);
      },
    );
  });

  group('provenance', () {
    test('API and MANUAL are read off the sources map', () {
      final t = TruckCompliance.fromTruckJson(
        truck(
          dates: {'rc_expiry_date': _iso(100), 'vehicle_tax_upto': _iso(200)},
          sources: {'rc_expiry_date': 'API', 'vehicle_tax_upto': 'MANUAL'},
        ),
      );
      expect(t.dates[0].source, DateSource.api);
      expect(t.dates[2].source, DateSource.manual);
    });

    test('a field with no source entry is unknown, not assumed API', () {
      final t = TruckCompliance.fromTruckJson(
        truck(dates: {'rc_expiry_date': _iso(100)}),
      );
      expect(t.dates.first.source, DateSource.unknown);
    });

    test('casing does not matter', () {
      final t = TruckCompliance.fromTruckJson(
        truck(
          dates: {'rc_expiry_date': _iso(100)},
          sources: {'rc_expiry_date': 'manual'},
        ),
      );
      expect(t.dates.first.source, DateSource.manual);
    });
  });

  group('worst state', () {
    test('expired beats expiring beats valid', () {
      final t = TruckCompliance.fromTruckJson(
        truck(
          dates: {
            'rc_expiry_date': _iso(-15),
            'vehicle_insurance_upto': _iso(4),
            'pucc_upto': _iso(400),
          },
        ),
      );
      expect(t.worst, ExpiryState.expired);
      expect(t.expired.length, 1);
      expect(t.expiringSoon.length, 1);
    });

    test('nothing on record is null — NOT valid', () {
      // The one lie this screen must never tell: saying "all valid" about a
      // lorry nobody has checked.
      final t = TruckCompliance.fromTruckJson(truck());
      expect(t.worst, isNull);
      expect(t.worst, isNot(ExpiryState.valid));
    });

    test('mostUrgent picks the soonest thing needing attention', () {
      final t = TruckCompliance.fromTruckJson(
        truck(
          dates: {
            'rc_expiry_date': _iso(-15),
            'vehicle_insurance_upto': _iso(-40),
            'pucc_upto': _iso(10),
          },
        ),
      );
      // The 40-days-expired one is the oldest date, so it sorts first.
      expect(t.mostUrgent!.doc, ComplianceDoc.insurance);
    });

    test('mostUrgent is null when everything is valid', () {
      final t = TruckCompliance.fromTruckJson(
        truck(dates: {'rc_expiry_date': _iso(400)}),
      );
      expect(t.worst, ExpiryState.valid);
      expect(t.mostUrgent, isNull);
    });
  });

  group('blacklist', () {
    test('reasons are kept verbatim', () {
      final t = TruckCompliance.fromTruckJson(
        truck(
          blacklisted: true,
          reasons: [
            'No valid fitness certificate',
            'Pending challan over ₹10,000',
          ],
        ),
      );
      expect(t.blacklisted, isTrue);
      expect(t.blacklistReasons.length, 2);
      expect(t.blacklistReasons.first, 'No valid fitness certificate');
    });

    test('blank reasons are dropped, not rendered as empty bullets', () {
      final t = TruckCompliance.fromTruckJson(
        truck(blacklisted: true, reasons: ['Real reason', '', '   ']),
      );
      expect(t.blacklistReasons, ['Real reason']);
    });
  });

  group('reminders', () {
    test('EMI and service fields decode off Truck.data', () {
      final t = TruckCompliance.fromTruckJson(
        truck(
          extra: {
            'next_emi_date': _iso(10),
            'next_emi_repetition': 'Monthly',
            'next_service_date': _iso(53),
            'next_service_repetition': 'Custom',
            'next_service_custom_days': 90,
          },
        ),
      );
      expect(t.nextEmiDate, isNotNull);
      expect(t.emiRepetition, 'Monthly');
      expect(t.serviceCustomDays, 90);
    });
  });

  group('sync budget', () {
    test('checkFrozen and the lifetime count come off the payload', () {
      final t = TruckCompliance.fromTruckJson(
        truck(apiCheckCount: 5, extra: {'check_frozen': true}),
      );
      expect(t.apiCheckCount, 5);
      expect(t.checkFrozen, isTrue);
    });

    test('never synced is distinct from synced-and-clear', () {
      expect(TruckCompliance.fromTruckJson(truck()).neverSynced, isTrue);
      expect(
        TruckCompliance.fromTruckJson(
          truck(lastApiCheck: _iso(-2)),
        ).neverSynced,
        isFalse,
      );
    });
  });

  group('fleet rollup', () {
    List<TruckCompliance> fleet() => [
      TruckCompliance.fromTruckJson(
        truck(
          no: 'CG 04 EF 9012',
          dates: {'rc_expiry_date': _iso(-15)},
          blacklisted: true,
        ),
      ),
      TruckCompliance.fromTruckJson(
        truck(no: 'MH 09 CD 5678', dates: {'vehicle_insurance_upto': _iso(2)}),
      ),
      TruckCompliance.fromTruckJson(
        truck(
          no: 'MH 12 AB 1234',
          dates: {'rc_expiry_date': _iso(500), 'pucc_upto': _iso(300)},
        ),
      ),
      TruckCompliance.fromTruckJson(truck(no: 'CG 07 PQ 4455')),
    ];

    test('counters split unknown from valid', () {
      final f = FleetCompliance.from(fleet());
      expect(f.expiredCount, 1);
      expect(f.soonCount, 1);
      expect(f.validCount, 1);
      expect(f.unknownCount, 1);
      expect(f.allClear, isFalse);
    });

    test('sorted runs worst first', () {
      final f = FleetCompliance.from(fleet());
      expect(f.sorted.map((t) => t.truckNo).toList(), [
        'CG 04 EF 9012', // expired
        'MH 09 CD 5678', // expiring
        'MH 12 AB 1234', // valid
        'CG 07 PQ 4455', // unknown, last
      ]);
    });

    test('expiringItems flattens across the fleet, soonest first', () {
      final items = FleetCompliance.from(fleet()).expiringItems;
      expect(items.length, 2);
      expect(items.first.label, 'RC');
      expect(items.first.owner, 'CG 04 EF 9012');
      expect(items.first.state, ExpiryState.expired);
      expect(items.last.state, ExpiryState.soon);
    });

    test('valid documents never appear in expiringItems', () {
      final items = FleetCompliance.from(fleet()).expiringItems;
      expect(items.any((i) => i.state == ExpiryState.valid), isFalse);
    });

    test('a fleet with nothing checked is not all-clear', () {
      final f = FleetCompliance.from([TruckCompliance.fromTruckJson(truck())]);
      expect(f.unknownCount, 1);
      expect(f.allClear, isFalse);
    });

    test('all-clear needs at least one measured lorry', () {
      final f = FleetCompliance.from([
        TruckCompliance.fromTruckJson(
          truck(dates: {'rc_expiry_date': _iso(400)}),
        ),
      ]);
      expect(f.allClear, isTrue);
    });
  });
}
