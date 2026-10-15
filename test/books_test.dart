import 'package:awajahi/core/money/money.dart';
import 'package:awajahi/features/money/models/books.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Invoice', () {
    Map<String, dynamic> row({String status = 'DUE', Object? due}) => {
      'invoice_id': 'inv_1',
      'invoice_no': 12,
      'status': status,
      'party_name': 'Shree Cement',
      'party_id': 'P-1',
      'trip_ids': ['TRP-1', 'TRP-2'],
      'invoice_date': '2026-09-01T00:00:00.000Z',
      'due_date': due ?? '2026-09-16T00:00:00.000Z',
      // Decimal128 as the aggregate serialises it.
      'total': {r'$numberDecimal': '118000'},
      'balance': {r'$numberDecimal': '108000'},
      'freight_snapshot': {r'$numberDecimal': '100000'},
      'gst_amount': {r'$numberDecimal': '18000'},
      'gst_rate': 18,
      'payments_received': 40000,
    };

    test('outstanding is billed less what was received on its trips', () {
      final i = Invoice.fromJson(row())!;
      expect(i.label, 'INV 12');
      expect(i.outstanding, Money.fromRupees(68000));
      expect(i.tripIds, ['TRP-1', 'TRP-2']);
    });

    test('overdue only while open, past due, and owed', () {
      final now = DateTime.utc(2026, 10, 14);
      expect(Invoice.fromJson(row())!.overdue(now), isTrue);
      expect(Invoice.fromJson(row(status: 'PAID'))!.overdue(now), isFalse);
      expect(
        Invoice.fromJson(row(due: '2026-11-01T00:00:00.000Z'))!.overdue(now),
        isFalse,
      );
    });

    test('a pro forma is named as one; overpaid never goes negative', () {
      final i = Invoice.fromJson({
        'invoice_id': 'inv_2',
        'proforma_no': 4,
        'status': 'PRO_FORMA',
        'balance': 1000,
        'payments_received': 5000,
      })!;
      expect(i.label, 'Pro forma 4');
      expect(i.outstanding, Money.zero);
    });
  });

  group('VendorBill', () {
    test('reads the list under data.invoices', () {
      final bills = VendorBill.decodeAll({
        'invoices': [
          {
            'purchase_invoice_id': 'pi_1',
            'invoice_no': 'B-77',
            'vendor_name': 'Balaji Roadlines',
            'category': 'TRUCK_HIRE',
            'status': 'PARTIALLY_PAID',
            'total_amount': 45000,
            'paid_amount': 20000,
            'balance_amount': 25000,
          },
          {'vendor_name': 'no id'},
        ],
        'stats': {},
      });
      expect(bills, hasLength(1));
      expect(bills.single.category, BillCategory.truckHire);
      expect(bills.single.canPay, isTrue);
      expect(bills.single.balance, Money.fromRupees(25000));
    });
  });

  group('BillDraft', () {
    test('works out a missing GST rate from the rupees of GST', () {
      final d = BillDraft.fromJson({
        'vendor_name': 'HP Fuels',
        'taxable_amount': 10000,
        'cgst': 900,
        'sgst': 900,
        'gst_rate': 0,
        'category': 'FUEL',
        'invoice_date': '2026-10-12',
        'confidence': 0.4,
      });
      expect(d.gstRate, 18);
      expect(d.category, BillCategory.fuel);
      expect(d.date, DateTime(2026, 10, 12));
    });

    test('anything but a map is an empty draft', () {
      expect(BillDraft.fromJson(null).vendor, isNull);
    });
  });

  test('StatementPage reads rows and the total', () {
    final p = StatementPage.fromJson({
      'data': [
        {
          'ledger_id': 'L1',
          'date': '2026-10-01T00:00:00.000Z',
          'amount': {r'$numberDecimal': '2500'},
          'type': 'debit',
          'reference_type': 'advance',
          'description': 'Advance for TRP-1',
        },
        {'ledger_id': 'L2'},
      ],
      'total': 51,
    });
    expect(p.lines, hasLength(1));
    expect(p.lines.single.kindLabel, 'Advance');
    expect(p.lines.single.credit, isFalse);
    expect(p.total, 51);
  });

  test('AiQueueItem summary picks the fields worth showing', () {
    final it = AiQueueItem.fromJson({
      'queue_id': 'Q1',
      'original_name': 'diesel.jpg',
      'status': 'inbox',
      'mime_type': 'image/jpeg',
      'confidence': 0.86,
      'doc_type': 'Fuel bill',
      'extracted_fields': {
        'vendor_name': 'HP Fuels',
        'amount': 5400,
        'date': '2026-10-12',
        'truck_no': 'MH40AB1234',
      },
      'suggested_action': {'type': 'create_expense'},
    })!;
    expect(it.isImage, isTrue);
    expect(it.needsWeb, isFalse);
    expect(it.summary.map((e) => e.$1), ['From', 'Amount', 'Date', 'Lorry']);
  });

  group('VendorBill shop link', () {
    Map<String, Object?> bill({String? shopId, String? supplierId}) => {
      'purchase_invoice_id': 'pi_1',
      'vendor_name': 'Sharma Tyre House',
      'shop_id': shopId,
      'supplier_id': supplierId,
    };

    test('shop_id is read when the server sends it', () {
      expect(VendorBill.fromJson(bill(shopId: 'SHP-1'))!.shopId, 'SHP-1');
    });

    test('a SHP- supplier_id counts as a shop, as the server reads it', () {
      expect(VendorBill.fromJson(bill(supplierId: 'SHP-9'))!.shopId, 'SHP-9');
    });

    test('an ordinary supplier is not a shop', () {
      expect(VendorBill.fromJson(bill(supplierId: 'SUP-3'))!.shopId, isNull);
      expect(VendorBill.fromJson(bill())!.shopId, isNull);
    });
  });
}
