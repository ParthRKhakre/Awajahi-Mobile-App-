import 'package:awajahi/core/flags.dart';
import 'package:awajahi/core/money/money.dart';
import 'package:awajahi/features/auth/session.dart';
import 'package:awajahi/features/auth/last_login.dart';
import 'package:awajahi/features/capture/models/expense_draft.dart';
import 'package:awajahi/features/share/share_intake.dart';
import 'package:awajahi/features/trips/models/trip.dart';
import 'package:flutter_test/flutter_test.dart';

/// The "Mobile" tab of the team's pipeline sheet, items #26–#32.
void main() {
  test('F-164: fuel prices and role editing ship switched off', () {
    expect(Flags.fuelPrices, isFalse);
    expect(Flags.customRoleEditing, isFalse);
  });

  group('#26 trip profit', () {
    test('net_profit is read from the list pnl', () {
      final p = TripPnl.fromJson({'balance': 100, 'net_profit': -2500.5});
      expect(p.netProfit, Money.from(-2500.5));
      expect(p.netProfit!.isNegative, isTrue);
    });

    test('no figure when the server sends none', () {
      expect(TripPnl.fromJson({'balance': 0}).netProfit, isNull);
      expect(TripPnl.zero.netProfit, isNull);
    });
  });

  group('#27 / #28 shared files', () {
    test('fromMap needs a path', () {
      expect(SharedFile.fromMap({'name': 'x.jpg'}), isNull);
      expect(SharedFile.fromMap('nope'), isNull);
      final f = SharedFile.fromMap({
        'path': '/cache/shared/1_bill.pdf',
        'name': 'bill.pdf',
        'mime': 'application/pdf',
      })!;
      expect(f.isPdf, isTrue);
      expect(f.isImage, isFalse);
    });

    const one = [SharedFile(path: '/a.jpg', name: 'a.jpg', mime: 'image/jpeg')];
    const two = [
      SharedFile(path: '/a.jpg', name: 'a.jpg', mime: 'image/jpeg'),
      SharedFile(path: '/b.pdf', name: 'b.pdf', mime: 'application/pdf'),
    ];

    test('choices follow the role', () {
      final all = Permissions.fromJson({
        'expenses': ['read', 'create'],
        'documents': ['read', 'create'],
      });
      final c = ShareChoices.of(one, all);
      expect([c.asExpense, c.readWithAi, c.saveDocument], [true, true, true]);

      // A driver: expenses only, today.
      final driver = Permissions.fromJson({
        'expenses': ['read', 'create'],
        'documents': ['read'],
      });
      final d = ShareChoices.of(one, driver);
      expect([d.asExpense, d.readWithAi, d.saveDocument], [true, false, false]);

      expect(ShareChoices.of(one, Permissions.empty).any, isFalse);
    });

    test('several files only go to Quick upload', () {
      final all = Permissions.fromJson({
        'expenses': ['create'],
        'documents': ['create'],
      });
      final c = ShareChoices.of(two, all);
      expect([c.asExpense, c.readWithAi, c.saveDocument], [false, true, false]);
    });
  });

  group('#29 remembered login', () {
    test('round-trips the identifier, never a password', () {
      const v = LastLogin(identifier: 'a@b.in', phone: '9876543210');
      final json = v.toJson();
      expect(json.keys, isNot(contains('password')));
      final back = LastLogin.fromJson(json);
      expect(back.identifier, 'a@b.in');
      expect(back.phone, '9876543210');
      expect(back.usedOtp, isFalse);
    });
  });

  group('#32 bank account on an expense', () {
    const base = ExpenseDraft(
      amount: Money.zero,
      subCategory: 'Diesel / Fuel',
      category: ExpenseCategory.office,
      bankAccountId: 'BA-1',
    );

    test('sent for bank, UPI and cheque', () {
      for (final m in [PaymentMode.bank, PaymentMode.upi, PaymentMode.cheque]) {
        expect(base.copyWith(mode: m).toJson()['bank_account_id'], 'BA-1');
      }
    });

    test('dropped for cash and the rest', () {
      for (final m in [
        PaymentMode.cash,
        PaymentMode.fastag,
        PaymentMode.fuelCard,
        PaymentMode.credit,
      ]) {
        expect(
          base.copyWith(mode: m).toJson().containsKey('bank_account_id'),
          isFalse,
        );
      }
    });
  });
}
