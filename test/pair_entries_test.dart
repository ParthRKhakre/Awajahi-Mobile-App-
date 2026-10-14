import 'package:awajahi/features/auth/session.dart';
import 'package:awajahi/features/capture/capture_controller.dart';
import 'package:awajahi/features/capture/models/expense_draft.dart';
import 'package:awajahi/features/money/models/money_overview.dart';
import 'package:flutter_test/flutter_test.dart';

/// Contra and party-to-driver entries: two expenses booked together and
/// linked through split_group_id, told apart only by the id's prefix.

Map<String, dynamic> row(String? group) => {
  'expense_id': 'EXP-1',
  'amount': '100',
  'transaction_type': 'debit',
  'sub_category': 'x',
  'split_group_id': group,
};

SessionAccess access(Map<String, List<String>> grants, {bool linked = false}) =>
    SessionAccess(
      permissions: Permissions.fromJson(grants),
      isEntityLinked: linked,
    );

void main() {
  final date = DateTime.utc(2026, 10, 2, 9);

  group('linked groups', () {
    test('the prefix says what the group is', () {
      expect(
        Transaction.fromJson(row('CONTRA-abc')).splitGroup,
        SplitGroup.transfer,
      );
      expect(
        Transaction.fromJson(row('PTD-abc')).splitGroup,
        SplitGroup.partyToDriver,
      );
      expect(Transaction.fromJson(row('SPL-abc')).splitGroup, SplitGroup.split);
      expect(Transaction.fromJson(row(null)).splitGroup, isNull);
    });

    test('either half of a pair deletes both, through the group', () {
      expect(
        Transaction.fromJson(row('CONTRA-abc')).deletePath,
        '/expenses/split/CONTRA-abc',
      );
      expect(
        Transaction.fromJson(row('PTD-abc')).deletePath,
        '/expenses/split/PTD-abc',
      );
    });
  });

  group('bodies', () {
    test('party-to-driver names both people and no trip', () {
      final b = CaptureController.partyToDriverBody(
        partyId: 'PARTY-1',
        driverId: 'DRV-1',
        amountRupees: 8000,
        mode: PaymentMode.cash,
        date: date,
      );
      expect(b, {
        'amount': 8000,
        'date': '2026-10-02T09:00:00.000Z',
        'party_id': 'PARTY-1',
        'driver_id': 'DRV-1',
        'payment_mode': 'cash',
      });
    });

    test('contra carries both accounts and drops a blank note', () {
      final b = CaptureController.contraBody(
        fromAccountId: 'BA-1',
        toAccountId: 'BA-2',
        amountRupees: 50000,
        mode: PaymentMode.bank,
        date: date,
        notes: '  ',
      );
      expect(b['from_account_id'], 'BA-1');
      expect(b['to_account_id'], 'BA-2');
      expect(b['payment_mode'], 'bank');
      expect(b.containsKey('notes'), isFalse);
    });
  });

  group('bank accounts from GET /bank-accounts', () {
    test('the full number is masked on arrival', () {
      final a = BankAccountSummary.fromAccount({
        'bank_account_id': 'BA-1',
        'bank_name': 'HDFC',
        'account_number': '50100012341234',
      })!;
      expect(a.accountNumberMasked, '••••••••••1234');
      expect(a.label, 'HDFC ••1234');
    });

    test('four digits or fewer are masked whole', () {
      expect(BankAccountSummary.maskAccountNumber('1234'), '••••');
      expect(BankAccountSummary.maskAccountNumber('12'), '••');
    });

    test('an inactive account reads as inactive', () {
      final a = BankAccountSummary.fromAccount({
        'bank_account_id': 'BA-1',
        'is_active': false,
      })!;
      expect(a.active, isFalse);
    });
  });

  group('who may see bank details', () {
    test('mirrors the server: settings or either payments read', () {
      expect(
        access({
          'company_settings': ['read'],
        }).canSeeBankDetails,
        isTrue,
      );
      expect(
        access({
          'party_payments': ['read'],
        }).canSeeBankDetails,
        isTrue,
      );
      expect(
        access({
          'supplier_payments': ['*'],
        }).canSeeBankDetails,
        isTrue,
      );
      expect(
        access({
          '*': ['*'],
        }).canSeeBankDetails,
        isTrue,
      );
    });

    test('a driver filing expenses does not', () {
      expect(
        access({
          'expenses': ['read', 'create'],
        }).canSeeBankDetails,
        isFalse,
      );
    });

    test('an outside party never does, whatever its role grants', () {
      expect(
        access({
          'supplier_payments': ['read'],
        }, linked: true).canSeeBankDetails,
        isFalse,
      );
    });
  });
}
