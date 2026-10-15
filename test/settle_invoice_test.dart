import 'package:awajahi/core/money/money.dart';
import 'package:awajahi/features/money/models/books.dart';
import 'package:awajahi/features/money/screens/settle_invoice_screen.dart';
import 'package:flutter_test/flutter_test.dart';

/// Settling an invoice from the phone: `POST /invoices/:id/settle` with an
/// on-account payment. The server keeps settlements and trip payments apart,
/// so the app must never settle a trip payment or write off money that was
/// received on a trip.

Invoice invoice({
  String status = 'DUE',
  Object? balance = 100000,
  Object? received = 0,
  Object? amountReceived,
  Object? advance,
}) => Invoice.fromJson({
  'invoice_id': 'inv_1',
  'invoice_no': 7,
  'status': status,
  'party_id': 'P-1',
  'total': 110000,
  'balance': balance,
  'payments_received': received,
  'amount_received': amountReceived,
  'advance_snapshot': advance,
})!;

Map<String, Object?> payment({
  String id = 'PAY-1',
  Object amount = 30000,
  Object? settled,
  String? tripId,
  String status = 'submitted',
  String? reversesId,
  String date = '2026-10-01T00:00:00.000Z',
}) => {
  'payment_id': id,
  'amount': amount,
  'settled_amount': settled,
  'trip_id': tripId,
  'status': status,
  'reverses_id': reversesId,
  'payment_type': 'upi',
  'date': date,
};

