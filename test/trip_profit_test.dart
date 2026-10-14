import 'package:awajahi/core/money/money.dart';
import 'package:awajahi/features/trips/models/trip_ledger.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('TripProfit.fromJson', () {
    test('reads the pnl endpoint, categories largest first', () {
      final p = TripProfit.fromJson({
        'customer_freight': 50000,
        'supplier_freight': 38000,
        'charges_to_bill': 1500,
        'charges_not_to_bill': 500,
        'total_expenses': 6200.5,
        'other_income': 0,
        'net_profit': 6799.5,
        'margin_pct': 13.6,
        'by_category': {'Toll': 1200, 'Diesel / Fuel': 5000.5, 'null': 10},
      })!;
      expect(p.freight, Money.fromRupees(50000));
      expect(p.hireCost, Money.fromRupees(38000));
      expect(p.expenses.paise, 620050);
      expect(p.netProfit.paise, 679950);
      expect(p.marginPct, 13.6);
      expect(p.byCategory.map((e) => e.$1), ['Diesel / Fuel', 'Toll']);
    });

    test('a loss stays negative', () {
      final p = TripProfit.fromJson({
        'customer_freight': 10000,
        'net_profit': -2500,
        'margin_pct': '-25',
      })!;
      expect(p.netProfit.paise, -250000);
      expect(p.marginPct, -25);
    });

    test('anything but a map is no profit', () {
      expect(TripProfit.fromJson(null), isNull);
      expect(TripProfit.fromJson(const []), isNull);
    });
  });

  group('TripHirePayments.decode', () {
    test('keeps the row for editing and never signs it positive', () {
      final rows = TripHirePayments.decode([
        {
          'payment_id': 'SPAY-1',
          'amount': 20000,
          'payment_type': 'NEFT',
          'ref_no': 'UTR123',
          'date': '2026-10-10T00:00:00.000Z',
        },
        {'amount': 5},
      ]);
      expect(rows, hasLength(1));
      expect(rows.single.title, 'NEFT');
      expect(rows.single.tag, 'Ref UTR123');
      expect(rows.single.signPositive, isFalse);
      expect(rows.single.source['payment_id'], 'SPAY-1');
    });
  });

  test('a charge row carries its source for the edit sheet', () {
    final rows = TripCharges.decode([
      {
        'charge_id': 'CHG-1',
        'amount': 800,
        'expense_type': 'Detention',
        'party_bill': true,
      },
    ]);
    expect(rows.single.source['expense_type'], 'Detention');
  });
}
