import 'package:awajahi/core/money/money.dart';
import 'package:awajahi/core/theme/app_theme.dart';
import 'package:awajahi/features/auth/auth_controller.dart';
import 'package:awajahi/features/auth/session.dart';
import 'package:awajahi/features/money/books_repository.dart';
import 'package:awajahi/features/money/models/bill_links.dart';
import 'package:awajahi/features/money/models/books.dart';
import 'package:awajahi/features/money/models/money_overview.dart';
import 'package:awajahi/features/money/screens/bills_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// F-148 — duplicate warning, linked expenses, paying a bill as an expense
/// and hired-lorry trips on a bill, against PurchaseInvoiceController.

Map<String, dynamic> billJson({String balance = '12000'}) => {
  'purchase_invoice_id': 'PI-1',
  'invoice_no': 'GT-118',
  'vendor_name': 'Gupta Transport',
  'category': 'TRUCK_HIRE',
  'status': 'DUE',
  'total_amount': 12000,
  'paid_amount': 0,
  'balance_amount': balance,
};

Map<String, dynamic> expenseJson(
  String id, {
  String amount = '12000',
  String? vendor,
  String? linkedTo,
}) => {
  'expense_id': id,
  'sub_category': 'Truck Hire Charges',
  'amount': amount,
  'transaction_type': 'debit',
  'status': 'submitted',
  'vendor_name': ?vendor,
  'purchase_invoice_id': ?linkedTo,
  'date': '2026-10-12T00:00:00.000Z',
};

class FakeBooks implements BooksRepository {
  FakeBooks({this.linked = const [], this.duplicate});

  List<Map<String, dynamic>> linked;
  Map<String, dynamic>? duplicate;
  final calls = <String>[];
  final bodies = <Object?>[];

  @override
  Future<List<VendorBill>> bills({BillStatus? status, String? shopId}) async =>
      VendorBill.decodeAll([billJson()]);

  @override
  Future<BillLinks> billLinks(String id) async => BillLinks.fromJson({
    'linked_expenses': linked,
    'trip_ids': ['T-9'],
  });

  @override
  Future<List<Transaction>> linkableExpenses() async => [
    Transaction.fromJson(expenseJson('EXP-A', amount: '500')),
    Transaction.fromJson(expenseJson('EXP-B', vendor: 'GUPTA TRANSPORT CO')),
  ];

  @override
  Future<void> linkExpenses(String billId, List<String> expenseIds) async {
    calls.add('link $billId');
    bodies.add(expenseIds);
  }

  @override
  Future<void> unlinkExpense(String billId, String expenseId) async =>
      calls.add('unlink $billId $expenseId');

  @override
  Future<void> billToExpense(
    String billId, {
    required num amount,
    required String mode,
    required DateTime date,
    String notes = '',
  }) async {
    calls.add('expense $billId');
    bodies.add({'amount': amount, 'mode': mode});
  }

  @override
  Future<BillDuplicate?> checkDuplicate({
    required String vendor,
    required String number,
  }) async {
    calls.add('check $vendor $number');
    return BillDuplicate.fromJson(duplicate);
  }

