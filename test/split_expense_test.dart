import 'package:awajahi/core/error/api_error.dart';
import 'package:awajahi/core/money/money.dart';
import 'package:awajahi/core/theme/app_theme.dart';
import 'package:awajahi/features/capture/capture_controller.dart';
import 'package:awajahi/features/capture/expense_heads.dart';
import 'package:awajahi/features/capture/models/expense_draft.dart';
import 'package:awajahi/features/capture/models/split_draft.dart';
import 'package:awajahi/features/capture/screens/split_expense_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

class FakeCapture implements CaptureController {
  final splits = <Map<String, dynamic>>[];

  @override
  Future<ApiError?> logSplit(SplitDraft draft) async {
    splits.add(draft.toJson());
    return null;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

SplitLine lorry(String plate, int rupees) => SplitLine(
  category: ExpenseCategory.truck,
  subCategory: 'Diesel / Fuel',
  amount: Money.fromRupees(rupees),
  linkId: plate,
  linkLabel: plate,
);

void main() {
  group('SplitDraft', () {
    test('three lorries on one diesel bill', () {
      final d = SplitDraft(
        total: Money.fromRupees(30000),
        mode: PaymentMode.fuelCard,
        date: DateTime.utc(2026, 10, 18, 6),
        lines: [
          lorry('MH40AB1234', 10000),
          lorry('MH40AB5678', 10000),
          lorry('MH40AB9012', 10000),
        ],
      );
      expect(d.canSubmit, isTrue);
      final body = d.toJson();
      expect(body['payment_mode'], 'fuel_card');
      expect(body['mode'], 'direct');
      expect(body['total_amount'], '30000.00');
      expect((body['lines'] as List).length, 3);
      expect((body['lines'] as List).first, {
        'category': 'truck',
        'sub_category': 'Diesel / Fuel',
        'amount': '10000.00',
        'truck_id': 'MH40AB1234',
        'has_bill': false,
      });
    });

    test('blank lines are not sent; half-filled ones block', () {
      final d = SplitDraft(
        total: Money.fromRupees(2000),
        lines: [lorry('A', 1000), lorry('B', 1000), const SplitLine()],
      );
      expect(d.canSubmit, isTrue);
      expect((d.toJson()['lines'] as List).length, 2);

      final half = d.withLine(2, SplitLine(amount: Money.fromRupees(5)));
      expect(half.blocker, 'Line 3: choose the expense head');
    });

    test('a lorry line needs its lorry; an office line does not', () {
      final d = SplitDraft(
        total: Money.fromRupees(2000),
        lines: [
          SplitLine(
            category: ExpenseCategory.truck,
            subCategory: 'Tyres',
            amount: Money.fromRupees(1000),
          ),
          SplitLine(
            category: ExpenseCategory.office,
            subCategory: 'Rent',
            amount: Money.fromRupees(1000),
          ),
        ],
      );
      expect(d.blocker, 'Line 1: choose the lorry');
      expect(
        d.lines[1].toJson(hasBill: false).containsKey('truck_id'),
        isFalse,
      );
    });

    test('a shortfall goes up and is shown as left over', () {
      final d = SplitDraft(
        total: Money.fromRupees(2500),
        lines: [lorry('A', 1000), lorry('B', 1000)],
      );
      expect(d.canSubmit, isTrue);
      expect(d.unallocated, Money.fromRupees(500));
    });

    test('lines over the total are refused before the server sees them', () {
      final d = SplitDraft(
        total: Money.fromRupees(1500),
        lines: [lorry('A', 1000), lorry('B', 1000)],
      );
      expect(d.blocker, 'The lines add up to ₹500 more than the bill');
    });

    test('sharing the rest equally, the odd paisa to the first', () {
      final d = SplitDraft(
        total: Money.fromPaise(1000001),
        lines: const [SplitLine(), SplitLine(), SplitLine()],
      ).spreadRemainder();
      expect(d.lines.map((l) => l.amount.paise), [333334, 333334, 333333]);
      expect(d.allocated, d.total);
    });

    test('at least two lines, at most twenty', () {
      var d = const SplitDraft();
      expect(d.removeLine(0).lines.length, 2);
      for (var i = 0; i < 25; i++) {
        d = d.addLine();
      }
      expect(d.lines.length, 20);
    });
  });

  testWidgets('split an office bill in two and save it to the queue', (
    tester,
  ) async {
    final capture = FakeCapture();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          captureControllerProvider.overrideWithValue(capture),
          expenseHeadsProvider.overrideWith((_) async => ExpenseHeads.empty),
        ],
        child: MaterialApp.router(
          theme: buildAppTheme(Brightness.dark),
          routerConfig: GoRouter(
            initialLocation: '/split',
            routes: [
              GoRoute(
                path: '/',
                builder: (_, _) => const Scaffold(body: Text('home')),
                routes: [
                  GoRoute(
                    path: 'split',
                    builder: (_, _) => const SplitExpenseScreen(),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextField, 'Bill total'),
      '3000',
    );
    await tester.pump();

    for (final i in [0, 1]) {
      await tester.scrollUntilVisible(
        find.text('Share ${i + 1}'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      final card = find
          .ancestor(
            of: find.text('Share ${i + 1}'),
            matching: find.byType(Container),
          )
          .first;
      await tester.ensureVisible(card);
      await tester.tap(
        find.descendant(of: card, matching: find.text('Office')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(of: card, matching: find.text('Expense head')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(i == 0 ? 'Rent' : 'Utilities'));
      await tester.pumpAndSettle();
    }

    await tester.ensureVisible(find.text('Share the rest equally'));
    await tester.tap(find.text('Share the rest equally'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save the split'));
    await tester.pumpAndSettle();

    final body = capture.splits.single;
    final lines = body['lines'] as List;
    expect(body['total_amount'], '3000.00');
    expect(lines.map((l) => l['sub_category']), ['Rent', 'Utilities']);
    expect(lines.map((l) => l['amount']), ['1500.00', '1500.00']);
    expect(find.text('home'), findsOneWidget);
  });
}
