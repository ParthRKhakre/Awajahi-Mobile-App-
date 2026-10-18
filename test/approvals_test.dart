import 'package:awajahi/core/money/money.dart';
import 'package:awajahi/core/theme/app_theme.dart';
import 'package:awajahi/features/auth/auth_controller.dart';
import 'package:awajahi/features/auth/session.dart';
import 'package:awajahi/features/money/models/money_overview.dart';
import 'package:awajahi/features/money/money_controller.dart';
import 'package:awajahi/features/money/screens/approvals_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// F-147 — approving and rejecting drafts in bulk, as the web's
/// POST /expenses/bulk-status takes them.

Map<String, dynamic> draft(
  String id, {
  String amount = '1200',
  bool credit = false,
  bool statement = true,
  bool payment = false,
}) => {
  if (payment) 'payment_id': id else 'expense_id': id,
  'sub_category': credit ? 'Freight received' : 'Diesel / Fuel',
  'amount': amount,
  'transaction_type': credit ? 'credit' : 'debit',
  'status': 'draft',
  'imported_from_statement': statement,
  'date': '2026-10-15T00:00:00.000Z',
};

class FakeMoney implements MoneyRepository {
  FakeMoney(this.rows);

  List<Map<String, dynamic>> rows;
  final decided = <(List<String>, bool)>[];

  @override
  Future<List<Transaction>> drafts() async => [
    for (final r in rows) Transaction.fromJson(r),
  ];

  @override
  Future<void> decideDrafts(List<String> ids, {required bool approve}) async {
    decided.add((ids, approve));
    rows = [
      for (final r in rows)
        if (!ids.contains(r['payment_id'] ?? r['expense_id'])) r,
    ];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> pump(WidgetTester tester, FakeMoney money) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        moneyRepositoryProvider.overrideWithValue(money),
        accessProvider.overrideWithValue(SessionAccess.none),
      ],
      child: MaterialApp(
        theme: buildAppTheme(Brightness.dark),
        home: const ApprovalsScreen(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  test('a draft reads as one, statement lines marked', () {
    final t = Transaction.fromJson(draft('EXP-1'));
    expect(t.draft, isTrue);
    expect(t.fromStatement, isTrue);
    expect(Transaction.fromJson({'status': 'submitted'}).draft, isFalse);
  });

  test('totals keep money in and money out apart', () {
    final s = selectionTotals([
      Transaction.fromJson(draft('A', amount: '1000')),
      Transaction.fromJson(draft('B', amount: '500')),
      Transaction.fromJson(draft('C', amount: '40000', credit: true)),
    ]);
    expect(s.out, Money.fromRupees(1500));
    expect(s.inc, Money.fromRupees(40000));
  });

  testWidgets('pick two, approve: both ids go in one call', (tester) async {
    final money = FakeMoney([
      draft('EXP-1'),
      draft('PAY-2', credit: true, payment: true),
      draft('EXP-3', statement: false),
    ]);
    await pump(tester, money);

    expect(find.textContaining('From bank statements'), findsOneWidget);
    expect(find.textContaining('Other drafts'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('draft-EXP-1')));
    await tester.tap(find.byKey(const ValueKey('draft-PAY-2')));
    await tester.pumpAndSettle();
    expect(find.text('Approve 2'), findsOneWidget);

    await tester.tap(find.text('Approve 2'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Approve 2').last);
    await tester.pumpAndSettle();

    final (ids, approve) = money.decided.single;
    expect(ids, ['EXP-1', 'PAY-2']);
    expect(approve, isTrue);
    expect(find.text('2 approved — on the books now.'), findsOneWidget);
    expect(find.byKey(const ValueKey('draft-EXP-3')), findsOneWidget);
    expect(find.text('Approve 1'), findsNothing);
  });

  testWidgets('select all, reject: asks, then sends voided', (tester) async {
    final money = FakeMoney([draft('EXP-1'), draft('EXP-2')]);
    await pump(tester, money);

    await tester.tap(find.text('Select all'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Reject 2'));
    await tester.pumpAndSettle();
    expect(find.textContaining('deleted, not kept'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Reject 2'));
    await tester.pumpAndSettle();

    final (ids, approve) = money.decided.single;
    expect(ids, ['EXP-1', 'EXP-2']);
    expect(approve, isFalse);
    expect(find.text('Nothing waiting'), findsOneWidget);
  });
}
