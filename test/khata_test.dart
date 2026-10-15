import 'package:awajahi/core/money/money.dart';
import 'package:awajahi/features/khata/khata_controller.dart';
import 'package:awajahi/features/khata/models/shop.dart';
import 'package:awajahi/features/khata/screens/entry_sheet.dart';
import 'package:flutter_test/flutter_test.dart';

/// Phase 12. The shop khata's balance runs the opposite way from a customer's,
/// its amounts are plain rupee numbers rather than Decimal128 strings, and the
/// server infers the kind of a line from which of two columns is non-zero.
/// These pin all three.

Map<String, Object?> shopJson({
  String id = 'SHP-abc123',
  String name = 'Sharma Tyre House',
  num credit = 12000,
  num payment = 5000,
  num? balance,
}) => {
  'shop_id': id,
  'name': name,
  'contact_number': '+919876543210',
  'cached': {
    'total_credit': credit,
    'total_payment': payment,
    'balance': balance ?? (credit - payment),
    'last_refreshed_at': '2026-09-26T10:00:00.000Z',
  },
};

Map<String, Object?> entryJson({
  String id = 'TXN-abc123',
  num credit = 0,
  num payment = 0,
  String? reason = 'Diesel',
  String? lorry,
  String? mode,
  String settlement = 'unsettled',
  num settled = 0,
  String? expenseId,
  String? settles,
}) => {
  'account_id': id,
  'shop_id': 'SHP-abc123',
  'credit': credit,
  'payment': payment,
  'reason': reason,
  'date': '2026-09-26T04:30:00.000Z',
  'lorry_number': lorry,
  'payment_mode': mode,
  'settlement_status': settlement,
  'settled_amount': settled,
  'expense_id': expenseId,
  'related_settlement_id': settles,
};

