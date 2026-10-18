import 'dart:io';

import 'package:awajahi/core/error/api_error.dart';
import 'package:awajahi/core/money/money.dart';
import 'package:awajahi/core/theme/app_theme.dart';
import 'package:awajahi/features/money/models/money_overview.dart';
import 'package:awajahi/features/money/models/statement_import.dart';
import 'package:awajahi/features/money/money_controller.dart';
import 'package:awajahi/features/money/screens/statement_import_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// F-157 — importing a bank statement, against MoneyController's
/// parse-statement and confirm-import.

final parsed = [
  {
    'date': '2026-10-02',
    'description': 'UPI/412345678901/HP PETROL PUMP',
    'amount': 4200,
    'type': 'debit',
    'category': 'office',
    'sub_category': 'Miscellaneous Office',
    'included': true,
  },
  {
    'date': '2026-10-03',
    'description': 'NEFT SHREE CEMENT',
    'amount': 52000,
    'type': 'credit',
    'category': 'office',
    'sub_category': 'Miscellaneous Office',
    'included': true,
  },
  {
    'date': '2026-10-04',
    'description': 'ATM CASH',
    'amount': 2000,
    'type': 'debit',
    'included': true,
  },
];

class FakeMoney implements MoneyRepository {
  FakeMoney({this.locked = false});

  final bool locked;
  final passwords = <String?>[];
  final confirmed = <(String, List<StatementLine>)>[];

  @override
  Future<List<BankAccountSummary>> bankAccounts() async => [
    const BankAccountSummary(
      id: 'BA-1',
      bankName: 'HDFC Bank',
      accountNumberMasked: '••••5678',
    ),
  ];

  @override
  Future<List<StatementLine>> parseStatement(
    File file, {
    String? password,
  }) async {
    passwords.add(password);
    if (locked && password != 'DOB1985') {
      throw ApiError.fromResponse({
        'success': false,
        'error': 'PASSWORD_REQUIRED',
        'message': 'PDF is password protected or incorrect password.',
      }, status: 401);
    }
    return StatementLine.decodeAll(parsed);
  }

  @override
  Future<void> confirmStatement(String id, List<StatementLine> lines) async =>
      confirmed.add((id, lines));

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> pump(WidgetTester tester, FakeMoney money, File file) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [moneyRepositoryProvider.overrideWithValue(money)],
      child: MaterialApp(
        theme: buildAppTheme(Brightness.dark),
        home: StatementImportScreen(pick: () async => file),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  late File file;
  setUpAll(() {
    file = File('${Directory.systemTemp.path}/statement_test.csv')
      ..writeAsStringSync('Date,Narration,Debit,Credit\n');
  });

  test('a locked PDF is its own error, not an expired session', () {
    final e = ApiError.fromResponse({
      'error': 'PASSWORD_REQUIRED',
      'message': 'locked',
    }, status: 401);
    expect(e.code, ApiErrorCode.passwordRequired);
    expect(e.isFatalAuth, isFalse);
  });

  test('lines keep what the server sent; totals keep in and out apart', () {
    final lines = StatementLine.decodeAll(parsed);
    expect(lines[1].incoming, isTrue);
    expect(lines.first.toJson()['sub_category'], 'Miscellaneous Office');
    final s = statementTotals([lines[0], lines[1], lines[2].toggled()]);
    expect(s.count, 2);
    expect(s.out, Money.fromRupees(4200));
    expect(s.inc, Money.fromRupees(52000));
    expect(lines[2].toggled().toJson()['included'], isFalse);
  });

  testWidgets('choose, untick one, import the rest to the chosen account', (
    tester,
  ) async {
    final money = FakeMoney();
    await pump(tester, money, file);

    // The size check reads the real file, which needs the real clock.
    await tester.runAsync(() async {
      await tester.tap(find.textContaining('Choose the statement'));
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pumpAndSettle();
    expect(find.text('NEFT SHREE CEMENT'), findsOneWidget);
    expect(find.text('Choose the account first'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('line-2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('HDFC Bank ••5678').last);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Import 2 as drafts'));
    await tester.pumpAndSettle();
    final (id, lines) = money.confirmed.single;
    expect(id, 'BA-1');
    expect(lines.map((l) => l.included), [true, true, false]);
  });

  testWidgets('a locked PDF asks for its password and reads it again', (
    tester,
  ) async {
    final money = FakeMoney(locked: true);
    await pump(tester, money, file);

    // The size check reads the real file, which needs the real clock.
    await tester.runAsync(() async {
      await tester.tap(find.textContaining('Choose the statement'));
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });
    await tester.pumpAndSettle();
    expect(find.text('This PDF is locked'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, 'DOB1985');
    await tester.runAsync(() async {
      await tester.tap(find.text('Open'));
      await tester.pump();
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pumpAndSettle();
    expect(money.passwords, [null, 'DOB1985']);
    expect(find.text('HP PETROL PUMP'), findsNothing);
    expect(find.textContaining('HP PETROL PUMP'), findsOneWidget);
  });
}
