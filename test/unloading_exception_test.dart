import 'package:awajahi/core/money/money.dart';
import 'package:awajahi/features/trips/models/trip.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('UnloadingException', () {
    test('shortage is loaded minus delivered, to three places', () {
      const e = UnloadingException(
        type: ExceptionType.shortage,
        loadedQty: 25.5,
        deliveredQty: 24.25,
      );
      expect(e.shortageQty, 1.25);
    });

    test('no shortage when delivered is not less, or a side is missing', () {
      expect(
        const UnloadingException(
          type: ExceptionType.shortage,
          loadedQty: 20,
          deliveredQty: 20,
        ).shortageQty,
        isNull,
      );
      expect(
        const UnloadingException(
          type: ExceptionType.shortage,
          loadedQty: 20,
        ).shortageQty,
        isNull,
      );
    });

    test('body matches what the web form sends', () {
      final e = UnloadingException(
        type: ExceptionType.both,
        loadedQty: 25,
        deliveredQty: 24,
        damageQty: 3,
        remarks: '  wet bags  ',
        claim: Money.fromRupees(4500),
      );
      expect(e.toJson(), {
        'has_exception': true,
        'exception_type': 'both',
        'loaded_qty': 25,
        'delivered_qty': 24,
        'shortage_qty': 1,
        'damage_qty': 3,
        'unit': 'MT',
        'receiver_remarks': 'wet bags',
        'claim_amount': 4500,
        'photos': <Object>[],
        'documents': <Object>[],
      });
    });

    test('a damage quantity is dropped when the type has no damage', () {
      const e = UnloadingException(
        type: ExceptionType.shortage,
        damageQty: 3,
      );
      expect(e.toJson()['damage_qty'], isNull);
      expect(e.toJson()['shortage_qty'], 0);
    });

    test('decodes what the server stores', () {
      final e = UnloadingException.fromJson({
        'has_exception': true,
        'exception_type': 'damage',
        'loaded_qty': 30,
        'delivered_qty': 30,
        'damage_qty': 12,
        'unit': 'bags',
        'receiver_remarks': 'torn',
        'claim_amount': 0,
      })!;
      expect(e.type, ExceptionType.damage);
      expect(e.unit, 'bags');
      expect(e.damageQty, 12);
      expect(e.remarks, 'torn');
      // A zero claim is no claim.
      expect(e.claim, isNull);
    });

    test('clean, missing or unknown decodes to null', () {
      expect(UnloadingException.fromJson(null), isNull);
      expect(UnloadingException.fromJson({'has_exception': false}), isNull);
      expect(
        UnloadingException.fromJson({
          'has_exception': true,
          'exception_type': 'theft',
        }),
        isNull,
      );
    });
  });

  group('Trip.fromJson', () {
    Map<String, dynamic> base() => {
      'trip_id': 'TRP-1',
      'status': 4,
      'route': {'origin': 'Nagpur', 'destination': 'Raipur'},
      'amount': 50000,
    };

    test('reads the exception, units and the loading slip driver', () {
      final t = Trip.fromJson({
        ...base(),
        'units': 25,
        'loading_slip': {
          'driver_name': ' Ramesh ',
          'driver_contact': '9876543210',
        },
        'unloading_exception': {
          'has_exception': true,
          'exception_type': 'shortage',
          'loaded_qty': 25,
          'delivered_qty': 24,
        },
      });
      expect(t.units, 25);
      expect(t.slipDriverName, 'Ramesh');
      expect(t.slipDriverContact, '9876543210');
      expect(t.unloadingException?.shortageQty, 1);
    });

    test('reads the e-way bill and counts the days left on it', () {
      final t = Trip.fromJson({
        ...base(),
        'eway_bill_number': '331009876543',
        'ewb_validity_date': DateTime(2026, 10, 16, 23, 59).toIso8601String(),
      });
      expect(t.ewbNumber, '331009876543');
      expect(t.ewbDaysLeft(DateTime(2026, 10, 14, 18)), 2);
      expect(t.ewbDaysLeft(DateTime(2026, 10, 16, 9)), 0);
      expect(t.ewbDaysLeft(DateTime(2026, 10, 18, 9)), -2);
    });

    test('a trip from before these fields has none of them', () {
      final t = Trip.fromJson({
        ...base(),
        'units': 0,
        'loading_slip': {'driver_name': ''},
      });
      expect(t.units, isNull);
      expect(t.slipDriverName, isNull);
      expect(t.unloadingException, isNull);
      expect(t.ewbNumber, isNull);
      expect(t.ewbDaysLeft(DateTime(2026, 10, 14)), isNull);
    });
  });
}
