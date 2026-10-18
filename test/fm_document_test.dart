import 'package:awajahi/core/money/money.dart';
import 'package:awajahi/core/theme/app_theme.dart';
import 'package:awajahi/features/auth/auth_controller.dart';
import 'package:awajahi/features/auth/session.dart';
import 'package:awajahi/features/print/fm_pdf.dart';
import 'package:awajahi/features/print/print_repository.dart';
import 'package:awajahi/features/trips/fm_repository.dart';
import 'package:awajahi/features/trips/models/fm_document.dart';
import 'package:awajahi/features/trips/models/trip.dart';
import 'package:awajahi/features/trips/models/trip_ledger.dart';
import 'package:awajahi/features/trips/screens/fm_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// F-150 — the freight memo, against FMController and the web's
/// CreateFMModal form keys.

Map<String, dynamic> previewJson({String? hireCost}) => {
  'trip': {
    'trip_id': 'T1',
    'truck_no': 'MH40AB1234',
    'billing_type': 'PerTonne',
    'truck_hire_cost': ?hireCost,
    'material': [
      {'name': 'Cement', 'weight': 25},
      {'name': ''},
    ],
    'loading_slip': {'advance': 5000},
    'bachhat': 0,
    'notes': 'Unload at gate 2',
  },
  'company': {
    'name': 'Sharma Roadways',
    'gst_number': '27ABCDE1234F1Z5',
    'address': 'Plot 4, MIDC, Nagpur, Maharashtra, 440016',
    'contact_number': '9876543210',
  },
};

Trip tripJson({bool hired = false}) => Trip.fromJson({
  'trip_id': 'T1',
  'fm_no': 'FM/26/0042',
  'truck_no': 'MH40AB1234',
  'amount': 50000,
  'ownership_mode': hired ? 'supplier' : 'self',
  'route': {'origin': 'Nagpur', 'destination': 'Raipur'},
  'party': {'party_id': 'P1', 'name': 'Shree Cement'},
  'driver': {'driver_id': 'D1', 'name': 'Ramesh', 'phone': '9000000001'},
  'milestone_dates': [
    {'status': 1, 'at': '2026-10-10T04:00:00.000Z'},
  ],
});

LedgerEntry expense(String title, int rupees, {String? day}) => LedgerEntry(
  id: title,
  title: title,
  amount: Money.fromRupees(rupees),
  date: day == null ? null : DateTime.parse(day),
);

class FakeFm implements FmRepository {
  final created = <Map<String, Object?>>[];
  final keys = <String>[];
  final finalised = <String>[];

  @override
  Future<FmDocument?> create(
    Map<String, Object?> body, {
    required String idempotencyKey,
  }) async {
    created.add(body);
    keys.add(idempotencyKey);
    return FmDocument.fromJson({
      'fm_doc_id': 'FM-1',
      'status': 'Draft',
      'form_data': body['form_data'],
    });
  }

  @override
  Future<FmDocument?> update(String id, Map<String, Object?> body) async =>
      FmDocument.fromJson({
        'fm_doc_id': id,
        'status': 'Draft',
        'form_data': body['form_data'],
      });

