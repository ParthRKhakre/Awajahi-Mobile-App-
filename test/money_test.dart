import 'package:awajahi/core/money/money.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('decodes both API representations', () {
    // The backend serialises Decimal128 as a String for Expense.amount,
    // Driver.current_balance and every Invoice field, but returns a plain
    // number for Trip.amount, TripCharge.amount and PartyPayment.amount.
    test('Decimal128-as-string', () {
      expect(Money.from('1500.00').paise, 150000);
      expect(Money.from('68000').paise, 6800000);
      expect(Money.from('0.05').paise, 5);
      expect(Money.from('-2500.50').paise, -250050);
    });

    test('plain number', () {
      expect(Money.from(1500).paise, 150000);
      expect(Money.from(1500.5).paise, 150050);
      expect(Money.from(0).paise, 0);
    });

    test('mongo extended JSON', () {
      expect(Money.from({r'$numberDecimal': '1500.00'}).paise, 150000);
    });

    test('null is zero, junk throws', () {
      expect(Money.from(null), Money.zero);
      expect(() => Money.from('not money'), throwsFormatException);
      expect(() => Money.from(<int>[1]), throwsFormatException);
    });

    test('rounds at the third decimal rather than truncating', () {
      expect(Money.from('10.005').paise, 1001);
      expect(Money.from('10.004').paise, 1000);
    });

    test('survives a round trip through the wire format', () {
      for (final s in ['0.00', '1500.00', '123456.78', '-99.99']) {
        expect(Money.from(s).toJson(), s);
      }
    });
  });

  group('Indian digit grouping', () {
    // 2,2,3 — never Western. This is the single most visible "does this app
    // know its users" tell in the product.
    test('groups by lakh and crore', () {
      expect(Money.fromRupees(100).format(), '₹100');
      expect(Money.fromRupees(1000).format(), '₹1,000');
      expect(Money.fromRupees(68000).format(), '₹68,000');
      expect(Money.fromRupees(123456).format(), '₹1,23,456');
      expect(Money.fromRupees(984000).format(), '₹9,84,000');
      expect(Money.fromRupees(1842000).format(), '₹18,42,000');
      expect(Money.fromRupees(12000000).format(), '₹1,20,00,000');
    });

    test('never produces Western grouping', () {
      expect(Money.fromRupees(123456).format(), isNot('₹123,456'));
    });

    test('decimals only when non-zero', () {
      expect(Money.fromRupees(68000).format(), '₹68,000');
      expect(Money.from('68000.50').format(), '₹68,000.50');
      expect(Money.from('68000.05').format(), '₹68,000.05');
    });

    test('signs', () {
      expect(Money.fromRupees(-14200).format(), '−₹14,200');
      expect(Money.fromRupees(40000).format(signed: true), '+₹40,000');
      expect(Money.fromRupees(40000).format(symbol: false), '40,000');
    });
  });

  group('lakh shorthand', () {
    test('rounds with integer maths, not floats', () {
      // 11,96,500 / 1,00,000 = 11.965. Float division makes this 11.9649999…
      // and yields the wrong 11.96.
      expect(Money.fromRupees(1196500).compact(), '₹11.97L');
    });

    test('scales and drops dead decimals', () {
      expect(Money.fromRupees(100000).compact(), '₹1L');
      expect(Money.fromRupees(984000).compact(), '₹9.84L');
      expect(Money.fromRupees(10000000).compact(), '₹1Cr');
      expect(Money.fromRupees(12500000).compact(), '₹1.25Cr');
    });

    test('falls back to the full figure below a lakh', () {
      expect(Money.fromRupees(68000).compact(), '₹68,000');
    });
  });

  group('arithmetic stays exact', () {
    test('no float drift across a hundred additions', () {
      var total = Money.zero;
      for (var i = 0; i < 100; i++) {
        total += Money.from('0.10');
      }
      expect(total.paise, 1000);
      expect(total.format(), '₹10');
    });

    test('the trip detail on board 12 adds up', () {
      final freight = Money.fromRupees(68000);
      final charges = Money.fromRupees(4500);
      final received = Money.fromRupees(40000);
      final balance = freight + charges - received;
      expect(balance.format(), '₹32,500');
    });

    test('sum', () {
      final categories = [
        Money.fromRupees(486000),
        Money.fromRupees(324000),
        Money.fromRupees(152000),
        Money.fromRupees(108500),
        Money.fromRupees(78000),
        Money.fromRupees(48000),
      ];
      expect(Money.sum(categories).format(), '₹11,96,500');
    });
  });

  test('tryParse is lenient about what a user types', () {
    expect(Money.tryParse('₹14,200')?.paise, 1420000);
    expect(Money.tryParse('  14200  ')?.paise, 1420000);
    expect(Money.tryParse(''), isNull);
    expect(Money.tryParse('abc'), isNull);
  });
}
