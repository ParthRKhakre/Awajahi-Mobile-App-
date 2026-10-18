import 'dart:io';

import 'package:awajahi/core/theme/app_theme.dart';
import 'package:awajahi/features/contacts/bulk_import.dart';
import 'package:awajahi/features/contacts/screens/bulk_import_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// F-158 — bulk import and lorry bulk delete, against the server's
/// *BulkImportController files and truckController.bulkDeleteTrucks.

Map<String, dynamic> analysis() => {
  'success': true,
  'headers': ['Party', 'Mobile', 'GSTIN No'],
  'sampleRows': [
    {'Party': 'Shree Cement', 'Mobile': '9876543210', 'GSTIN No': '22AAA'},
  ],
  // The AI matched name and GSTIN, invented a column for email, and missed
  // the phone.
  'mapping': {'name': 'Party', 'gst_number': 'GSTIN No', 'email': 'E-mail'},
  'totalRows': 42,
};

class FakeBulk implements BulkImportRepository {
  final imported = <Map<String, String?>>[];

  @override
  Future<BulkAnalysis> analyze(BulkKind kind, File file) async =>
      BulkAnalysis.fromJson(analysis(), kind.fields);

  @override
  Future<BulkResult> import(
    BulkKind kind,
    File file, {
    required Map<String, String?> mapping,
    String? dateFormat,
  }) async {
    imported.add(mapping);
    return BulkResult.fromJson({
      'created': 40,
      'skipped': 2,
      'errors': [
        {'row': 7, 'message': 'Duplicate record'},
        {'row': 12, 'reason': 'Missing required field: name or phone'},
      ],
    });
  }

  @override
  Future<LorryDeletion> deleteLorries(List<String> truckNos) async => (
    deleted: [truckNos.first],
    kept: [for (final n in truckNos.skip(1)) (n, 'Has expense history')],
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('only columns really in the file count as matches', () {
    final a = BulkAnalysis.fromJson(analysis(), BulkKind.customers.fields);
    expect(a.mapping['name'], 'Party');
    expect(a.mapping['email'], isNull);
    expect(a.mapping['contact_number'], isNull);
    expect(missingRequired(BulkKind.customers.fields, a.mapping), [
      'Contact number',
    ]);
    expect(BulkKind.drivers.extensions, isNot(contains('pdf')));
  });

  test('results read either error shape', () {
    final r = BulkResult.fromJson({
      'created': 3,
      'skipped': 1,
      'errors': [
        {'row': 4, 'reason': 'Duplicate phone: +919876543210'},
      ],
    });
    expect(r.errors.single, (4, 'Duplicate phone: +919876543210'));
  });

  testWidgets('fix the missed column, then import', (tester) async {
    final bulk = FakeBulk();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [bulkImportRepositoryProvider.overrideWithValue(bulk)],
        child: MaterialApp(
          theme: buildAppTheme(Brightness.dark),
          home: BulkImportScreen(
            kind: BulkKind.customers,
            pick: (_) async => File('customers.xlsx'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Choose the file'));
    await tester.pumpAndSettle();
    expect(find.text('42 rows. Check which column is which:'), findsOneWidget);
    expect(find.text('e.g. Shree Cement'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Still needed: Contact number.'),
      200,
      scrollable: find.byType(Scrollable).first,
    );

    final phone = find.byKey(const ValueKey('map-contact_number'));
    await tester.scrollUntilVisible(
      phone,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(phone);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mobile').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('Still needed'), findsNothing);

    final go = find.text('Add 42 customers');
    await tester.scrollUntilVisible(
      go,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(go);
    await tester.pumpAndSettle();
    expect(bulk.imported.single['contact_number'], 'Mobile');
    expect(bulk.imported.single['email'], isNull);
    expect(find.text('40 added, 2 left out.'), findsOneWidget);
    expect(find.text('Row 7: Duplicate record'), findsOneWidget);
  });

  testWidgets('delete several lorries: says which were kept and why', (
    tester,
  ) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [bulkImportRepositoryProvider.overrideWithValue(FakeBulk())],
        child: MaterialApp(
          theme: buildAppTheme(Brightness.dark),
          home: const Scaffold(
            body: LorryBulkDeleteSheet(truckNos: ['MH40AB1234', 'MH40CD5678']),
          ),
        ),
      ),
    );
    await tester.tap(find.text('MH40AB1234'));
    await tester.tap(find.text('MH40CD5678'));
    await tester.pump();
    await tester.tap(find.text('Delete 2'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(find.text('1 deleted'), findsOneWidget);
    expect(find.text('MH40CD5678 kept: Has expense history'), findsOneWidget);
  });
}
