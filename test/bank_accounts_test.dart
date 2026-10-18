import 'package:awajahi/core/money/money.dart';
import 'package:awajahi/core/theme/app_theme.dart';
import 'package:awajahi/features/auth/auth_controller.dart';
import 'package:awajahi/features/auth/session.dart';
import 'package:awajahi/features/money/models/bank_account.dart';
import 'package:awajahi/features/money/money_controller.dart';
import 'package:awajahi/features/money/screens/bank_accounts_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// F-146 — the Bank accounts screen, as BankAccountController reads it.

Map<String, dynamic> row(
  String id, {
  String bank = 'HDFC Bank',
  bool active = true,
  bool isDefault = false,
  Object current = 0,
}) => {
  'bank_account_id': id,
  'account_holder_name': 'Sharma Roadways',
  'bank_name': bank,
  'account_number': '50100012345678',
  'ifsc_code': 'HDFC0001234',
  'branch': 'Sitabuldi',
  'opening_balance': 10000,
  'current_balance': current,
  'closing_balance': 0,
  'is_active': active,
  'is_default': isDefault,
};

class FakeMoney implements MoneyRepository {
  FakeMoney(this.rows);

  final List<Map<String, dynamic>> rows;
  final created = <Map<String, Object?>>[];
  final updated = <(String, Map<String, Object?>)>[];
  final defaults = <String>[];

  @override
  Future<List<BankAccount>> allBankAccounts() async =>
      sortAccounts(rows.map(BankAccount.fromJson).whereType<BankAccount>());

  @override
  Future<void> createBankAccount(Map<String, Object?> body) async =>
      created.add(body);

  @override
  Future<void> updateBankAccount(String id, Map<String, Object?> body) async =>
      updated.add((id, body));

  @override
  Future<void> setDefaultBankAccount(String id) async => defaults.add(id);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> pump(
  WidgetTester tester,
  FakeMoney money, {
  Map<String, Object?> grants = const {
    '*': ['*'],
  },
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        moneyRepositoryProvider.overrideWithValue(money),
        accessProvider.overrideWithValue(
          SessionAccess(
            permissions: Permissions.fromJson(grants),
            isEntityLinked: false,
          ),
        ),
      ],
      child: MaterialApp(
        theme: buildAppTheme(Brightness.dark),
        home: const BankAccountsScreen(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  group('BankAccount', () {
    test('the full number stays inside; labels are masked', () {
      final a = BankAccount.fromJson(row('BA-1', current: 45000.5))!;
      expect(a.label, 'HDFC Bank ••5678');
      expect(a.maskedNumber, '••••••••••5678');
      expect(a.currentBalance, Money.fromPaise(4500050));
    });

    test('default first, switched-off last', () {
      final sorted = sortAccounts([
        BankAccount.fromJson(row('A', bank: 'Axis', active: false))!,
        BankAccount.fromJson(row('B', bank: 'SBI'))!,
        BankAccount.fromJson(row('C', bank: 'ICICI', isDefault: true))!,
        BankAccount.fromJson(row('D', bank: 'Bank of Baroda'))!,
      ]);
      expect(sorted.map((a) => a.id), ['C', 'D', 'B', 'A']);
    });

    test('rules: IFSC as the server checks it, number on edit optional', () {
      expect(BankAccountRules.ifsc('hdfc0001234'), isNull);
      expect(BankAccountRules.ifsc('HDFC1001234'), isNotNull);
      expect(BankAccountRules.accountNumber('', editing: false), 'Required');
      expect(BankAccountRules.accountNumber('', editing: true), isNull);
      expect(
        BankAccountRules.accountNumber('5010 0012 3456', editing: true),
        isNull,
      );
      expect(
        BankAccountRules.accountNumber('HDFC0001234', editing: false),
        isNotNull,
      );
      expect(BankAccountRules.balance('12,500.50'), isNull);
      expect(BankAccountRules.balance('abc'), isNotNull);
    });

    test('a new account sends everything, balances in rupees', () {
      final body = bankAccountBody(
        const BankAccountDraft(
          holderName: ' Sharma Roadways ',
          bankName: 'HDFC Bank',
          accountNumber: '5010 0012 3456',
          ifsc: 'hdfc0001234',
          openingBalance: '12,500.50',
        ),
      );
      expect(body, {
        'account_holder_name': 'Sharma Roadways',
        'bank_name': 'HDFC Bank',
        'account_number': '501000123456',
        'ifsc_code': 'HDFC0001234',
        'branch': '',
        'opening_balance': 12500.5,
        'current_balance': 0,
        'closing_balance': 0,
      });
    });

    test('an edit sends only what changed, never the number unless typed', () {
      final original = BankAccount.fromJson(row('BA-1'))!;
      final body = bankAccountBody(
        const BankAccountDraft(
          holderName: 'Sharma Roadways',
          bankName: 'HDFC Bank',
          accountNumber: '',
          ifsc: 'HDFC0001234',
          branch: 'Dharampeth',
          openingBalance: '10000',
        ),
        original: original,
      );
      expect(body, {'branch': 'Dharampeth'});
    });
  });

  testWidgets('a manager can make another account the default', (tester) async {
    final money = FakeMoney([
      row('BA-1', isDefault: true),
      row('BA-2', bank: 'SBI'),
    ]);
    await pump(tester, money);

    expect(find.text('Default'), findsOneWidget);
    expect(find.text('Make default'), findsOneWidget);
    await tester.tap(find.text('Make default'));
    await tester.pumpAndSettle();
    expect(money.defaults, ['BA-2']);
  });

  testWidgets('switching off asks first and sends is_active false', (
    tester,
  ) async {
    final money = FakeMoney([row('BA-1', isDefault: true)]);
    await pump(tester, money);

    await tester.tap(find.text('Switch off'));
    await tester.pumpAndSettle();
    expect(find.textContaining('default account'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Switch off'));
    await tester.pumpAndSettle();
    final (id, body) = money.updated.single;
    expect(id, 'BA-1');
    expect(body, {'is_active': false});
  });

  testWidgets('adding checks the fields before sending', (tester) async {
    final money = FakeMoney([]);
    await pump(tester, money);

    await tester.tap(find.text('Add account'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Add account'));
    await tester.pumpAndSettle();
    expect(find.text('Required'), findsNWidgets(4));
    expect(money.created, isEmpty);
  });

  testWidgets('a role that may only read sees no buttons', (tester) async {
    final money = FakeMoney([row('BA-1'), row('BA-2', bank: 'SBI')]);
    await pump(
      tester,
      money,
      grants: {
        'party_payments': ['read'],
      },
    );

    expect(find.text('HDFC Bank ••5678'), findsOneWidget);
    expect(find.text('Edit'), findsNothing);
    expect(find.text('Make default'), findsNothing);
    expect(find.text('Add account'), findsNothing);
  });
}