void main() {
  group('which way the balance runs', () {
    test('a positive balance means we owe the shop', () {
      // recalcShopCachedBalance is credit - payment, so positive is debt.
      // Party.balance is the other way round and Driver.current_balance is
      // this way: three conventions, and this is the one that applies here.
      final shop = Shop.fromJson(shopJson(credit: 12000, payment: 5000));

      expect(shop.balance, Money.fromRupees(7000));
      expect(shop.shopOwesUs, isFalse);
      expect(shop.balanceLabel, 'You owe');
    });

    test('a negative balance means the shop owes us', () {
      // Paying more than was taken is an advance, and the arithmetic allows
      // it. Rendering it as "You owe −₹3,000" would be read backwards.
      final shop = Shop.fromJson(shopJson(credit: 2000, payment: 5000));

      expect(shop.shopOwesUs, isTrue);
      expect(shop.balanceLabel, 'Owes you');
    });

    test('the figure is always unsigned — the label carries the sign', () {
      final owed = Shop.fromJson(shopJson(credit: 2000, payment: 5000));
      expect(owed.balanceMagnitude, Money.fromRupees(3000));
      expect(owed.balanceMagnitude.isNegative, isFalse);
    });

    test('zero reads as settled, not as a balance of nothing', () {
      final shop = Shop.fromJson(shopJson(credit: 5000, payment: 5000));
      expect(shop.isSettled, isTrue);
      expect(shop.balanceLabel, 'Settled');
    });

    test('shops sort by what is owed, most first', () {
      final rows = [
        Shop.fromJson(shopJson(id: 'a', name: 'A', credit: 100, payment: 0)),
        Shop.fromJson(shopJson(id: 'b', name: 'B', credit: 9000, payment: 0)),
        Shop.fromJson(shopJson(id: 'c', name: 'C', credit: 0, payment: 500)),
      ]..sort(Shop.compare);

      expect(rows.map((s) => s.name), ['B', 'A', 'C']);
    });
  });

  group('amounts are plain rupee numbers', () {
    test('credit and payment decode from a Number, not a string', () {
      // ShopKhataAccount.credit is `type: Number` in rupees — unlike every
      // Invoice field, which is Decimal128 serialised to a String.
      final e = ShopEntry.fromJson(entryJson(credit: 4200));
      expect(e.amount, Money.fromRupees(4200));
    });

    test('paise survive the round trip', () {
      // The server rounds its cached totals to two places, so fractional
      // rupees are real and must not be truncated on the way in.
      final e = ShopEntry.fromJson(entryJson(credit: 8.07));
      expect(e.amount.paise, 807);
    });
  });

  group('the kind is inferred, because the server has no field for it', () {
    test('a credit line reads as credit', () {
      final e = ShopEntry.fromJson(entryJson(credit: 4200));
      expect(e.kind, EntryKind.credit);
      expect(e.isCredit, isTrue);
      expect(e.signedAmount, Money.fromRupees(4200));
    });

    test('a payment line reads as payment and signs the other way', () {
      final e = ShopEntry.fromJson(
        entryJson(payment: 4200, reason: 'Weekly settlement'),
      );
      expect(e.kind, EntryKind.payment);
      expect(e.signedAmount, Money.fromRupees(-4200));
    });

    test('the two kinds are each other opposites', () {
      expect(EntryKind.credit.opposite, EntryKind.payment);
      expect(EntryKind.payment.opposite, EntryKind.credit);
      expect(EntryKind.credit.field, 'credit');
      expect(EntryKind.payment.field, 'payment');
    });
  });

  group('the lorry field is a second record', () {
    test('a payment against a lorry is flagged as booking an expense', () {
      // postTransaction mirrors it into Expenses fire-and-forget, so the row
      // has to say so or the expense looks like double counting.
      final e = ShopEntry.fromJson(
        entryJson(payment: 3000, lorry: 'MH12AB1234'),
      );
      expect(e.mayHaveBookedExpense, isTrue);
    });

    test('a credit against a lorry does not', () {
      // The mirror only fires when the line is a payment.
      final e = ShopEntry.fromJson(
        entryJson(credit: 3000, lorry: 'MH12AB1234'),
      );
      expect(e.mayHaveBookedExpense, isFalse);
    });

    test('a payment with no lorry does not', () {
      expect(
        ShopEntry.fromJson(entryJson(payment: 3000)).mayHaveBookedExpense,
        isFalse,
      );
    });
  });

  group('payment modes', () {
    test('only the four the expense mapper knows are offered', () {
      // PAYMENT_MODE_MAP knows Cash, UPI, Bank Transfer and Cheque, and falls
      // back to `cash` for anything else — and the schema validates nothing,
      // because ENUMS.PAYMENT_TYPE does not exist (BE-20). So a fifth option
      // would be stored and silently mislabelled on the mirrored expense.
      expect(ShopPaymentMode.values.map((m) => m.wire), [
        'Cash',
        'UPI',
        'Bank Transfer',
        'Cheque',
      ]);
    });

    test('an unknown mode reads as cash rather than throwing', () {
      expect(ShopPaymentMode.parse('Barter'), ShopPaymentMode.cash);
      expect(ShopPaymentMode.parse(null), ShopPaymentMode.cash);
    });
  });

  group('the draft', () {
    test('an amount of zero is not postable', () {
      // The schema's pre-validate hook throws a raw Error rather than
      // answering a validation message, so the form has to catch this.
      const draft = ShopEntryDraft(kind: EntryKind.credit, amount: Money.zero);
      expect(draft.isPostable, isFalse);
    });

    test('an amount above zero is', () {
      final draft = ShopEntryDraft(
        kind: EntryKind.credit,
        amount: Money.fromRupees(500),
      );
      expect(draft.isPostable, isTrue);
    });

    test('the outbox label names the direction and the reason', () {
      final draft = ShopEntryDraft(
        kind: EntryKind.payment,
        amount: Money.fromRupees(4200),
        reason: 'Weekly settlement',
      );
      expect(draft.outboxLabel, 'Paid ₹4,200 · Weekly settlement');
    });

    test('a draft with no reason still reads as something', () {
      final draft = ShopEntryDraft(
        kind: EntryKind.credit,
        amount: Money.fromRupees(900),
      );
      expect(draft.outboxLabel, 'Taken ₹900');
    });
  });

  group('the ledger page', () {
    test('knows whether there is more behind it', () {
      final page = ShopLedgerPage.fromJson({
        'success': true,
        'count': 50,
        'total': 122,
        'page': 1,
        'limit': 50,
        'data': [entryJson(credit: 100)],
      });

      expect(page.total, 122);
      expect(page.hasMore, isTrue);
    });

    test('the last page says so', () {
      final page = ShopLedgerPage.fromJson({
        'total': 60,
        'page': 2,
        'limit': 50,
        'data': <Object>[],
      });
      expect(page.hasMore, isFalse);
    });

    test('a response with no data decodes to an empty page', () {
      final page = ShopLedgerPage.fromJson({'success': true});
      expect(page.entries, isEmpty);
      expect(page.page, 1);
      expect(page.limit, 50);
    });
  });

  group('the expense the server mirrored', () {
    test('expense_id makes it definite, with or without a lorry', () {
      // Since 782e2fa every payment is mirrored, and the id is written back.
      final e = ShopEntry.fromJson(
        entryJson(payment: 3000, expenseId: 'EXP-1'),
      );
      expect(e.expenseId, 'EXP-1');
      expect(e.bookedAsExpense, isTrue);
      expect(e.mayHaveBookedExpense, isTrue);
    });

    test('a credit never counts as booked, even carrying an id', () {
      final e = ShopEntry.fromJson(entryJson(credit: 3000, expenseId: 'X'));
      expect(e.bookedAsExpense, isFalse);
    });
  });

  group('deleting a line', () {
    test('a credit with something paid against it is refused up front', () {
      final e = ShopEntry.fromJson(
        entryJson(credit: 5000, settled: 2000, settlement: 'partial'),
      );
      expect(e.deleteBlockedReason, isNotNull);
    });

    test('an unpaid credit and any payment can be deleted', () {
      expect(
        ShopEntry.fromJson(entryJson(credit: 5000)).deleteBlockedReason,
        isNull,
      );
      expect(
        ShopEntry.fromJson(entryJson(payment: 5000)).deleteBlockedReason,
        isNull,
      );
    });

    test('the confirm names every side effect a payment has', () {
      final e = ShopEntry.fromJson(
        entryJson(payment: 3000, expenseId: 'EXP-1', settles: 'TXN-c'),
      );
      final text = deleteConsequences(e);
      expect(text, contains('back onto what you owe'));
      expect(text, contains('marked unpaid again'));
      expect(text, contains('expense in your books is voided'));
    });

    test('an old lorry payment hedges about the expense', () {
      final text = deleteConsequences(
        ShopEntry.fromJson(entryJson(payment: 3000, lorry: 'MH12AB1234')),
      );
      expect(text, contains('If it was also booked'));
      expect(text, isNot(contains('marked unpaid')));
    });

    test('a credit says what comes off', () {
      final text = deleteConsequences(
        ShopEntry.fromJson(entryJson(credit: 3000)),
      );
      expect(text, contains('comes off what you owe'));
      expect(text, isNot(contains('expense')));
    });
  });

  test('a delete that left its expense alone is reported', () {
    expect(
      KhataRepository.expenseUnresolved({
        'success': true,
        'expense_unresolved': true,
      }),
      isTrue,
    );
    // An older server never sends the flag.
    expect(KhataRepository.expenseUnresolved({'success': true}), isFalse);
    expect(KhataRepository.expenseUnresolved(null), isFalse);
  });
}
