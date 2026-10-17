import 'package:awajahi/core/money/money.dart';
import 'package:awajahi/core/theme/app_theme.dart';
import 'package:awajahi/features/auth/auth_controller.dart';
import 'package:awajahi/features/auth/session.dart';
import 'package:awajahi/features/trips/models/trip_draft.dart';
import 'package:awajahi/features/trips/models/trip_template.dart';
import 'package:awajahi/features/trips/trip_controller.dart';
import 'package:awajahi/features/trips/widgets/template_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// A template as the web's SaveTemplateModal leaves it on the server.
final webTemplate = TripTemplate.fromJson({
  'template_id': 'TPL-1',
  'name': 'Shree – Raipur',
  'use_count': 4,
  'form_data': {
    'ownership_mode': 'supplier',
    'party_id': 'P-1',
    'supplier_id': 'S-1',
    'route': {
      'origin': 'Nagpur, Maharashtra',
      'destination': 'Raipur, Chhattisgarh',
    },
    'truck_no': 'MH40AB1234',
    'driver_id': 'D-1',
    'billing_type': 'PerTonne',
    'rate': '2000',
    'truck_hire_cost': 30000,
    'materials': [
      {'name': 'Cement'},
    ],
    'guaranteed_weight': '25 MT',
    'notes': 'Unload at gate 2',
  },
})!;

class FakeTrips implements TripRepository {
  FakeTrips(this.rows);

  final List<TripTemplate> rows;
  final saved = <Map<String, Object?>>[];

  @override
  Future<List<TripTemplate>> templates() async => rows;

  @override
  Future<void> saveTemplate({
    required String name,
    String description = '',
    required Map<String, Object?> formData,
  }) async => saved.add({'name': name, 'form_data': formData});

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('a template from the web', () {
    test('reads the web form keys', () {
      expect(webTemplate.hired, isTrue);
      expect(webTemplate.billing, BillingType.perTonne);
      expect(webTemplate.rate, Money.fromRupees(2000));
      expect(webTemplate.hireCost, Money.fromRupees(30000));
      expect(webTemplate.routeLabel, 'Nagpur → Raipur');
    });

    test('fills the form, names looked up, per-trip numbers untouched', () {
      final base = TripDraft(startDate: DateTime(2026, 10, 18), fmNo: 'FM-77');
      final d = applyTemplate(
        base,
        webTemplate,
        names: {
          'P-1': 'Shree Cement',
          'S-1': 'Ganesh Carriers',
          'D-1': 'Ramesh',
        },
      );
      expect(d.origin, 'Nagpur, Maharashtra');
      expect(d.partyId, 'P-1');
      expect(d.partyName, 'Shree Cement');
      expect(d.hired, isTrue);
      expect(d.supplierName, 'Ganesh Carriers');
      expect(d.hireCost, Money.fromRupees(30000));
      expect(d.truckNo, 'MH40AB1234');
      expect(d.driverName, 'Ramesh');
      expect(d.billing, BillingType.perTonne);
      expect(d.rate, Money.fromRupees(2000));
      expect(d.notes, 'Unload at gate 2');
      expect(d.startDate, DateTime(2026, 10, 18));
      expect(d.fmNo, 'FM-77');
    });

    test('an id it cannot name is left for the user to pick again', () {
      final d = applyTemplate(const TripDraft(), webTemplate);
      expect(d.partyId, isNull);
      expect(d.driverId, isNull);
      expect(d.supplierId, isNull);
      expect(d.truckNo, 'MH40AB1234');
    });
  });

  test('a template saved from the phone uses the web form keys', () {
    final d = TripDraft(
      origin: 'Nagpur, Maharashtra',
      destination: 'Raipur, Chhattisgarh',
      partyId: 'P-1',
      truckNo: 'MH40AB1234',
      billing: BillingType.perTonne,
      rate: Money.fromRupees(2000),
      freight: Money.fromRupees(50000),
      fmNo: 'FM-77',
      lr: 'LR-1',
    );
    expect(templateFormData(d), {
      'ownership_mode': 'self',
      'party_id': 'P-1',
      'route': {
        'origin': 'Nagpur, Maharashtra',
        'destination': 'Raipur, Chhattisgarh',
      },
      'truck_no': 'MH40AB1234',
      'billing_type': 'PerTonne',
      'rate': 2000,
    });
  });

  testWidgets('the sheet lists templates and saves the form as one', (
    tester,
  ) async {
    final repo = FakeTrips([webTemplate]);
    TripTemplate? picked;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          tripRepositoryProvider.overrideWithValue(repo),
          accessProvider.overrideWithValue(
            SessionAccess(
              permissions: Permissions.fromJson({
                'trips': ['read', 'create'],
              }),
              isEntityLinked: false,
            ),
          ),
        ],
        child: MaterialApp(
          theme: buildAppTheme(Brightness.dark),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () async =>
                    picked = await showModalBottomSheet<TripTemplate>(
                      context: context,
                      isScrollControlled: true,
                      builder: (_) => const TemplateSheet(
                        draft: TripDraft(
                          origin: 'Nagpur, Maharashtra',
                          destination: 'Raipur, Chhattisgarh',
                          partyId: 'P-1',
                          partyName: 'Shree Cement',
                        ),
                      ),
                    ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('Shree – Raipur'), findsOneWidget);
    expect(find.textContaining('used 4×'), findsOneWidget);
    // No trips:delete, so no delete button.
    expect(find.byTooltip('Delete template'), findsNothing);

    await tester.tap(find.text('Save this trip as a template'));
    await tester.pumpAndSettle();
    expect(
      find.widgetWithText(TextField, 'Shree Cement – Raipur'),
      findsOneWidget,
    );
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(repo.saved.single['name'], 'Shree Cement – Raipur');

    await tester.tap(find.text('Shree – Raipur'));
    await tester.pumpAndSettle();
    expect(picked?.id, 'TPL-1');
  });
}
