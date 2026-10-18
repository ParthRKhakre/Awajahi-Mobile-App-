import 'package:awajahi/core/theme/app_theme.dart';
import 'package:awajahi/features/home/activity_log.dart';
import 'package:awajahi/features/home/models/dashboard.dart';
import 'package:awajahi/features/home/screens/activity_log_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// F-153 — the activity log, against dashboardService.getAllActivity.

Map<String, dynamic> row(int i) => {
  'id': 'A$i',
  'action': 'CREATED',
  'entity': 'INVOICE',
  'summary': 'Invoice $i created',
  'actor_name': 'Owner',
  'created_at': '2026-10-18T05:00:00.000Z',
};

class FakeLog implements ActivityLogRepository {
  FakeLog({this.total = 3});

  final int total;
  final asked = <({int page, String search, String entity})>[];

  @override
  Future<ActivityPage> page({
    int page = 1,
    String search = '',
    String entity = '',
  }) async {
    asked.add((page: page, search: search, entity: entity));
    if (entity == 'trip') return const ActivityPage(items: [], total: 0);
    final start = (page - 1) * activityPageSize;
    final n = (total - start).clamp(0, activityPageSize);
    return ActivityPage.fromJson({
      'data': [for (var i = 0; i < n; i++) row(start + i)],
      'total': total,
    });
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> pump(WidgetTester tester, FakeLog log) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [activityLogRepositoryProvider.overrideWithValue(log)],
      child: MaterialApp(
        theme: buildAppTheme(Brightness.dark),
        home: const ActivityLogScreen(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  test('search is escaped, so it means what was typed', () {
    expect(escapeRegex('FM (42)'), r'FM \(42\)');
    expect(escapeRegex('a.*b'), r'a\.\*b');
    expect(escapeRegex('Sharma'), 'Sharma');
  });

  test('a page decodes rows and the total', () {
    final p = ActivityPage.fromJson({
      'data': [row(1), 'junk'],
      'total': 41,
    });
    expect(p.items.single.summary, 'Invoice 1 created');
    expect(p.items.single.kind, ActivityKind.created);
    expect(p.total, 41);
  });

  testWidgets('lists, filters by kind and says why trips are empty', (
    tester,
  ) async {
    final log = FakeLog();
    await pump(tester, log);
    expect(find.text('Invoice 0 created'), findsOneWidget);
    expect(find.text('That is everything — 3 in all'), findsOneWidget);

    await tester.tap(find.text('Trips'));
    await tester.pumpAndSettle();
    expect(log.asked.last.entity, 'trip');
    expect(find.textContaining('records invoice events'), findsOneWidget);
  });

  testWidgets('search waits for typing to stop, then starts over', (
    tester,
  ) async {
    final log = FakeLog();
    await pump(tester, log);
    await tester.enterText(find.byType(TextField), 'Invoice 2');
    await tester.pump(const Duration(milliseconds: 100));
    expect(log.asked, hasLength(1));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(log.asked.last, (page: 1, search: 'Invoice 2', entity: ''));
  });

  testWidgets('scrolling down loads the next page', (tester) async {
    final log = FakeLog(total: 45);
    await pump(tester, log);
    expect(log.asked.map((a) => a.page), [1]);
    await tester.drag(find.byType(ListView).last, const Offset(0, -3000));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView).last, const Offset(0, -3000));
    await tester.pumpAndSettle();
    expect(log.asked.map((a) => a.page), [1, 2, 3]);
    await tester.drag(find.byType(ListView).last, const Offset(0, -3000));
    await tester.pumpAndSettle();
    expect(find.text('That is everything — 45 in all'), findsOneWidget);
    expect(log.asked, hasLength(3));
  });
}
