import 'package:awajahi/core/money/money.dart';
import 'package:awajahi/features/capture/models/expense_draft.dart';
import 'package:awajahi/features/documents/models/quick_upload.dart';
import 'package:awajahi/features/trips/models/trip.dart';
import 'package:flutter_test/flutter_test.dart';

/// `POST /quick-upload/analyze` answers flat — no `data` envelope around the
/// whole thing — with the LLM's extraction under `data`.
Map<String, dynamic> analysis(
  String category, {
  Map<String, dynamic>? data,
  double confidence = 0.9,
  int totalRows = 1,
  String? reasoning,
}) => {
  'success': true,
  'category': category,
  'confidence': confidence,
  'reasoning': reasoning,
  'data': data,
  'totalRows': totalRows,
  'sampleRows': null,
  'headers': null,
  'mapping': null,
  'dateFormat': null,
};

Trip trip(String id, {int status = 2, String? lr, String? fm, String? truck}) =>
    Trip.fromJson({
      'trip_id': id,
      'trip_number': id,
      'status': status,
      'route': {'origin': 'Nagpur', 'destination': 'Raipur'},
      'amount': 50000,
      'lr': lr,
      'fm_no': fm,
      'truck_no': truck,
    });

void main() {
  group('kind', () {
    test('every server category decodes', () {
      expect(QuickKind.parse('bilty'), QuickKind.bilty);
      expect(QuickKind.parse('eway_bill'), QuickKind.ewayBill);
      expect(QuickKind.parse('delivery_challan'), QuickKind.deliveryChallan);
      expect(QuickKind.parse('pod'), QuickKind.pod);
      expect(QuickKind.parse('expense'), QuickKind.expense);
      expect(QuickKind.parse('customer_list'), QuickKind.customerList);
    });

    test('anything new is unknown, not a crash', () {
      expect(QuickKind.parse('gst_return'), QuickKind.unknown);
      expect(QuickKind.parse(null), QuickKind.unknown);
    });

    test('papers, lists and the rest are disjoint', () {
      for (final k in QuickKind.values) {
        final groups = [k.isPaper, k.isList, k == QuickKind.expense];
        expect(
          groups.where((g) => g).length,
          k == QuickKind.unknown ? 0 : 1,
          reason: k.wire,
        );
      }
    });
  });

  group('analysis', () {
    test('a paper keeps what was read off it', () {
      final a = QuickAnalysis.fromJson(
        analysis(
          'bilty',
          data: {
            'reference_number': 'LR/4471',
            'date': '2026-09-28',
            'vehicle_no': 'MH 12 AB 1234',
            'from_location': 'Nagpur',
            'to_location': 'Raipur',
          },
        ),
      );
      expect(a.kind, QuickKind.bilty);
      expect(a.paper.reference, 'LR/4471');
      expect(a.paper.date, DateTime(2026, 9, 28));
      expect(a.paper.summary, contains('Nagpur → Raipur'));
    });

    test('the string "null" from an LLM is no value', () {
      final a = QuickAnalysis.fromJson(
        analysis('pod', data: {'reference_number': 'null', 'vehicle_no': ''}),
      );
      expect(a.paper.reference, isNull);
      expect(a.paper.vehicleNo, isNull);
      expect(a.paper.summary, isNull);
    });

    test('an unrecognised scan carries its reason', () {
      final a = QuickAnalysis.fromJson(
        analysis(
          'unknown',
          confidence: 0,
          reasoning: 'This appears to be a scanned PDF with no readable text.',
        ),
      );
      expect(a.kind, QuickKind.unknown);
      expect(a.reasoning, startsWith('This appears'));
    });

    test('a list reports its rows', () {
      final a = QuickAnalysis.fromJson(analysis('driver_list', totalRows: 42));
      expect(a.kind.isList, isTrue);
      expect(a.rows, 42);
    });

    test('an impossible date is dropped, not rolled over', () {
      final a = QuickAnalysis.fromJson(
        analysis('pod', data: {'date': '2026-13-40'}),
      );
      expect(a.paper.date, isNull);
    });
  });

  group('receipt to draft', () {
    QuickReceipt receipt(Map<String, dynamic> data) =>
        QuickAnalysis.fromJson(analysis('expense', data: data)).receipt;

    test('fuel lands on a trip as diesel', () {
      final d =
          receipt({
            'amount': 14200,
            'category': 'Fuel',
            'vendor_name': 'HP Petrol Pump',
            'payment_mode': 'UPI',
            'date': '2026-09-30',
          }).toDraft(
            receiptPath: '/tmp/r.jpg',
            receiptMime: 'image/jpeg',
            now: DateTime(2026, 10, 4),
          );
      expect(d.amount, Money.fromRupees(14200));
      expect(d.category, ExpenseCategory.trip);
      expect(d.subCategory, 'Diesel / Fuel');
      expect(d.mode, PaymentMode.upi);
      expect(d.date, DateTime(2026, 9, 30));
      expect(d.receiptPath, '/tmp/r.jpg');
      expect(d.notes, 'HP Petrol Pump');
      // Never linked for the person: which trip is their call.
      expect(d.linkId, isNull);
    });

    test('maintenance goes to the lorry, salary to the driver', () {
      ExpenseDraft draftFor(String cat) => receipt({
        'amount': 100,
        'category': cat,
      }).toDraft(receiptPath: 'x', receiptMime: 'image/jpeg');
      expect(draftFor('Maintenance').category, ExpenseCategory.truck);
      expect(draftFor('Driver Salary').category, ExpenseCategory.driverAdvance);
    });

    test('"Other" leaves the sub-category for the person', () {
      final d = receipt({
        'amount': 100,
        'category': 'Other',
      }).toDraft(receiptPath: 'x', receiptMime: 'image/jpeg');
      expect(d.subCategory, isNull);
      expect(d.canSubmit, isFalse);
    });

    test('a future date is a misread and is dropped', () {
      final d = receipt({'amount': 100, 'date': '2027-01-01'}).toDraft(
        receiptPath: 'x',
        receiptMime: 'image/jpeg',
        now: DateTime(2026, 10, 4),
      );
      expect(d.date, isNull);
    });

    test('a formatted amount still reads, a junk one is empty', () {
      expect(receipt({'amount': '₹1,200'}).amount, Money.fromRupees(1200));
      expect(receipt({'amount': 'Rs. 1,200/-'}).amount, Money.fromRupees(1200));
      expect(receipt({'amount': 'about a thousand'}).amount, Money.zero);
      expect(receipt({'amount': -50}).amount, Money.zero);
    });

    test('the plate goes in the note, not the link', () {
      final d = receipt({
        'amount': 300,
        'category': 'Toll',
        'truck_no': 'MH12AB1234',
        'invoice_no': 'T-88',
      }).toDraft(receiptPath: 'x', receiptMime: 'image/jpeg');
      expect(d.notes, 'Bill T-88 · Lorry MH12AB1234');
      expect(d.linkId, isNull);
    });
  });

  group('trip suggestion', () {
    test('an LR match wins, however it is punctuated', () {
      final trips = [trip('a', lr: 'LR-4471'), trip('b', lr: '9000')];
      final t = suggestTrip(const QuickPaper(reference: 'lr 4471'), trips);
      expect(t?.id, 'a');
    });

    test('the FM number counts as a reference too', () {
      final trips = [trip('a', fm: 'FM/2026/0042')];
      expect(
        suggestTrip(const QuickPaper(reference: 'FM-2026-0042'), trips)?.id,
        'a',
      );
    });

    test('two trips with the same number means no suggestion', () {
      final trips = [trip('a', lr: '4471'), trip('b', lr: '4471')];
      expect(suggestTrip(const QuickPaper(reference: '4471'), trips), isNull);
    });

    test('a plate matches only an active trip', () {
      final trips = [
        trip('done', status: 5, truck: 'MH 12 AB 1234'),
        trip('live', status: 2, truck: 'MH12AB1234'),
      ];
      expect(
        suggestTrip(const QuickPaper(vehicleNo: 'mh-12-ab-1234'), trips)?.id,
        'live',
      );
    });

    test('a plate on finished trips only is no suggestion', () {
      final trips = [trip('done', status: 5, truck: 'MH12AB1234')];
      expect(
        suggestTrip(const QuickPaper(vehicleNo: 'MH12AB1234'), trips),
        isNull,
      );
    });

    test('nothing to go on, nothing suggested', () {
      expect(suggestTrip(QuickPaper.empty, [trip('a', lr: '1')]), isNull);
    });
  });
}
