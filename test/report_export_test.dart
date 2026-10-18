import 'dart:convert';

import 'package:awajahi/core/db/database.dart';
import 'package:awajahi/core/error/api_error.dart';
import 'package:awajahi/core/net/api_client.dart';
import 'package:awajahi/features/money/models/report.dart';
import 'package:awajahi/features/money/money_controller.dart';
import 'package:awajahi/features/print/report_pdf.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

/// F-152 — downloading a report: the server's file, its background job,
/// and the PDF drawn on the phone.

class FakeApi implements ApiClient {
  FakeApi({this.exportStatus = 200, this.jobs = const []});

  final int exportStatus;

  /// What each poll of the job answers, in order.
  final List<Map<String, Object?>> jobs;
  final gets = <String>[];
  final queries = <Map<String, dynamic>?>[];
  var _poll = 0;

  @override
  Future<({int status, List<int> bytes, Map<dynamic, dynamic>? json})>
  getFileOrJson(String path, {Map<String, dynamic>? query}) async {
    gets.add(path);
    queries.add(query);
    if (exportStatus == 202) {
      final body = {'success': true, 'mode': 'async', 'job_id': 'J1'};
      return (
        status: 202,
        bytes: utf8.encode(jsonEncode(body)),
        json: body as Map<dynamic, dynamic>,
      );
    }
    return (status: 200, bytes: [0x50, 0x4b, 3, 4], json: null);
  }

  @override
  Future<T> get<T>(String path, {Map<String, dynamic>? query}) async {
    gets.add(path);
    queries.add(query);
    if (path.startsWith('/reports/export/jobs/')) {
      return {'success': true, 'job': jobs[_poll++]} as T;
    }
    // A report page: 450 rows over three pages of 200.
    final page = (query?['page'] as int?) ?? 1;
    final n = page < 3 ? 200 : 50;
    return {
          'report': {'key': 'trip_pl', 'label': 'Trip P&L'},
          'view': 'list',
          'views': ['list'],
          'period': {'preset': 'thisFY'},
          'columns': [
            {'key': 'trip_number', 'label': 'Trip no', 'type': 'text'},
            {'key': 'pl', 'label': 'P&L', 'type': 'money'},
          ],
          'rows': [
            for (var i = 0; i < n; i++)
              {'trip_number': 'T-$page-$i', 'pl': 100},
          ],
          'totals': {'pl': 45000},
          'pagination': {'page': page, 'total': 450, 'totalPages': 3},
        }
        as T;
  }

  @override
  Future<List<int>> fetchSigned(String url) async {
    gets.add(url);
    return [1, 2, 3];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  // The PDF loads its fonts from the asset bundle.
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;
  setUp(() => db = AppDatabase(NativeDatabase.memory()));
  tearDown(() => db.close());

  test('a small report: the file comes straight back', () async {
    final api = FakeApi();
    final bytes = await MoneyRepository(
      api,
      db,
      't1',
    ).exportReport('trip_pl', format: 'xlsx', period: 'lastMonth');
    expect(bytes.take(2), [0x50, 0x4b]);
    expect(api.gets.single, '/reports/trip_pl/export');
    expect(api.queries.single, {'format': 'xlsx', 'period': 'lastMonth'});
  });

  test('a large report: polls the job, then fetches the signed link', () async {
    final api = FakeApi(
      exportStatus: 202,
      jobs: [
        {'status': 'processing'},
        {'status': 'ready', 'download_url': 'https://s3/x.xlsx?sig=1'},
      ],
    );
    final bytes = await MoneyRepository(
      api,
      db,
      't1',
    ).exportReport('trip_pl', format: 'xlsx', every: Duration.zero);
    expect(bytes, [1, 2, 3]);
    expect(api.gets, [
      '/reports/trip_pl/export',
      '/reports/export/jobs/J1',
      '/reports/export/jobs/J1',
      'https://s3/x.xlsx?sig=1',
    ]);
  });

  test('a failed job says why', () async {
    final api = FakeApi(
      exportStatus: 202,
      jobs: [
        {'status': 'failed', 'error_message': 'S3 unavailable'},
      ],
    );
    expect(
      () => MoneyRepository(
        api,
        db,
        't1',
      ).exportReport('trip_pl', format: 'csv', every: Duration.zero),
      throwsA(
        isA<ApiError>().having((e) => e.message, 'message', 'S3 unavailable'),
      ),
    );
  });

  test('the PDF fetches every page, 200 at a time', () async {
    final api = FakeApi();
    final all = await MoneyRepository(api, db, 't1').allRows('trip_pl');
    expect(all.rows, hasLength(450));
    expect(api.queries.map((q) => q?['page']), [1, 2, 3]);
    expect(api.queries.every((q) => q?['limit'] == reportPageCap), isTrue);

    final capped = await MoneyRepository(
      api,
      db,
      't1',
    ).allRows('trip_pl', cap: 300);
    expect(capped.rows, hasLength(300));

    final bytes = await buildReportPdf(
      report: capped.first,
      rows: capped.rows,
      companyName: 'Sharma Roadways',
    );
    expect(String.fromCharCodes(bytes.take(4)), '%PDF');
  });

  test('file names follow the server', () {
    expect(
      reportFileName('trip_pl', 'xlsx', on: DateTime(2026, 10, 8)),
      'trip_pl-2026-10-08.xlsx',
    );
    expect(
      ReportResult.fromJson({
        'report': {'key': 'k'},
        'period': {'preset': 'lastMonth'},
      }).period,
      'lastMonth',
    );
  });
}