  @override
  Future<FmDocument?> finalize(String id) async {
    finalised.add(id);
    return FmDocument.fromJson({'fm_doc_id': id, 'status': 'Finalized'});
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final ctx = TripPrintContext.fromJson(previewJson());

  group('prefill and body', () {
    test('filled the way the web fills it', () {
      final f = fmPrefill(tripJson(), ctx, now: DateTime(2026, 10, 18, 9, 5));
      expect(f['company_name'], 'Sharma Roadways');
      expect(f['company_pincode'], '440016');
      expect(f['company_city'], 'Nagpur');
      expect(f['challan_no'], 'FM/26/0042');
      expect(f['fm_date'], '2026-10-18T09:05');
      expect(f['total_freight'], '50000');
      expect(f['advance'], '5000');
      expect(f['billing_type'], 'Per Tonne');
      expect(f['driver_name'], 'Ramesh');
      expect(f['materials'], [
        {'name': 'Cement', 'weight': '25'},
      ]);
      expect(f['bachat'], '');
      expect(f['notes'], 'Unload at gate 2');
      expect(f['loading_date'], isNotEmpty);
    });

    test('a hired lorry: hire cost as freight, owner payments as advance', () {
      final f = fmPrefill(
        tripJson(hired: true),
        TripPrintContext.fromJson(previewJson(hireCost: '42000')),
        hirePaid: Money.fromRupees(10000),
      );
      expect(f['total_freight'], '42000');
      expect(f['advance'], '10000');
    });

    test('the body the web posts', () {
      final f = fmPrefill(tripJson(), ctx);
      final b = fmBody(f, tripJson());
      expect(b['fm_no'], 'FM/26/0042');
      expect(b['challan_no'], 'FM/26/0042');
      expect(b['route'], {'origin': 'Nagpur', 'destination': 'Raipur'});
      expect(b['trip_ids'], ['T1']);
      expect(b['party_id'], 'P1');
      expect(b['form_data'], same(f));
    });

    test('what is still needed', () {
      expect(fmProblems(fmPrefill(tripJson(), ctx)), isEmpty);
      expect(fmProblems({'company_name': 'X', 'from': 'A'}), [
        'Challan number',
        'Destination',
        'Lorry number',
      ]);
    });

    test('the list answers docs inside data', () {
      final docs = FmDocument.decodeList({
        'docs': [
          {'fm_doc_id': 'FM-1', 'status': 'Finalized', 'fm_no': '42'},
          {'status': 'Draft'},
        ],
        'total': 2,
      });
      expect(docs.single.editable, isFalse);
      expect(docs.single.label, 'Freight memo · 42');
    });
  });

  group('ledger', () {
    test('grouped as FMDocumentPDF groups it', () {
      final s = fmExpenseSummary([
        expense('Diesel / Fuel', 9000),
        expense('Toll', 1200),
        expense('Diesel', 3000),
        expense('Loading Charges / Hamali', 500),
        expense('Food / Lodging', 300),
      ]);
      expect(s.map((e) => e.$1), [
        'Diesel',
        'Toll',
        'Loading',
        'Food / Lodging',
      ]);
      expect(s.first.$2, Money.fromRupees(12000));
    });

    test(
      'the PDF builds, with more expenses than fit beside the details',
      () async {
        final bytes = await buildFmPdf(
          FmPdfData(
            form: fmPrefill(tripJson(), ctx),
            company: ctx.company,
            expenses: [
              for (var i = 0; i < 30; i++)
                expense('Toll', 100 + i, day: '2026-10-1${i % 9}'),
            ],
          ),
        );
        expect(String.fromCharCodes(bytes.take(4)), '%PDF');
      },
    );
  });

  testWidgets('save draft posts with a key; finalise locks the form', (
    tester,
  ) async {
    final fm = FakeFm();
    final all = Permissions.fromJson({
      '*': ['*'],
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          fmRepositoryProvider.overrideWithValue(fm),
          accessProvider.overrideWithValue(
            SessionAccess(permissions: all, isEntityLinked: false),
          ),
        ],
        child: MaterialApp(
          theme: buildAppTheme(Brightness.dark),
          home: Scaffold(
            body: FmForm(
              trip: tripJson(),
              doc: null,
              context: (print: ctx, hirePaid: Money.zero, expenses: const []),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Save draft'));
    await tester.pumpAndSettle();
    expect(fm.created.single['challan_no'], 'FM/26/0042');
    expect(fm.keys.single, isNotEmpty);
    expect(find.text('Draft saved.'), findsOneWidget);
    // The snackbar sits over the bottom bar.
    tester
        .state<ScaffoldMessengerState>(find.byType(ScaffoldMessenger))
        .removeCurrentSnackBar();
    await tester.pumpAndSettle();

    await tester.tap(find.text('Finalise'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Finalise').last);
    await tester.pumpAndSettle();
    expect(fm.finalised, ['FM-1']);
    // Saved once, updated (not created again) before finalising.
    expect(fm.created, hasLength(1));
    expect(find.text('Save draft'), findsNothing);
    expect(
      find.text('Finalised — it can be shared, not changed.'),
      findsOneWidget,
    );
  });
}