  @override
  Future<VendorBill?> createBill(
    Map<String, dynamic> body, {
    required String idempotencyKey,
  }) async {
    calls.add('create');
    bodies.add(body);
    return null;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> pump(WidgetTester tester, FakeBooks books, Widget home) async {
  final all = Permissions.fromJson({
    '*': ['*'],
  });
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        booksRepositoryProvider.overrideWithValue(books),
        permissionsProvider.overrideWithValue(all),
        accessProvider.overrideWithValue(
          SessionAccess(permissions: all, isEntityLinked: false),
        ),
      ],
      child: MaterialApp(theme: buildAppTheme(Brightness.dark), home: home),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  group('decoding', () {
    test('a duplicate only when the server says so', () {
      expect(BillDuplicate.fromJson({'is_duplicate': false}), isNull);
      final d = BillDuplicate.fromJson({
        'is_duplicate': true,
        'existing_invoice': {
          'purchase_invoice_id': 'PI-1',
          'invoice_no': 'GT-118',
          'vendor_name': 'Gupta Transport',
          'total_amount': 12000,
          'invoice_date': '2026-10-01T00:00:00.000Z',
        },
      })!;
      expect(d.total, Money.fromRupees(12000));
      expect(d.number, 'GT-118');
    });

    test('linked expenses, voided ones marked', () {
      final links = BillLinks.fromJson({
        'linked_expenses': [
          expenseJson('EXP-1'),
          {...expenseJson('EXP-2'), 'status': 'voided'},
        ],
        'trip_ids': ['T-1', ''],
      });
      expect(links.expenses.map((e) => e.voided), [false, true]);
      expect(links.tripIds, ['T-1']);
    });

    test('market trips carry route and hire cost', () {
      final t = MarketTrip.decodeAll([
        {
          'trip_id': 'T-1',
          'trip_number': 'TRP-0042',
          'truck_no': 'MH40AB1234',
          'route': {
            'origin': 'Nagpur, Maharashtra',
            'destination': 'Raipur, Chhattisgarh',
          },
          'truck_hire_cost': 18500,
        },
      ]).single;
      expect(t.route, 'Nagpur → Raipur');
      expect(t.hireCost, Money.fromRupees(18500));
    });

    test('bill modes map to expense modes; Other cannot be logged', () {
      expect(expenseModeFor('bank_transfer'), 'bank');
      expect(expenseModeFor('upi'), 'upi');
      expect(expenseModeFor('other'), isNull);
    });

    test('the vendor first, then the exact amount, then the rest', () {
      final bill = VendorBill.fromJson(billJson())!;
      final ranked = rankForBill([
        Transaction.fromJson(expenseJson('X', amount: '700')),
        Transaction.fromJson(expenseJson('Y', amount: '12000')),
        Transaction.fromJson(
          expenseJson('Z', amount: '300', vendor: 'Gupta Transport Co'),
        ),
      ], bill);
      expect(ranked.map((t) => t.id), ['Z', 'Y', 'X']);
    });
  });

  testWidgets('the sheet lists what paid the bill, and unlinks', (
    tester,
  ) async {
    final books = FakeBooks(linked: [expenseJson('EXP-1', amount: '4000')]);
    await pump(tester, books, const BillsScreen());

    await tester.tap(find.text('Gupta Transport'));
    await tester.pumpAndSettle();
    expect(find.text('PAID BY'), findsOneWidget);

    await tester.tap(find.byTooltip('Unlink'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Unlink'));
    await tester.pumpAndSettle();
    expect(books.calls, contains('unlink PI-1 EXP-1'));
  });

  testWidgets('link: the vendor-matched expense is offered first', (
    tester,
  ) async {
    final books = FakeBooks();
    await pump(tester, books, const BillsScreen());

    await tester.tap(find.text('Gupta Transport'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Link an expense that paid it'));
    await tester.pumpAndSettle();

    final a = tester.getTopLeft(find.byKey(const ValueKey('linkable-EXP-A')));
    final b = tester.getTopLeft(find.byKey(const ValueKey('linkable-EXP-B')));
    expect(b.dy, lessThan(a.dy));

    await tester.tap(find.byKey(const ValueKey('linkable-EXP-B')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Link 1 · ₹12,000'));
    await tester.pumpAndSettle();
    expect(books.calls, contains('link PI-1'));
    expect(books.bodies.last, ['EXP-B']);
  });

  testWidgets('paying logs an expense by default', (tester) async {
    final books = FakeBooks();
    await pump(tester, books, const BillsScreen());

    await tester.tap(find.text('Gupta Transport'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Record a payment'));
    await tester.pumpAndSettle();
    expect(find.text('Log it as an expense too'), findsOneWidget);
    // "Other" has no expense equivalent while the switch is on.
    expect(find.widgetWithText(ChoiceChip, 'Other'), findsNothing);

    await tester.scrollUntilVisible(
      find.widgetWithText(FilledButton, 'Record'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Record'));
    await tester.pumpAndSettle();
    expect(books.calls, contains('expense PI-1'));
    expect(books.bodies.last, {'amount': 12000, 'mode': 'bank'});
  });

  testWidgets('a bill already saved asks before saving again', (tester) async {
    final books = FakeBooks(
      duplicate: {
        'is_duplicate': true,
        'existing_invoice': {
          'invoice_no': 'GT-118',
          'vendor_name': 'Gupta Transport',
          'total_amount': 12000,
        },
      },
    );
    await pump(tester, books, const BillFormScreen());

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Vendor'),
      'Gupta Transport',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Bill number (optional)'),
      'GT-118',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Amount before GST'),
      '12000',
    );
    final save = find.widgetWithText(FilledButton, 'Add bill');
    await tester.tap(save);
    await tester.pumpAndSettle();

    expect(find.text('Already added?'), findsOneWidget);
    await tester.tap(find.text("Don't save"));
    await tester.pumpAndSettle();
    expect(books.calls, ['check Gupta Transport GT-118']);

    await tester.tap(save);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save anyway'));
    await tester.pumpAndSettle();
    expect(books.calls.last, 'create');
  });
}
