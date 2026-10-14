import 'package:awajahi/core/money/money.dart';
import 'package:awajahi/features/capture/models/expense_draft.dart';
import 'package:flutter_test/flutter_test.dart';

/// `POST /api/expenses` is validated by a Zod schema with a `.refine` on top:
/// a trip expense must name a trip, a truck expense a truck, a driver advance
/// a driver. A body that is nearly right comes back as a 400, so the form has
/// to know the rules rather than discover them.

ExpenseDraft diesel() => ExpenseDraft(
  amount: Money.fromRupees(14200),
  category: ExpenseCategory.trip,
  subCategory: 'Diesel / Fuel',
  mode: PaymentMode.cash,
  linkId: 'trip-1',
  linkLabel: 'Nagpur → Raipur',
  date: DateTime.utc(2026, 8, 28),
);

void main() {
  group('the contextual linkage rule', () {
    test('a trip expense is not submittable without a trip', () {
      expect(diesel().canSubmit, isTrue);
      expect(diesel().copyWith(clearLink: true).canSubmit, isFalse);
    });

    test('a truck expense needs a truck, a driver advance needs a driver', () {
      final truck = diesel().copyWith(
        category: ExpenseCategory.truck,
        subCategory: 'Tyres',
        clearLink: true,
      );
      expect(truck.canSubmit, isFalse);
      expect(truck.copyWith(linkId: 'MH 12 AB 1234').canSubmit, isTrue);

      final adv = diesel().copyWith(
        category: ExpenseCategory.driverAdvance,
        subCategory: 'Advance',
        clearLink: true,
      );
      expect(adv.canSubmit, isFalse);
      expect(adv.copyWith(linkId: 'd1').canSubmit, isTrue);
    });

    test('office stands alone — it is the one category with no linkage', () {
      final office = diesel().copyWith(
        category: ExpenseCategory.office,
        subCategory: 'Rent',
        clearLink: true,
      );
      expect(ExpenseCategory.office.needsLink, isFalse);
      expect(office.canSubmit, isTrue);
    });

    test('each category names the body field it fills', () {
      expect(ExpenseCategory.trip.linkField, 'trip_id');
      expect(ExpenseCategory.truck.linkField, 'truck_id');
      expect(ExpenseCategory.driverAdvance.linkField, 'driver_id');
      expect(ExpenseCategory.office.linkField, isNull);
    });
  });

  group('what is still missing', () {
    test('names the next thing to do, in the order the form asks', () {
      expect(const ExpenseDraft().blocker, 'Enter an amount');
      expect(
        ExpenseDraft(amount: Money.fromPaise(100)).blocker,
        'Choose what it was for',
      );
      expect(diesel().copyWith(clearLink: true).blocker, 'Choose a trip');
      expect(diesel().blocker, isNull);
    });

    test('a zero or negative amount is not an amount', () {
      expect(diesel().copyWith(amount: Money.zero).canSubmit, isFalse);
      expect(
        diesel().copyWith(amount: Money.fromRupees(-5)).canSubmit,
        isFalse,
      );
    });

    test('a whitespace sub-category does not count', () {
      expect(diesel().copyWith(subCategory: '   ').canSubmit, isFalse);
    });
  });

  group('the body', () {
    test('carries exactly what the schema requires', () {
      final j = diesel().toJson();
      // z.coerce.number() takes the decimal string; it is rupees.
      expect(j['amount'], '14200.00');
      expect(j['category'], 'trip');
      expect(j['sub_category'], 'Diesel / Fuel');
      expect(j['payment_mode'], 'cash');
      expect(j['transaction_type'], 'debit');
      expect(j['trip_id'], 'trip-1');
    });

    test('only the linkage its category demands is sent', () {
      // Sending truck_id on a trip expense would attach the cost to the wrong
      // thing, and sending all three as nulls trips the refine.
      final j = diesel().toJson();
      expect(j.containsKey('truck_id'), isFalse);
      expect(j.containsKey('driver_id'), isFalse);

      final truck = diesel()
          .copyWith(category: ExpenseCategory.truck, linkId: 'MH 12 AB 1234')
          .toJson();
      expect(truck['truck_id'], 'MH 12 AB 1234');
      expect(truck.containsKey('trip_id'), isFalse);
    });

    test('an office expense sends no linkage at all', () {
      final j = diesel()
          .copyWith(
            category: ExpenseCategory.office,
            subCategory: 'Rent',
            clearLink: true,
          )
          .toJson();
      for (final k in ['trip_id', 'truck_id', 'driver_id']) {
        expect(j.containsKey(k), isFalse, reason: '$k should be absent');
      }
    });

    test('has_bill reflects whether a receipt is attached', () {
      expect(diesel().toJson()['has_bill'], isFalse);
      expect(
        diesel().copyWith(receiptPath: '/tmp/x.jpg').toJson()['has_bill'],
        isTrue,
      );
    });

    test('attachments are not in the body — the outbox merges them', () {
      // The bytes must never be encoded into a queued row, and the s3_key is
      // not known until the upload has happened.
      final j = diesel().copyWith(receiptPath: '/tmp/x.jpg').toJson();
      expect(j.containsKey('attachments'), isFalse);
    });

    test('a blank note is omitted rather than sent empty', () {
      expect(diesel().toJson().containsKey('notes'), isFalse);
      expect(
        diesel().copyWith(notes: '  ').toJson().containsKey('notes'),
        isFalse,
      );
      expect(diesel().copyWith(notes: 'Pump 3').toJson()['notes'], 'Pump 3');
    });
  });

  group('payment modes', () {
    test('every mode is one the server enum accepts', () {
      const accepted = {
        'cash',
        'upi',
        'bank',
        'fastag',
        'fuel_card',
        'credit',
        'cheque',
      };
      for (final m in PaymentMode.values) {
        expect(accepted.contains(m.wire), isTrue, reason: m.wire);
      }
    });
  });

  group('sub-categories', () {
    test('come from the server vocabulary so reports stay consistent', () {
      expect(ExpenseCategory.trip.subCategories, contains('Diesel / Fuel'));
      expect(ExpenseCategory.trip.subCategories, contains('Toll'));
      // Added in the challan work, and what the pay endpoint files under.
      expect(ExpenseCategory.truck.subCategories, contains('Challan / Fine'));
      expect(ExpenseCategory.office.subCategories, contains('Rent'));
    });

    test('driver advances get our own list, since the server ships none', () {
      expect(ExpenseCategory.driverAdvance.subCategories, isNotEmpty);
    });
  });

  group('the outbox label', () {
    test('reads as what it is', () {
      expect(diesel().outboxLabel, 'Diesel / Fuel ₹14,200');
    });

    test('falls back to the category when nothing was chosen yet', () {
      expect(
        diesel().copyWith(clearSubCategory: true).outboxLabel,
        'Trip ₹14,200',
      );
    });
  });
}
