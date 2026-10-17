import 'dart:io';

import 'package:awajahi/core/money/money.dart';
import 'package:awajahi/features/money/models/books.dart';
import 'package:awajahi/features/print/bilty_pdf.dart';
import 'package:awajahi/features/print/invoice_pdf.dart';
import 'package:awajahi/features/print/print_kit.dart';
import 'package:awajahi/features/print/print_repository.dart';
import 'package:awajahi/features/print/screens/bilty_screen.dart';
import 'package:awajahi/features/trips/models/trip.dart';
import 'package:flutter_test/flutter_test.dart';

/// `invoice-preview` as TripService.getInvoicePreview builds it.
Map<String, dynamic> preview({Map<String, dynamic>? company}) => {
  'trip': {
    'trip_id': 'T1',
    'lr': 'LR-0042',
    'truck_no': 'MH40AB1234',
    'route': {
      'origin': 'Nagpur, Maharashtra',
      'destination': 'Raipur, Chhattisgarh',
    },
    'amount': {r'$numberDecimal': '50000'},
    'rate': 2000,
    'billing_type': 'PerTonne',
    'material': [
      {'name': 'Cement'},
      {'name': ''},
    ],
    'loading_slip': {'advance': 5000},
    'start_date': '2026-10-10T04:00:00.000Z',
  },
  'party': {
    'name': 'Shree Cement',
    'gst_number': '22AAAAA0000A1Z5',
    'address': 'Ring Road, Raipur',
  },
  'company':
      company ??
      {
        'name': 'Sharma Roadways Pvt Ltd',
        'gst_number': '27ABCDE1234F1Z5',
        'address': 'Plot 4, MIDC, Nagpur, Maharashtra, 440016',
        'contact_number': '9876543210',
        'branding': {
          'logo_url': null,
          'signature_url': null,
          'stamp_url': null,
        },
        'bank_details': {'bank_name': 'HDFC Bank', 'ifsc': 'HDFC0001234'},
      },
  'gst': {'type': 'IGST', 'rate': 5},
  'line_items': [
    {
      'description': 'Freight: Nagpur, Maharashtra → Raipur, Chhattisgarh',
      'lr': 'LR-0042',
      'amount': 50000,
      'billing_type': 'PerTonne',
      'units': 25,
      'rate': 2000,
      'advance': 5000,
    },
  ],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('rupeesInWords, as the web writes it', () {
    test('thousands', () {
      expect(
        rupeesInWords(56360),
        'Fifty Six Thousand Three Hundred Sixty Rupees Only',
      );
    });
    test('lakhs and crores, Indian style', () {
      expect(rupeesInWords(1062000), 'Ten Lakh Sixty Two Thousand Rupees Only');
      expect(
        rupeesInWords(12345678),
        'One Crore Twenty Three Lakh Forty Five Thousand Six Hundred '
        'Seventy Eight Rupees Only',
      );
    });
    test('zero', () => expect(rupeesInWords(0), 'Zero Only'));
  });

  test('reads company, customer, GST split and the freight line', () {
    final p = TripPrintContext.fromJson(preview());
    expect(p.company!.name, 'Sharma Roadways Pvt Ltd');
    expect(p.company!.city, 'Nagpur');
    expect(p.company!.ifsc, 'HDFC0001234');
    expect(p.party!.gstin, '22AAAAA0000A1Z5');
    expect(p.interstate, isTrue);
    expect(p.line.lr, 'LR-0042');
    expect(p.line.amount, Money.fromRupees(50000));
    expect(p.line.advance, Money.fromRupees(5000));
    expect(p.line.units, '25');
  });

  test('no company on file reads as null, not a blank name', () {
    final p = TripPrintContext.fromJson({...preview(), 'company': null});
    expect(p.company, isNull);
  });

  group('InvoicePrint', () {
    final invoice = Invoice.fromJson({
      'invoice_id': 'inv_1',
      'invoice_no': 12,
      'status': 'DUE',
      'total': '56000',
      'freight_snapshot': '50000',
      'charges_snapshot': '0',
      'advance_snapshot': '5000',
      'gst_rate': 12,
      'gst_amount': '6000',
      'trip_ids': ['T1'],
    })!;
    InvoicePrint print({required bool interstate}) => InvoicePrint(
      invoice: invoice,
      company: null,
      party: const PrintParty(name: 'Shree Cement'),
      lines: const [],
      interstate: interstate,
    );

    test('balance is the total less the trips advances', () {
      expect(print(interstate: true).balance, Money.fromRupees(51000));
    });

    test('GST is IGST across states and split within one', () {
      expect(print(interstate: true).gstLabel, 'IGST (12%)');
      expect(print(interstate: false).gstLabel, 'CGST 6% + SGST 6%');
    });

    test('a tax invoice is titled FREIGHT INVOICE', () {
      expect(print(interstate: true).title, 'FREIGHT INVOICE');
      expect(print(interstate: true).fileName, 'Invoice 12 Shree Cement.pdf');
    });

    test('builds a PDF', () async {
      final bytes = await buildInvoicePdf(
        InvoicePrint(
          invoice: invoice,
          company: TripPrintContext.fromJson(preview()).company,
          party: TripPrintContext.fromJson(preview()).party,
          lines: [TripPrintContext.fromJson(preview()).line],
          interstate: true,
        ),
      );
      expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
      final out = Platform.environment['AWAJAHI_PDF_OUT'];
      if (out != null) File('$out/invoice.pdf').writeAsBytesSync(bytes);
    });
  });

  group('bilty', () {
    final trip = Trip.fromJson({
      'trip_id': 'T1',
      'lr': 'LR-0042',
      'truck_no': 'MH40AB1234',
      'amount': 50000,
      'route': {
        'origin': 'Nagpur, Maharashtra',
        'destination': 'Raipur, Chhattisgarh',
      },
      'guaranteed_weight': '25 MT',
      'eway_bill_number': '123456789012',
    });
    final ctx = TripPrintContext.fromJson(preview());

    test('prefills from the trip, the customer and the trip document', () {
      final d = biltyPrefill(
        trip,
        ctx,
        canSeeMoney: true,
        today: DateTime(2026, 10, 17),
      );
      expect(d.lrNo, 'LR-0042');
      expect(d.consignorName, 'Shree Cement');
      expect(d.consigneeName, '');
      expect(d.consigneeAddress, 'Raipur, Chhattisgarh');
      expect(d.goods, 'Cement');
      expect(d.actualWeight, '25 MT');
      expect(d.rate, '2000 PerTonne');
      expect(d.freight, Money.fromRupees(50000));
      expect(d.ewbNo, '123456789012');
    });

    test('a role that may not see money gets TO BE BILLED', () {
      final d = biltyPrefill(trip, ctx, canSeeMoney: false);
      expect(d.freight, isNull);
    });

    test('blank fields stay blank — no sample company', () {
      const d = BiltyData(company: null);
      expect(d.lrNo, '');
      expect(d.goodsValue, '');
      expect(d.fileName, 'Bilty LR.pdf');
    });

    test('builds four landscape copies', () async {
      final bytes = await buildBiltyPdf(
        biltyPrefill(
          trip,
          ctx,
          canSeeMoney: true,
          today: DateTime(2026, 10, 17),
        ),
      );
      expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
      expect(
        RegExp(
          r'/Type\s*/Page[^s]',
        ).allMatches(String.fromCharCodes(bytes)).length,
        4,
      );
      final out = Platform.environment['AWAJAHI_PDF_OUT'];
      if (out != null) File('$out/bilty.pdf').writeAsBytesSync(bytes);
    });
  });

  test('file names keep only safe characters', () {
    expect(safeFileName('Bilty LR/0042:A.pdf'), 'Bilty LR_0042_A.pdf');
  });
}
