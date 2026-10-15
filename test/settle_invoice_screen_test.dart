import 'package:awajahi/core/error/api_error.dart';
import 'package:awajahi/core/theme/app_theme.dart';
import 'package:awajahi/features/auth/auth_controller.dart';
import 'package:awajahi/features/auth/session.dart';
import 'package:awajahi/features/money/books_repository.dart';
import 'package:awajahi/features/money/models/books.dart';
import 'package:awajahi/features/money/screens/settle_invoice_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// The settle screen against a fake repository: which calls it makes, and
/// that a failed settlement after a booked receipt never books it twice.

class FakeBooks implements BooksRepository {
  FakeBooks({this.open = const []});

  final List<OpenPayment> open;
  final receipts = <Map<String, dynamic>>[];
  final settlements = <Map<String, dynamic>>[];

  /// Settlements to fail before one succeeds.
  int failSettles = 0;

  @override
  Future<List<OpenPayment>> openPayments(String partyId) async => open;

  @override
  Future<String> recordOnAccount(
    Map<String, dynamic> body, {
    required String idempotencyKey,
  }) async {
    receipts.add(body);
    return 'PAY-new';
  }

  @override
  Future<void> settleInvoice(String id, Map<String, dynamic> body) async {
    settlements.add(body);
    if (failSettles > 0) {
      failSettles--;
      throw ApiError(code: ApiErrorCode.unknown, message: 'Server said no');
    }
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

final owner = Permissions.fromJson({
  '*': ['*'],
});

final _invoice = Invoice.fromJson({
  'invoice_id': 'inv_1',
  'invoice_no': 7,
  'status': 'DUE',
  'party_id': 'P-1',
  'party_name': 'Shree Cement',
  'total': 50000,
  'balance': 50000,
  'payments_received': 0,
})!;

Future<void> pump(
  WidgetTester tester,
  FakeBooks books, {
  Permissions? perms,
}) async {
  final p = perms ?? owner;
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        booksRepositoryProvider.overrideWithValue(books),
        permissionsProvider.overrideWithValue(p),
        accessProvider.overrideWithValue(
          SessionAccess(permissions: p, isEntityLinked: false),
        ),
      ],
      child: MaterialApp(
        theme: buildAppTheme(Brightness.dark),
        home: SettleInvoiceScreen(invoice: _invoice),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Finder applyButton() => find.widgetWithText(FilledButton, 'Apply ₹50,000');

void main() {
  testWidgets('an on-account payment is applied without a new receipt', (
    tester,
  ) async {
    final books = FakeBooks(
      open: [
        OpenPayment.fromJson({
          'payment_id': 'PAY-1',
          'amount': 20000,
          'payment_type': 'upi',
          'date': '2026-10-01T00:00:00.000Z',
        })!,
      ],
    );
    await pump(tester, books);

    await tester.tap(find.text('₹20,000 on account'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Apply ₹20,000'));
    await tester.pumpAndSettle();

    expect(books.receipts, isEmpty);
    expect(books.settlements, hasLength(1));
    expect(books.settlements.single['payment_id'], 'PAY-1');
    expect(books.settlements.single['amount'], '20000.00');
    expect(books.settlements.single['closes_invoice'], isFalse);
  });

  testWidgets('with nothing on account, a new payment is chosen for you', (
    tester,
  ) async {
    final books = FakeBooks();
    await pump(tester, books);

    expect(find.text('Amount received'), findsOneWidget);
    await tester.tap(applyButton());
    await tester.pumpAndSettle();

    expect(books.receipts, hasLength(1));
    expect(books.receipts.single['party_id'], 'P-1');
    expect(books.receipts.single['trip_id'], isNull);
    expect(books.receipts.single.containsKey('trip_id'), isTrue);
    expect(books.settlements.single['payment_id'], 'PAY-new');
  });

  testWidgets('a failed settlement is retried without booking the money '
      'twice', (tester) async {
    final books = FakeBooks()..failSettles = 1;
    await pump(tester, books);

    await tester.tap(applyButton());
    await tester.pumpAndSettle();
    expect(
      find.textContaining('saved on account but was not applied'),
      findsOneWidget,
    );
    expect(find.text('Just recorded, not yet applied'), findsOneWidget);

    await tester.tap(applyButton());
    await tester.pumpAndSettle();

    expect(books.receipts, hasLength(1));
    expect(books.settlements, hasLength(2));
    expect(books.settlements.last['payment_id'], 'PAY-new');
    // Same attempt, same key: the server replays rather than settling twice
    // if the first one did land.
    expect(
      books.settlements.last['idempotency_key'],
      books.settlements.first['idempotency_key'],
    );
  });

  testWidgets('closing short needs a reason and sends it', (tester) async {
    final books = FakeBooks();
    await pump(tester, books);

    await tester.enterText(find.byType(TextField).first, '49000');
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Close the invoice'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Close the invoice'));
    await tester.pumpAndSettle();
    expect(find.text('Say why the rest is written off'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('TDS deducted'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('TDS deducted'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Apply ₹49,000'));
    await tester.pumpAndSettle();

    final body = books.settlements.single;
    expect(body['amount'], '49000.00');
    expect(body['closes_invoice'], isTrue);
    expect(body['short_payment_reason'], 'TDS');
  });

  testWidgets('a role that cannot record payments only sees what is on '
      'account', (tester) async {
    final books = FakeBooks();
    await pump(
      tester,
      books,
      perms: Permissions.fromJson({
        'invoices': ['read', 'update'],
        'party_payments': ['read'],
      }),
    );

    expect(find.text('A new payment'), findsNothing);
    expect(find.textContaining('cannot record payments'), findsOneWidget);
    expect(find.text('Choose a payment to apply'), findsNothing);
    expect(find.text('Choose where the money came from'), findsOneWidget);
  });
}
