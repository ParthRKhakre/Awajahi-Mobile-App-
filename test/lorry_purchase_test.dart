import 'package:awajahi/core/money/money.dart';
import 'package:awajahi/core/theme/app_theme.dart';
import 'package:awajahi/features/auth/auth_controller.dart';
import 'package:awajahi/features/auth/session.dart';
import 'package:awajahi/features/contacts/contacts_controller.dart';
import 'package:awajahi/features/contacts/models/contact.dart';
import 'package:awajahi/features/contacts/models/lorry_purchase.dart';
import 'package:awajahi/features/contacts/screens/contact_form_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

class FakeContacts implements ContactsRepository {
  final updates = <Map<String, dynamic>>[];

  @override
  Future<void> update(
    ContactKind kind,
    String id,
    Map<String, dynamic> body,
  ) async => updates.add(body);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class NoSuppliers extends ContactsController {
  @override
  ContactsState build(ContactKind arg) => const ContactsState();
}

final lorry = Contact.fromJson({
  'truck_no': 'MH40AB1234',
  'ownership': 'Self',
  'purchase_value': 2500000,
  'purchase_date': '2024-03-12T00:00:00.000Z',
}, ContactKind.lorries);

Future<FakeContacts> pump(WidgetTester tester, Permissions perms) async {
  final repo = FakeContacts();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        contactsRepositoryProvider.overrideWithValue(repo),
        contactsProvider.overrideWith(NoSuppliers.new),
        accessProvider.overrideWithValue(
          SessionAccess(permissions: perms, isEntityLinked: false),
        ),
      ],
      // The form closes itself with context.pop(), so it needs a router
      // with somewhere to go back to.
      child: MaterialApp.router(
        theme: buildAppTheme(Brightness.dark),
        routerConfig: GoRouter(
          initialLocation: '/form',
          routes: [
            GoRoute(
              path: '/',
              builder: (_, _) => const Scaffold(body: Text('back')),
              routes: [
                GoRoute(
                  path: 'form',
                  builder: (_, _) => ContactFormScreen(
                    kind: ContactKind.lorries,
                    existing: lorry,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return repo;
}

void main() {
  group('LorryPurchase', () {
    test('reads the value and date off the record', () {
      final p = LorryPurchase.of(lorry.raw);
      expect(p.value, Money.fromRupees(2500000));
      expect(p.date!.year, 2024);
      expect(p.typed, '2500000');
    });

    test('nothing on file is empty', () {
      expect(LorryPurchase.of(const {'purchase_value': null}).isEmpty, isTrue);
    });

    test('the typed value goes up as plain rupees', () {
      expect(purchaseValueBody('25,00,000'), 2500000);
      expect(purchaseValueBody('1500.50'), 1500.5);
      expect(purchaseValueBody('  '), isNull);
      expect(() => purchaseValueBody('lots'), throwsFormatException);
      expect(() => purchaseValueBody('-5'), throwsFormatException);
    });

    test('the date goes up as yyyy-MM-dd', () {
      expect(purchaseDateBody(DateTime(2024, 3, 2)), '2024-03-02');
      expect(purchaseDateBody(null), isNull);
    });
  });

  testWidgets('a role that sees money edits the purchase value', (
    tester,
  ) async {
    final repo = await pump(
      tester,
      Permissions.fromJson({
        '*': ['*'],
      }),
    );
    final field = find.widgetWithText(
      TextFormField,
      'Purchase value (₹) (optional)',
    );
    await tester.scrollUntilVisible(
      field,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(field, '2600000');
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();

    expect(repo.updates.single['purchase_value'], 2600000);
    expect(repo.updates.single['purchase_date'], '2024-03-12');
  });

  testWidgets(
    'a role that may not see money is not shown it, and its edit leaves it alone',
    (tester) async {
      final repo = await pump(
        tester,
        Permissions.fromJson({
          'trucks': ['read', 'update'],
        }),
      );
      expect(find.textContaining('Purchase value'), findsNothing);
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();

      expect(repo.updates.single.containsKey('purchase_value'), isFalse);
      expect(repo.updates.single.containsKey('purchase_date'), isFalse);
    },
  );
}
