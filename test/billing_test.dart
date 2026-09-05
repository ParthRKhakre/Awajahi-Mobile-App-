import 'package:awajahi/core/money/money.dart';
import 'package:awajahi/features/trips/models/trip_draft.dart';
import 'package:flutter_test/flutter_test.dart';

/// Freight as a rate against a quantity.
///
/// `ENUMS.BILLING_TYPE` on the model validates the wire value, and the server
/// recomputes amount from units × rate only when amount is absent — so the
/// figure the app shows has to be the figure it sends.
void main() {
  group('wire contract', () {
    test('every value matches ENUMS.BILLING_TYPE verbatim', () {
      expect(BillingType.values.map((b) => b.wire).toList(), [
        'Fixed',
        'PerTonne',
        'PerKg',
        'PerTrip',
        'PerDay',
        'PerHour',
        'PerLitre',
        'PerBag',
      ]);
    });

    test('an unknown billing type falls back to Fixed, as the server does', () {
      expect(BillingType.from(null), BillingType.fixed);
      expect(BillingType.from('PerFurlong'), BillingType.fixed);
    });

    test('only Fixed has no quantity', () {
      for (final b in BillingType.values) {
        expect(b.unitLabel == null, b.isFixed, reason: b.wire);
        expect(b.unitSingular == null, b.isFixed, reason: b.wire);
      }
    });
  });

  group('units', () {
    test('parses whole and fractional quantities', () {
      expect(Units.tryParse('12')?.milli, 12000);
      expect(Units.tryParse('12.5')?.milli, 12500);
      expect(Units.tryParse('0.125')?.milli, 125);
      expect(Units.tryParse('.5')?.milli, 500);
    });

    test('is held as an integer, so no float touches the freight', () {
      // 0.1 + 0.2 famously is not 0.3 in binary. Thousandths are exact.
      expect(Units.tryParse('0.1')!.milli + Units.tryParse('0.2')!.milli, 300);
    });

    test('rejects what is not a quantity', () {
      for (final bad in ['', '  ', 'abc', '1.2.3', '-4']) {
        expect(Units.tryParse(bad), isNull, reason: bad);
      }
    });

    test('labels trim trailing zeros', () {
      expect(const Units(12000).label, '12');
      expect(const Units(12500).label, '12.5');
      expect(const Units(12050).label, '12.05');
    });
  });

  group('computed freight', () {
    TripDraft priced(String units, String rate, {BillingType? type}) =>
        const TripDraft().copyWith(
          billing: type ?? BillingType.perTonne,
          units: Units.tryParse(units),
          rate: Money.tryParse(rate),
        );

    test('multiplies units by rate', () {
      expect(priced('10', '1500').computedFreight, Money.fromRupees(15000));
    });

    test('a fractional quantity is exact', () {
      // 12.5 tonnes at 1,840 is 23,000 — not 22,999.99.
      expect(priced('12.5', '1840').computedFreight, Money.fromRupees(23000));
    });

    test('a rate finer than a paisa is rounded on the way in', () {
      // Money holds paise, so 33.335 is 33.34 before it is ever multiplied.
      // 3 × 33.34 is 100.02, and that is the honest answer — not 100.005.
      expect(priced('3', '33.335').computedFreight.paise, 10002);
    });

    test('the product rounds to the nearest paisa rather than truncating', () {
      // 1.5 units at 1 paisa is 1.5 paise. Truncating would bill 1.
      expect(priced('1.5', '0.01').computedFreight.paise, 2);
      // 1.4 rounds the other way, so this is rounding and not a ceiling.
      expect(priced('1.4', '0.01').computedFreight.paise, 1);
    });

    test('Fixed ignores units and rate entirely', () {
      final d = priced(
        '10',
        '1500',
        type: BillingType.fixed,
      ).copyWith(freight: Money.fromRupees(9000));
      expect(d.billedAmount, Money.fromRupees(9000));
    });

    test('a rate trip bills the computed figure, not the typed one', () {
      // A stale freight left over from switching away from Fixed must never
      // be what gets sent.
      final d = priced('10', '1500').copyWith(freight: Money.fromRupees(1));
      expect(d.billedAmount, Money.fromRupees(15000));
    });
  });

  group('submission', () {
    TripDraft base() => const TripDraft().copyWith(
      origin: 'Nagpur',
      destination: 'Raipur',
      partyId: 'p1',
      startDate: DateTime.utc(2026, 9, 6),
      truckNo: 'MH 12 AB 1234',
      fmNo: 'FM/1',
    );

    test('a rate trip is incomplete until both parts are entered', () {
      final d = base().copyWith(billing: BillingType.perTonne);
      expect(d.step3Done, isFalse);
      expect(d.step3Blocker, 'Enter how many tonnes');

      final withUnits = d.copyWith(units: Units.tryParse('10'));
      expect(withUnits.step3Done, isFalse);
      expect(withUnits.step3Blocker, 'Enter the rate');

      final full = withUnits.copyWith(rate: Money.fromRupees(1500));
      expect(full.step3Done, isTrue);
      expect(full.step3Blocker, isNull);
    });

    test('the body carries the basis alongside the amount', () {
      final json = base()
          .copyWith(
            billing: BillingType.perTonne,
            units: Units.tryParse('12.5'),
            rate: Money.fromRupees(1840),
          )
          .toJson();
      expect(json['billing_type'], 'PerTonne');
      expect(json['units'], '12.5');
      expect(json['rate'], '1840.00');
      expect(json['amount'], '23000.00');
    });

    test('a Fixed trip sends no units or rate', () {
      final json = base().copyWith(freight: Money.fromRupees(50000)).toJson();
      expect(json['billing_type'], 'Fixed');
      expect(json.containsKey('units'), isFalse);
      expect(json.containsKey('rate'), isFalse);
      expect(json['amount'], '50000.00');
    });
  });

  group('optional details', () {
    TripDraft base() => const TripDraft().copyWith(
      origin: 'Nagpur, Maharashtra',
      destination: 'Raipur, Chhattisgarh',
      partyId: 'p1',
      startDate: DateTime.utc(2026, 9, 6),
      truckNo: 'MH 12 AB 1234',
      fmNo: 'FM/1',
      freight: Money.fromRupees(50000),
    );

    test('none of them gate a booking', () {
      expect(base().step3Done, isTrue);
      expect(base().step3Blocker, isNull);
    });

    test('an unset field is absent from the body, not null', () {
      // The server writes `|| null` for each, so omitting the key lands the
      // same and keeps the body readable in a log.
      final json = base().toJson();
      for (final k in [
        'eway_bill_number',
        'ewb_validity_date',
        'guaranteed_weight',
        'notes',
      ]) {
        expect(json.containsKey(k), isFalse, reason: k);
      }
    });

    test('a whitespace-only note is not a note', () {
      final json = base().copyWith(notes: '   ').toJson();
      expect(json.containsKey('notes'), isFalse);
    });

    test('a full E-Way Bill number is carried', () {
      final json = base().copyWith(ewayBillNumber: '123456789012').toJson();
      expect(json['eway_bill_number'], '123456789012');
    });

    test('a half-typed E-Way Bill number blocks submission', () {
      final d = base().copyWith(ewayBillNumber: '12345');
      expect(d.ewbLooksValid, isFalse);
      expect(d.step3Done, isFalse);
      expect(d.step3Blocker, 'An E-Way Bill number is 12 digits');
    });

    test('no E-Way Bill number at all is fine', () {
      expect(base().ewbLooksValid, isTrue);
    });

    test('guaranteed weight stays free text, as the model has it', () {
      // The field is a String server-side. "25 MT" is as valid as "25", and
      // rejecting it would be a rule the server does not have.
      final json = base().copyWith(guaranteedWeight: '25 MT').toJson();
      expect(json['guaranteed_weight'], '25 MT');
    });

    test('the validity date goes over as an instant', () {
      final json = base()
          .copyWith(ewbValidityDate: DateTime.utc(2026, 10, 1))
          .toJson();
      expect(json['ewb_validity_date'], '2026-10-01T00:00:00.000Z');
    });

    test('the validity date can be cleared', () {
      final d = base()
          .copyWith(ewbValidityDate: DateTime.utc(2026, 10, 1))
          .copyWith(clearEwbDate: true);
      expect(d.ewbValidityDate, isNull);
    });
  });
}