void main() {
  group('Invoice', () {
    test('settled is what was applied beyond the advance', () {
      final i = invoice(
        amountReceived: {r'$numberDecimal': '25000.00'},
        advance: {r'$numberDecimal': '10000'},
      );
      expect(i.amountReceived, Money.fromRupees(25000));
      expect(i.settled, Money.fromRupees(15000));
    });

    test('an invoice raised before amount_received existed reads zero', () {
      expect(invoice(advance: 10000).settled, Money.zero);
    });

    test('only due or part-paid invoices with money owed can be settled', () {
      expect(invoice().canSettle, isTrue);
      expect(invoice(status: 'PARTIALLY_PAID').canSettle, isTrue);
      expect(invoice(status: 'PRO_FORMA').canSettle, isFalse);
      expect(invoice(status: 'PAID').canSettle, isFalse);
      expect(invoice(status: 'VOIDED').canSettle, isFalse);
      // Trip payments already cover it.
      expect(invoice(received: 100000).canSettle, isFalse);
    });

    test('closing short is offered only without trip payments', () {
      expect(invoice().canCloseShort, isTrue);
      expect(invoice(received: 1).canCloseShort, isFalse);
    });
  });

  group('OpenPayment', () {
    test('unapplied is the amount less what is settled', () {
      final p = OpenPayment.fromJson(
        payment(settled: {r'$numberDecimal': '12000.50'}),
      )!;
      expect(p.unapplied, Money.from('17999.50'));
      expect(p.mode, 'upi');
    });

    test('trip payments, expense credits, voids, reversals and spent '
        'payments are dropped', () {
      expect(OpenPayment.fromJson(payment(tripId: 'TRP-1')), isNull);
      expect(OpenPayment.fromJson(payment(id: 'EXP-9')), isNull);
      expect(OpenPayment.fromJson(payment(status: 'voided')), isNull);
      expect(OpenPayment.fromJson(payment(reversesId: 'PAY-0')), isNull);
      expect(OpenPayment.fromJson(payment(settled: '30000.00')), isNull);
      expect(OpenPayment.fromJson('nope'), isNull);
    });

    test('the list comes back oldest first', () {
      final list = OpenPayment.decodeAll([
        payment(id: 'PAY-new', date: '2026-10-10T00:00:00.000Z'),
        payment(id: 'PAY-x', tripId: 'TRP-1'),
        payment(id: 'PAY-old', date: '2026-09-01T00:00:00.000Z'),
      ]);
      expect([for (final p in list) p.id], ['PAY-old', 'PAY-new']);
    });
  });

  group('SettlementPlan', () {
    final owed100k = invoice();
    final onAccount = OpenPayment.fromJson(payment())!; // 30,000 left

    test('an on-account payment applies no more than it has left', () {
      final plan = SettlementPlan(
        invoice: owed100k,
        amount: Money.fromRupees(30000),
        from: onAccount,
      );
      expect(plan.problem, isNull);
      expect(plan.applied, Money.fromRupees(30000));
      expect(plan.leftOnAccount, Money.zero);
      expect(plan.stillDue, Money.fromRupees(70000));
      expect(
        SettlementPlan(
          invoice: owed100k,
          amount: Money.fromRupees(30001),
          from: onAccount,
        ).problem,
        contains('30,000'),
      );
    });

    test('applying part of a payment leaves the rest on account', () {
      final plan = SettlementPlan(
        invoice: owed100k,
        amount: Money.fromRupees(10000),
        from: onAccount,
      );
      expect(plan.applied, Money.fromRupees(10000));
      expect(plan.leftOnAccount, Money.fromRupees(20000));
    });

    test('a payment cannot be applied past what the invoice owes', () {
      final small = invoice(balance: 20000);
      expect(
        SettlementPlan(
          invoice: small,
          amount: Money.fromRupees(25000),
          from: onAccount,
        ).problem,
        contains('owed'),
      );
    });

    test('a new payment larger than what is owed leaves the excess on '
        'account', () {
      final plan = SettlementPlan(
        invoice: invoice(balance: 20000),
        amount: Money.fromRupees(25000),
      );
      expect(plan.problem, isNull);
      expect(plan.applied, Money.fromRupees(20000));
      expect(plan.leftOnAccount, Money.fromRupees(5000));
      expect(plan.stillDue, Money.zero);
      expect(plan.canClose, isFalse);
    });

    test('outstanding already nets off trip payments', () {
      // Balance 100k, 40k received on its trips: 60k is what is owed.
      final plan = SettlementPlan(
        invoice: invoice(received: 40000),
        amount: Money.fromRupees(90000),
      );
      expect(plan.applied, Money.fromRupees(60000));
      expect(plan.leftOnAccount, Money.fromRupees(30000));
    });

    test('closing short writes off the gap, only when allowed', () {
      final plan = SettlementPlan(
        invoice: owed100k,
        amount: Money.fromRupees(98000),
        close: true,
      );
      expect(plan.writeOff, Money.fromRupees(2000));
      final notAsked = SettlementPlan(
        invoice: owed100k,
        amount: Money.fromRupees(98000),
      );
      expect(notAsked.writeOff, Money.zero);
      final tripPaid = SettlementPlan(
        invoice: invoice(received: 40000),
        amount: Money.fromRupees(50000),
        close: true,
      );
      expect(tripPaid.canClose, isFalse);
      expect(tripPaid.writeOff, Money.zero);
    });

    test('nothing typed is a problem', () {
      expect(
        SettlementPlan(invoice: owed100k, amount: Money.zero).problem,
        'Enter an amount',
      );
    });
  });

  group('settlementBody', () {
    test('a plain settlement', () {
      expect(
        settlementBody(
          paymentId: 'PAY-1',
          amount: Money.fromRupees(1200),
          idempotencyKey: 'k',
        ),
        {
          'payment_id': 'PAY-1',
          'amount': '1200.00',
          'closes_invoice': false,
          'idempotency_key': 'k',
        },
      );
    });

    test('closing short sends the reason and note', () {
      expect(
        settlementBody(
          paymentId: 'PAY-1',
          amount: Money.fromRupees(98000),
          idempotencyKey: 'k',
          closesInvoice: true,
          writeOffReason: ShortPaymentReason.tds,
          note: '  2% TDS  ',
        ),
        {
          'payment_id': 'PAY-1',
          'amount': '98000.00',
          'closes_invoice': true,
          'short_payment_reason': 'TDS',
          'short_payment_note': '2% TDS',
          'idempotency_key': 'k',
        },
      );
    });

    test('a reason without closing is not sent', () {
      final body = settlementBody(
        paymentId: 'PAY-1',
        amount: Money.fromRupees(1),
        idempotencyKey: 'k',
        writeOffReason: ShortPaymentReason.other,
        note: 'x',
      );
      expect(body.containsKey('short_payment_reason'), isFalse);
      expect(body.containsKey('short_payment_note'), isFalse);
    });

    test('reasons match the server list', () {
      expect(
        [for (final r in ShortPaymentReason.values) r.wire],
        [
          'TDS',
          'DAMAGE_SHORTAGE',
          'LATE_DELIVERY_PENALTY',
          'RATE_DISPUTE',
          'ROUNDING',
          'OTHER',
        ],
      );
    });
  });
}
