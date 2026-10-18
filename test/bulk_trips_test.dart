import 'dart:io';

import 'package:awajahi/core/money/money.dart';
import 'package:awajahi/core/theme/app_theme.dart';
import 'package:awajahi/features/contacts/bulk_import.dart';
import 'package:awajahi/features/trips/bulk_trips.dart';
import 'package:awajahi/features/trips/screens/bulk_trips_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// F-159 — bulk trip upload through BulkTripController and
/// BulkQueueController.

Map<String, dynamic> row(
  int i,
  String status, {
  List<Map<String, String>> errors = const [],
  bool committed = false,
}) => {
  'row_index': i,
  'status': committed ? 'committed' : status,
  'is_committed': committed,
  'raw': {
    'party_name': 'Shree Cement',
    'truck_no': i == 1 ? 'MH40' : 'MH40AB1234',
    'origin': 'Nagpur',
    'destination': 'Raipur',
    'start_date': '2026-10-0${i + 1}T00:00:00.000Z',
    'amount': 42000,
  },
  'errors': errors,
  'warnings': const [],
  if (committed) 'committed_trip_number': 'TRP-0101',
};

Map<String, dynamic> queueJson() => {
  'queue_id': 'Q1',
  'name': '18 Oct 2026 — 3 rows (Smart Excel)',
  'summary': {
    'total': 3,
    'valid': 1,
    'warnings_count': 0,
    'errors_count': 1,
    'committed': 1,
    'failed': 0,
  },
  'rows': [
    row(0, 'ready'),
    row(
      1,
      'error',
      errors: [
        {
          'field': 'truck_no',
          'message': '"MH40" is not a valid Indian truck registration number',
        },
      ],
    ),
    row(2, 'ready', committed: true),
  ],
};

class FakeTrips implements BulkTripRepository {
  final fixes = <(int, Map<String, Object?>)>[];
  var commits = 0;

  @override
  Future<List<TripQueue>> queues() async => [TripQueue.fromJson(queueJson())];

  @override
  Future<TripQueue> queue(String id) async => TripQueue.fromJson(queueJson());

  @override
  Future<QueueRow> fixRow(
    String id,
    int index,
    Map<String, Object?> patch,
  ) async {
    fixes.add((index, patch));
    return QueueRow.fromJson(row(index, 'ready'));
  }

  @override
  Future<({int added, int failed})> commit(String id, {List<int>? only}) async {
    commits++;
    return (added: 1, failed: 0);
  }

  @override
  Future<BulkAnalysis> detect(File file) async => BulkAnalysis.fromJson({
    'headers': ['Party', 'Vehicle', 'From', 'To', 'Date', 'Type'],
    'sampleRows': [
      {'Party': 'Shree Cement', 'Vehicle': 'MH40AB1234'},
    ],
    'mapping': {
      'party_name': 'Party',
      'truck_no': 'Vehicle',
      'origin': 'From',
      'destination': 'To',
      'start_date': 'Date',
      'billing_type': 'Type',
    },
    'detectedDateFormat': 'DD/MM/YYYY',
  }, tripFields);

  String? parsedWith;

  @override
  Future<String> parse(File file, Map<String, String?> mapping) async {
    parsedWith = mapping['truck_no'];
    return 'Q1';
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Widget app(FakeTrips trips, Widget home) => ProviderScope(
  overrides: [bulkTripRepositoryProvider.overrideWithValue(trips)],
  child: MaterialApp(theme: buildAppTheme(Brightness.dark), home: home),
);

void main() {
  test('a queue reads rows, states and the server summary', () {
    final q = TripQueue.fromJson(queueJson());
    expect(q.summary.addable, 1);
    expect(q.rows[1].state, RowState.error);
    expect(q.rows[1].errors.single.field, 'truck_no');
    expect(q.rows[2].state, RowState.committed);
    expect(q.rows[2].tripNumber, 'TRP-0101');
    expect(q.rows[0].f('start_date'), '2026-10-01');
    expect(q.rows[0].freight, Money.fromRupees(42000));
    expect(
      BulkAnalysis.fromJson({
        'headers': ['A'],
        'mapping': {},
        'detectedDateFormat': 'DD/MM/YYYY',
      }, tripFields).dateFormat,
      'DD/MM/YYYY',
    );
  });

  testWidgets('fix a flagged row; only the changed field is sent', (
    tester,
  ) async {
    final trips = FakeTrips();
    await tester.pumpWidget(app(trips, const TripQueueScreen(queueId: 'Q1')));
    await tester.pumpAndSettle();
    expect(find.textContaining('not a valid Indian truck'), findsOneWidget);
    expect(find.text('Add 1 trips'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('row-1')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('fix-truck_no')), 'MH40CD5678');
    await tester.scrollUntilVisible(
      find.text('Save and check again'),
      200,
      scrollable: find
          .descendant(
            of: find.byType(BottomSheet),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.tap(find.text('Save and check again'));
    await tester.pumpAndSettle();
    final (index, patch) = trips.fixes.single;
    expect(index, 1);
    expect(patch, {'truck_no': 'MH40CD5678'});
  });

  testWidgets('adding asks first, then commits the ready rows', (tester) async {
    final trips = FakeTrips();
    await tester.pumpWidget(app(trips, const TripQueueScreen(queueId: 'Q1')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add 1 trips'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Add 1'));
    await tester.pumpAndSettle();
    expect(trips.commits, 1);
    expect(find.text('1 trips added.'), findsOneWidget);
  });

  testWidgets(
    'a spreadsheet: check the columns, then it is read into a queue',
    (tester) async {
      final trips = FakeTrips();
      await tester.pumpWidget(
        app(
          trips,
          BulkTripsScreen(
            pick: (_) async => (file: File('trips.xlsx'), sheet: true),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Smart Excel'), findsOneWidget);
      await tester.tap(find.text('Upload'));
      await tester.pumpAndSettle();
      expect(find.text('Which column is which?'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Read the trips'),
        300,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.tap(find.text('Read the trips'));
      await tester.pumpAndSettle();
      expect(trips.parsedWith, 'Vehicle');
      // The new queue opens straight away.
      expect(find.text('Add 1 trips'), findsOneWidget);
    },
  );
}
