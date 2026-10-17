import 'package:awajahi/core/theme/app_theme.dart';
import 'package:awajahi/features/auth/auth_controller.dart';
import 'package:awajahi/features/auth/session.dart';
import 'package:awajahi/features/contacts/contacts_controller.dart';
import 'package:awajahi/features/contacts/models/contact.dart';
import 'package:awajahi/features/money/books_repository.dart';
import 'package:awajahi/features/money/models/books.dart';
import 'package:awajahi/features/money/models/new_invoice.dart';
import 'package:awajahi/features/money/screens/new_invoice_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// The new-invoice screen against a fake repository: what it posts.

class FakeBooks implements BooksRepository {
  FakeBooks(this.trips);

  final List<Map<String, dynamic>> trips;
  final created = <Map<String, Object?>>[];
  final keys = <String>[];

  @override
  Future<List<InvoiceableTrip>> invoiceableTrips(String partyId) async =>
      InvoiceableTrip.decodeAll(trips);

  @override
  Future<Invoice?> createInvoice(
    Map<String, Object?> body, {
    required String idempotencyKey,
  }) async {
    created.add(body);
    keys.add(idempotencyKey);
    return null;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeCustomers extends ContactsController {
  @override
  ContactsState build(ContactKind arg) => ContactsState(
    rows: [
      Contact.fromJson({
        'party_id': 'P-1',
        'name': 'Shree Cement',
      }, ContactKind.customers),
    ],
  );
}

Map<String, dynamic> trip(String id, String freight, {String advance = '0'}) =>
    {
      'trip_id': id,
      'fm_no': 'FM-$id',
      'status': 4,
      'route': {
        'origin': 'Nagpur, Maharashtra',
        'destination': 'Raipur, Chhattisgarh',
      },
      '_invoiceablePreview': {
        'freight': freight,
        'charges_total': '0',
        'advances_total': advance,
      },
    };

final owner = SessionUser(
  userId: 'u1',
  name: 'Owner',
  email: 'o@example.com',
  phone: '',
  roleName: 'owner',
  activeTenantId: 'u1',
  memberships: const [],
  permissions: Permissions.fromJson({
    '*': ['*'],
  }),
  mustChangePassword: false,
  isPremium: false,
);

Future<void> pump(
  WidgetTester tester,
  FakeBooks books, {
  SessionUser? user,
}) async {
  final u = user ?? owner;
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        booksRepositoryProvider.overrideWithValue(books),
        contactsProvider.overrideWith(FakeCustomers.new),
        sessionProvider.overrideWithValue(u),
        accessProvider.overrideWithValue(
          SessionAccess(permissions: u.permissions, isEntityLinked: false),
        ),
      ],
      child: MaterialApp(
        theme: buildAppTheme(Brightness.dark),
        home: const NewInvoiceScreen(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> chooseCustomerAndRoute(WidgetTester tester) async {
  await tester.tap(find.byType(DropdownButtonFormField<String>));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Shree Cement').last);
  await tester.pumpAndSettle();
  await tester.tap(find.textContaining('Nagpur → Raipur'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a pro forma for every trip on the route, by default', (
    tester,
  ) async {
    final books = FakeBooks([trip('T1', '40000'), trip('T2', '10000')]);
    await pump(tester, books);
    await chooseCustomerAndRoute(tester);

    expect(find.text('2 of 2 trips'), findsOneWidget);
    await tester.tap(find.text('Make pro forma · ₹50,000'));
    await tester.pumpAndSettle();

    final body = books.created.single;
    expect(body['party_id'], 'P-1');
    expect(body['trip_ids'], ['T1', 'T2']);
    expect(body['is_proforma'], isTrue);
    expect(body['gst_rate'], 0);
    expect(body['route'], {
      'origin': 'Nagpur, Maharashtra',
      'destination': 'Raipur, Chhattisgarh',
    });
  });

  testWidgets('unticking a trip leaves it off the invoice and the total', (
    tester,
  ) async {
    final books = FakeBooks([trip('T1', '40000'), trip('T2', '10000')]);
    await pump(tester, books);
    await chooseCustomerAndRoute(tester);

    await tester.tap(find.text('FM-T2'));
    await tester.pumpAndSettle();
    expect(find.text('1 of 2 trips'), findsOneWidget);
    await tester.tap(find.text('Make pro forma · ₹40,000'));
    await tester.pumpAndSettle();

    expect(books.created.single['trip_ids'], ['T1']);
  });

  testWidgets('a tax invoice asks first, then posts once', (tester) async {
    final books = FakeBooks([trip('T1', '40000', advance: '5000')]);
    await pump(tester, books);
    await chooseCustomerAndRoute(tester);

    await tester.tap(find.text('Tax invoice'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Balance due'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Balance due'), findsOneWidget);
    await tester.tap(find.text('Make tax invoice · ₹40,000'));
    await tester.pumpAndSettle();

    expect(find.text('Make a tax invoice?'), findsOneWidget);
    expect(books.created, isEmpty);
    await tester.tap(find.text('Make invoice'));
    await tester.pumpAndSettle();

    expect(books.created.single['is_proforma'], isFalse);
    expect(books.keys.single, isNotEmpty);
  });

  testWidgets('a staff login is told why, and offered nothing', (tester) async {
    final staff = SessionUser(
      userId: 'u2',
      name: 'Accountant',
      email: 'a@example.com',
      phone: '',
      roleName: 'accountant',
      activeTenantId: 'u1',
      memberships: const [],
      permissions: owner.permissions,
      mustChangePassword: false,
      isPremium: false,
    );
    await pump(tester, FakeBooks(const []), user: staff);

    expect(find.text("Only the owner's login, for now"), findsOneWidget);
    expect(find.byType(DropdownButtonFormField<String>), findsNothing);
  });
}
