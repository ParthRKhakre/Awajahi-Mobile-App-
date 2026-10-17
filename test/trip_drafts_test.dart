import 'package:awajahi/core/money/money.dart';
import 'package:awajahi/core/theme/app_theme.dart';
import 'package:awajahi/features/auth/auth_controller.dart';
import 'package:awajahi/features/auth/session.dart';
import 'package:awajahi/features/trips/models/saved_trip_draft.dart';
import 'package:awajahi/features/trips/models/trip_draft.dart';
import 'package:awajahi/features/trips/screens/trip_create_screen.dart';
import 'package:awajahi/features/trips/trip_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

/// A draft as the web's "Save Draft" leaves it: the whole emptyForm shape.
final webDraft = SavedTripDraft.fromJson({
  'draft_id': 'DRF-1',
  'last_saved_at': '2026-10-17T10:00:00.000Z',
  'form_data': {
    'ownership_mode': 'self',
    'party_id': 'P-1',
    'supplier_id': '',
    'route': {
      'origin': 'Nagpur, Maharashtra',
      'destination': 'Raipur, Chhattisgarh',
    },
    'truck_id': '',
    'truck_no': 'MH40AB1234',
    'driver_id': '',
    'materials': [
      {'name': ''},
    ],
    'guaranteed_weight': '',
    'lr': 'LR-0042',
    'fm_no': 'FM-77',
    'eway_bill_number': '123456789012',
    'ewb_validity_date': '2026-10-20',
    'billing_type': 'Fixed',
    'units': 1,
    'rate': '',
    'amount': '50000',
    'truck_hire_cost': '',
    'gst_percentage': 0,
    'start_date': '2026-10-18',
    'notes': '',
    'loading_slip': {'advance': ''},
  },
})!;

class FakeTrips implements TripRepository {
  final saved = <(String?, Map<String, Object?>)>[];

  @override
  Future<String?> saveDraft(
    Map<String, Object?> formData, {
    String? draftId,
  }) async {
    saved.add((draftId, formData));
    return draftId ?? 'DRF-new';
  }

  @override
  Future<List<SavedTripDraft>> drafts() async => [webDraft];

  @override
  Future<List<PickOption>> parties() async => const [
    PickOption(id: 'P-1', label: 'Shree Cement'),
  ];

  @override
  Future<({List<PickOption> trucks, List<PickOption> drivers})> availability({
    required bool hired,
    String? supplierId,
    DateTime? startDate,
  }) async => (trucks: const <PickOption>[], drivers: const <PickOption>[]);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<FakeTrips> pump(WidgetTester tester) async {
  final repo = FakeTrips();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        tripRepositoryProvider.overrideWithValue(repo),
        accessProvider.overrideWithValue(
          SessionAccess(
            permissions: Permissions.fromJson({
              '*': ['*'],
            }),
            isEntityLinked: false,
          ),
        ),
      ],
      child: MaterialApp.router(
        theme: buildAppTheme(Brightness.dark),
        routerConfig: GoRouter(
          initialLocation: '/new',
          routes: [
            GoRoute(
              path: '/',
              builder: (_, _) => const Scaffold(body: Text('trips')),
              routes: [
                GoRoute(
                  path: 'new',
                  builder: (_, _) => const TripCreateScreen(),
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
  group('drafts in the web form shape', () {
    test('a web draft restores every field the phone has', () {
      final d = restoreDraft(
        const TripDraft(),
        webDraft,
        names: {'P-1': 'Shree Cement'},
      );
      expect(d.origin, 'Nagpur, Maharashtra');
      expect(d.partyName, 'Shree Cement');
      expect(d.truckNo, 'MH40AB1234');
      expect(d.lr, 'LR-0042');
      expect(d.fmNo, 'FM-77');
      expect(d.ewayBillNumber, '123456789012');
      expect(d.ewbValidityDate, DateTime(2026, 10, 20, 23, 59));
      expect(d.startDate, DateTime(2026, 10, 18));
      expect(d.freight, Money.fromRupees(50000));
      expect(d.billing, BillingType.fixed);
    });

    test('what the phone saves, the web can open', () {
      final d = TripDraft(
        origin: 'Nagpur, Maharashtra',
        destination: 'Raipur, Chhattisgarh',
        partyId: 'P-1',
        startDate: DateTime(2026, 10, 18),
        truckNo: 'MH40AB1234',
        billing: BillingType.perTonne,
        units: Units.tryParse('25')!,
        rate: Money.fromRupees(2000),
        fmNo: 'FM-77',
      );
      final f = draftFormData(d);
      expect(f['start_date'], '2026-10-18');
      expect(f['fm_no'], 'FM-77');
      expect(f['units'], '25');
      expect(f['rate'], 2000);
      expect(f['amount'], '50000.00');
      expect(f['route'], {
        'origin': 'Nagpur, Maharashtra',
        'destination': 'Raipur, Chhattisgarh',
      });

      // And back again.
      final again = restoreDraft(
        const TripDraft(),
        SavedTripDraft(id: 'x', formData: f),
        names: {'P-1': 'Shree Cement'},
      );
      expect(again.units.label, '25');
      expect(again.rate, Money.fromRupees(2000));
      expect(again.fmNo, 'FM-77');
    });

    test('the list answers either shape', () {
      expect(
        SavedTripDraft.decodeAll([
          {'draft_id': 'a'},
        ]).length,
        1,
      );
      expect(
        SavedTripDraft.decodeAll({
          'drafts': [
            {'draft_id': 'a'},
            {'draft_id': ''},
          ],
        }).length,
        1,
      );
    });

    test('an empty form is not worth a draft', () {
      expect(worthDrafting(const TripDraft()), isFalse);
      expect(worthDrafting(const TripDraft(origin: 'Nagpur')), isTrue);
    });
  });

  testWidgets('leaving a started trip offers to save it as a draft', (
    tester,
  ) async {
    final repo = await pump(tester);
    await tester.enterText(find.widgetWithText(TextField, 'From'), 'Nagpur');
    await tester.pump();

    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();
    expect(find.text('Save as a draft?'), findsOneWidget);
    await tester.tap(find.text('Save draft'));
    await tester.pumpAndSettle();

    final (id, form) = repo.saved.single;
    expect(id, isNull);
    expect((form['route'] as Map)['origin'], 'Nagpur');
    expect(find.text('trips'), findsOneWidget);
  });

  testWidgets('an empty form closes without asking', (tester) async {
    await pump(tester);
    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();
    expect(find.text('trips'), findsOneWidget);
  });

  testWidgets('a draft from the list fills the form; saving updates it', (
    tester,
  ) async {
    final repo = await pump(tester);
    await tester.tap(find.byTooltip('Drafts'));
    await tester.pumpAndSettle();
    expect(find.text('Nagpur → Raipur · FM-77'), findsOneWidget);
    await tester.tap(find.text('Nagpur → Raipur · FM-77'));
    await tester.pumpAndSettle();

    expect(
      find.widgetWithText(TextField, 'Nagpur, Maharashtra'),
      findsOneWidget,
    );
    expect(find.text('Shree Cement'), findsOneWidget);

    await tester.tap(find.byTooltip('Save as draft'));
    await tester.pumpAndSettle();
    expect(repo.saved.single.$1, 'DRF-1');
  });
}
