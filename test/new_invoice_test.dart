import 'package:awajahi/core/money/money.dart';
import 'package:awajahi/features/auth/session.dart';
import 'package:awajahi/features/money/models/new_invoice.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> trip(
  String id, {
  String origin = 'Nagpur, Maharashtra',
  String destination = 'Raipur, Chhattisgarh',
  String freight = '50000.00',
  String charges = '0.00',
  String advance = '0.00',
}) => {
  'trip_id': id,
  'fm_no': 'FM-$id',
  'status': 4,
  'truck_no': 'MH40AB1234',
  'route': {'origin': origin, 'destination': destination},
  // As /trips/invoiceable sends it: the raw lean document, Decimal128 and all.
  'amount': {r'$numberDecimal': freight},
  '_invoiceablePreview': {
    'freight': freight,
    'charges_total': charges,
    'advances_total': advance,
  },
};

SessionUser user({required String id, required String tenant}) => SessionUser(
  userId: id,
  name: 'A',
  email: 'a@example.com',
  phone: '',
  roleName: 'owner',
  activeTenantId: tenant,
  memberships: const [],
  permissions: Permissions.empty,
  mustChangePassword: false,
  isPremium: false,
);

void main() {
  test('reads the server preview figures off a raw invoiceable trip', () {
    final t = InvoiceableTrip.fromJson(
      trip('T1', charges: '1500.50', advance: '10000.00'),
    )!;
    expect(t.id, 'T1');
    expect(t.freight, Money.fromRupees(50000));
    expect(t.charges.paise, 150050);
    expect(t.advances, Money.fromRupees(10000));
    expect(t.trip.referenceLabel, 'FM-T1');
  });

  test('groups trips by route, case-blind, in the order sent', () {
    final trips = InvoiceableTrip.decodeAll([
      trip('T1'),
      trip('T2', destination: 'Pune, Maharashtra'),
      trip(
        'T3',
        origin: 'nagpur, maharashtra',
        destination: 'raipur, chhattisgarh',
      ),
      {'no': 'id'},
    ]);
    final routes = InvoiceRoute.group(trips);
    expect(routes.length, 2);
    expect(routes.first.trips.map((t) => t.id), ['T1', 'T3']);
    expect(routes.first.origin, 'Nagpur, Maharashtra');
    expect(routes.last.destination, 'Pune, Maharashtra');
  });

  test(
    'totals follow InvoiceService: GST on freight + charges, advance off the total',
    () {
      final trips = InvoiceableTrip.decodeAll([
        trip('T1', freight: '40000.00', charges: '2000.00', advance: '5000.00'),
        trip('T2', freight: '10000.00'),
      ]);
      final t = InvoiceTotals.of(trips, 18);
      expect(t.subtotal, Money.fromRupees(52000));
      expect(t.gst, Money.fromRupees(9360));
      expect(t.total, Money.fromRupees(61360));
      expect(t.balance, Money.fromRupees(56360));
    },
  );

  test('GST on an odd amount rounds to the paisa', () {
    final t = InvoiceTotals.of(
      InvoiceableTrip.decodeAll([trip('T1', freight: '1234.57')]),
      5,
    );
    // 5% of 1234.57 = 61.7285
    expect(t.gst.paise, 6173);
  });

  test('the body matches what the web posts', () {
    final route = InvoiceRoute.group(
      InvoiceableTrip.decodeAll([trip('T1')]),
    ).single;
    final body = newInvoiceBody(
      partyId: 'P-1',
      route: route,
      tripIds: ['T1'],
      dueDate: DateTime(2026, 11, 1),
      gstRate: 12,
      proForma: false,
      notes: '  Pay within 15 days ',
    );
    expect(body, {
      'party_id': 'P-1',
      'route': {
        'origin': 'Nagpur, Maharashtra',
        'destination': 'Raipur, Chhattisgarh',
      },
      'trip_ids': ['T1'],
      'due_date': '2026-11-01',
      'gst_rate': 12,
      'notes': 'Pay within 15 days',
      'is_proforma': false,
    });
  });

  group('canCreateInvoice', () {
    final full = SessionAccess(
      permissions: Permissions.fromJson({
        '*': ['*'],
      }),
      isEntityLinked: false,
    );

    test('the owner in their own company may', () {
      expect(canCreateInvoice(user(id: 'u1', tenant: 'u1'), full), isTrue);
    });

    test('nobody else, until BE-26: the server would save it under them, not '
        'the company', () {
      expect(canCreateInvoice(user(id: 'u2', tenant: 'u1'), full), isFalse);
    });

    test('not without invoices:create', () {
      final a = SessionAccess(
        permissions: Permissions.fromJson({
          'invoices': ['read'],
          'expenses': ['read'],
          'trips': ['read'],
          'parties': ['read'],
        }),
        isEntityLinked: false,
      );
      expect(canCreateInvoice(user(id: 'u1', tenant: 'u1'), a), isFalse);
    });

    test('never for an outside party', () {
      final a = SessionAccess(
        permissions: full.permissions,
        isEntityLinked: true,
      );
      expect(canCreateInvoice(user(id: 'u1', tenant: 'u1'), a), isFalse);
    });
  });
}
