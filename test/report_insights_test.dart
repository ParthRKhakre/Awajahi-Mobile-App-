import 'package:awajahi/core/theme/app_theme.dart';
import 'package:awajahi/features/auth/auth_controller.dart';
import 'package:awajahi/features/auth/session.dart';
import 'package:awajahi/features/money/models/report.dart';
import 'package:awajahi/features/money/models/report_insights.dart';
import 'package:awajahi/features/money/money_controller.dart';
import 'package:awajahi/features/money/screens/reports_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// F-151 — headline figures and charts over the report engine's envelope.

Map<String, dynamic> envelope(
  String key, {
  required List<Map<String, dynamic>> columns,
  required List<Map<String, dynamic>> rows,
  Map<String, dynamic>? totals,
  Map<String, dynamic>? summary,
  String period = 'thisFY',
  int total = 0,
  int totalPages = 1,
}) => {
  'report': {'key': key, 'label': key},
  'view': 'list',
  'views': ['list'],
  'period': {'preset': period},
  'columns': columns,
  'rows': rows,
  'totals': totals,
  'summary': summary,
  'pagination': {
    'page': 1,
    'total': total == 0 ? rows.length : total,
    'totalPages': totalPages,
  },
};

final tripPlColumns = [
  {'key': 'trip_number', 'label': 'Trip no', 'type': 'text'},
  {'key': 'revenue', 'label': 'Revenue', 'type': 'money'},
  {'key': 'expenses', 'label': 'Expenses', 'type': 'money'},
  {'key': 'pl', 'label': 'P&L', 'type': 'money'},
];

void main() {
  test('receivables: four figures, ageing and top customers', () {
    final r = ReportResult.fromJson(
      envelope(
        'accounts_receivable',
        columns: [
          {'key': 'customer_name', 'label': 'Customer', 'type': 'text'},
        ],
        rows: const [],
        summary: {
          'total_receivable': 150000,
          'overdue_amount': 40000,
          'current_outstanding': 110000,
          'amount_received': 25000,
          'ageing_buckets': [
            {'bucket': '0-30', 'amount': 100000},
            {'bucket': '31-60', 'amount': 50000},
            {'bucket': '61-90', 'amount': 0},
            {'bucket': '90+', 'amount': 0},
          ],
          'top_customers': [
            {
              'party_id': 'P1',
              'customer_name': 'Shree Cement',
              'amount': 90000,
            },
          ],
        },
      ),
    );
    final i = reportInsights(r);
    expect(i.headlines.map((h) => h.value), [
      '₹1,50,000',
      '₹40,000',
      '₹1,10,000',
      '₹25,000',
    ]);
    expect(i.headlines[1].tone, Tone.bad);
    expect(i.charts.map((c) => c.title), [
      'Ageing (days outstanding)',
      'Who owes the most',
    ]);
    expect(i.charts.first.bars.first.label, '0-30 days');
  });

  test('trip P&L: totals make the figures, rows make the chart', () {
    final r = ReportResult.fromJson(
      envelope(
        'trip_pl',
        columns: tripPlColumns,
        rows: [
          {
            'trip_number': 'T-1',
            'revenue': 50000,
            'expenses': 30000,
            'pl': 20000,
          },
          {
            'trip_number': 'T-2',
            'revenue': 20000,
            'expenses': 26000,
            'pl': -6000,
          },
          {'trip_number': 'T-3', 'revenue': 0, 'expenses': 0, 'pl': 0},
        ],
        totals: {'revenue': 70000, 'expenses': 56000, 'pl': 14000},
        total: 4,
        totalPages: 2,
      ),
    );
    final i = reportInsights(r);
    expect(i.headlines.map((h) => '${h.label}=${h.value}'), [
      'Revenue=₹70,000',
      'Expenses=₹56,000',
      'Net P&L=₹14,000',
      'Margin=20.0%',
      'Average per trip=₹3,500',
    ]);
    final chart = i.charts.single;
    expect(chart.title, 'P&L by trip');
    // Biggest first by size, the loss included; the zero trip left out.
    expect(chart.bars.map((b) => b.label), ['T-1', 'T-2']);
    expect(chart.note, 'The biggest 2 on this page');
  });

  test('advances: what is still with drivers', () {
    final r = ReportResult.fromJson(
      envelope(
        'advances',
        columns: [
          {'key': 'name', 'label': 'Driver', 'type': 'text'},
          {'key': 'balance', 'label': 'Balance', 'type': 'money'},
        ],
        rows: const [],
        totals: {'advance_issued': 30000, 'advance_settled': 18000},
      ),
    );
    expect(reportInsights(r).headlines.last.value, '₹12,000');
  });

  testWidgets('choosing a period asks the server for it', (tester) async {
    final asked = <String?>[];
    final money = _FakeMoney((period) {
      asked.add(period);
      return ReportResult.fromJson(
        envelope(
          'trip_pl',
          columns: tripPlColumns,
          rows: [
            {'trip_number': 'T-1', 'revenue': 100, 'expenses': 50, 'pl': 50},
          ],
          totals: {'revenue': 100, 'expenses': 50, 'pl': 50},
          period: period ?? 'thisFY',
        ),
      );
    });
    final all = Permissions.fromJson({
      '*': ['*'],
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          moneyRepositoryProvider.overrideWithValue(money),
          accessProvider.overrideWithValue(
            SessionAccess(permissions: all, isEntityLinked: false),
          ),
        ],
        child: MaterialApp(
          theme: buildAppTheme(Brightness.dark),
          home: const ReportScreen(reportKey: 'trip_pl'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Net P&L'), findsOneWidget);
    expect(
      tester
          .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'This FY'))
          .selected,
      isTrue,
    );

    await tester.tap(find.text('Last month'));
    await tester.pumpAndSettle();
    expect(asked, [null, 'lastMonth']);
    expect(
      tester
          .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'Last month'))
          .selected,
      isTrue,
    );
  });
}

class _FakeMoney implements MoneyRepository {
  _FakeMoney(this.answer);

  final ReportResult Function(String? period) answer;

  @override
  Future<ReportResult> report(
    String key, {
    String? view,
    String? period,
    int page = 1,
    int? limit,
  }) async => answer(period);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
