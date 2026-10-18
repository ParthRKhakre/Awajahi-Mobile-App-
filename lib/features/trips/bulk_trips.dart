import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/money/money.dart';
import '../../core/net/api_client.dart';
import '../../core/providers.dart';
import '../contacts/bulk_import.dart';

/// F-159 — many trips at once, through the server's review queue.
///
/// An upload — a spreadsheet, or a photo or PDF of a trip register — is
/// read into a `BulkUploadQueue` kept on the server, one row per trip, each
/// checked against the company's customers, lorries, drivers and suppliers
/// and marked ready, warning or error. Rows are fixed one at a time and
/// re-checked by the server; adding them creates the trips. Each row has
/// its own idempotency key, so adding again never makes a trip twice.

/// `BulkTripService.TRIP_FIELDS`.
const tripFields = [
  BulkField('party_name', 'Customer', required: true),
  BulkField('truck_no', 'Lorry number', required: true),
  BulkField('origin', 'From', required: true),
  BulkField('destination', 'To', required: true),
  BulkField('billing_type', 'Billing (Fixed / PerTonne…)', required: true),
  BulkField('start_date', 'Start date', required: true),
  BulkField('party_phone', 'Customer phone'),
  BulkField('ownership', 'Ownership (Self / Market)'),
  BulkField('supplier_name', 'Supplier'),
  BulkField('supplier_phone', 'Supplier phone'),
  BulkField('driver_name', 'Driver'),
  BulkField('driver_phone', 'Driver phone'),
  BulkField('distance_km', 'Distance (km)'),
  BulkField('material_name', 'Material'),
  BulkField('weight', 'Weight'),
  BulkField('weight_unit', 'Weight unit'),
  BulkField('rate', 'Rate'),
  BulkField('units', 'Units billed'),
  BulkField('amount', 'Freight (₹)'),
  BulkField('lr_number', 'LR number'),
  BulkField('fm_no', 'FM number'),
  BulkField('truck_hire_cost', 'Hire cost (₹)'),
  BulkField('notes', 'Notes'),
];

/// The fields a row can be corrected in on the phone — the ones the
/// server's checks are about.
const editableTripFields = [
  ('party_name', 'Customer'),
  ('truck_no', 'Lorry number'),
  ('origin', 'From'),
  ('destination', 'To'),
  ('start_date', 'Start date (YYYY-MM-DD)'),
  ('billing_type', 'Billing (Fixed / PerTonne / PerKg…)'),
  ('rate', 'Rate'),
  ('amount', 'Freight (₹)'),
  ('ownership', 'Ownership (Self / Market)'),
  ('supplier_name', 'Supplier'),
  ('driver_name', 'Driver'),
  ('lr_number', 'LR number'),
  ('fm_no', 'FM number'),
];

enum RowState { ready, warning, error, failed, committed }

RowState _state(Object? v) => switch (v?.toString()) {
  'ready' => RowState.ready,
  'warning' => RowState.warning,
  'failed' => RowState.failed,
  'committed' => RowState.committed,
  _ => RowState.error,
};

typedef RowNote = ({String field, String message});

List<RowNote> _notes(Object? v) => [
  if (v is List)
    for (final n in v)
      if (n is Map)
        (
          field: n['field']?.toString() ?? '',
          message: n['message']?.toString() ?? '',
        ),
];

class QueueRow {
  const QueueRow({
    required this.index,
    required this.state,
    required this.raw,
    this.errors = const [],
    this.warnings = const [],
    this.tripNumber,
    this.commitError,
  });

  final int index;
  final RowState state;
  final Map<String, Object?> raw;
  final List<RowNote> errors;
  final List<RowNote> warnings;
  final String? tripNumber;
  final String? commitError;

  String f(String k) {
    final v = raw[k];
    if (v == null) return '';
    final s = v.toString().trim();
    // Dates come back as ISO instants; the day is what matters.
    if (k == 'start_date' && s.length > 10 && s[4] == '-') {
      return s.substring(0, 10);
    }
    return s == 'null' ? '' : s;
  }

  bool get addable => state == RowState.ready || state == RowState.warning;

  Money? get freight {
    final v = raw['amount'];
    if (v is! num || v <= 0) return null;
    return Money.from(v);
  }

  static QueueRow fromJson(Map<dynamic, dynamic> j) => QueueRow(
    index: (j['row_index'] as num?)?.toInt() ?? 0,
    state: j['is_committed'] == true ? RowState.committed : _state(j['status']),
    raw: j['raw'] is Map
        ? {for (final e in (j['raw'] as Map).entries) e.key.toString(): e.value}
        : const {},
    errors: _notes(j['errors']),
    warnings: _notes(j['warnings']),
    tripNumber: j['committed_trip_number']?.toString(),
    commitError: j['commit_error']?.toString(),
  );
}

class QueueSummary {
  const QueueSummary({
    this.total = 0,
    this.ready = 0,
    this.warnings = 0,
    this.errors = 0,
    this.committed = 0,
    this.failed = 0,
  });

  final int total, ready, warnings, errors, committed, failed;

  int get addable => ready + warnings;

  static QueueSummary fromJson(Object? j) {
    final m = j is Map ? j : const {};
    int n(String k) => (m[k] as num?)?.toInt() ?? 0;
    return QueueSummary(
      total: n('total'),
      ready: n('valid'),
      warnings: n('warnings_count'),
      errors: n('errors_count'),
      committed: n('committed'),
      failed: n('failed'),
    );
  }
}

class TripQueue {
  const TripQueue({
    required this.id,
    required this.name,
    required this.summary,
    this.rows = const [],
    this.at,
  });

  final String id;
  final String name;
  final QueueSummary summary;
  final List<QueueRow> rows;
  final DateTime? at;

  static TripQueue fromJson(Map<dynamic, dynamic> j) => TripQueue(
    id: j['queue_id']?.toString() ?? '',
    name: j['name']?.toString() ?? 'Upload',
    summary: QueueSummary.fromJson(j['summary']),
    at: DateTime.tryParse(j['created_at']?.toString() ?? ''),
    rows: [
      if (j['rows'] case final List rows)
        for (final r in rows)
          if (r is Map) QueueRow.fromJson(r),
    ],
  );
}

String _mime(String path) => switch (path.split('.').last.toLowerCase()) {
  'csv' => 'text/csv',
  'xls' => 'application/vnd.ms-excel',
  'pdf' => 'application/pdf',
  'png' => 'image/png',
  'jpg' || 'jpeg' => 'image/jpeg',
  'webp' => 'image/webp',
  _ => 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
};

class BulkTripRepository {
  BulkTripRepository(this._api);

  final ApiClient _api;
  static const _base = '/trips/bulk';

  Future<BulkAnalysis> detect(File file) async {
    final res = await _api.postMultipart<Map<dynamic, dynamic>>(
      '$_base/detect-mapping',
      file: file,
      fileField: 'file',
      fields: const {},
      contentType: _mime(file.path),
      receiveTimeout: const Duration(minutes: 2),
    );
    return BulkAnalysis.fromJson({
      ...res,
      'totalRows': (res['sampleRows'] as List?)?.length ?? 0,
    }, tripFields);
  }

  /// Reads the spreadsheet into a new queue with the confirmed mapping.
  Future<String> parse(File file, Map<String, String?> mapping) async {
    final res = await _api.postMultipart<Map<dynamic, dynamic>>(
      '$_base/parse',
      file: file,
      fileField: 'file',
      fields: {'columnMapping': jsonEncode(mapping)},
      contentType: _mime(file.path),
      receiveTimeout: const Duration(minutes: 3),
    );
    return res['queue_id'].toString();
  }

  /// A photo or PDF of a register, read by the AI. Null when it found no
  /// trips.
  Future<String?> extract(File file) async {
    final res = await _api.postMultipart<Map<dynamic, dynamic>>(
      '$_base/extract-document',
      file: file,
      fileField: 'file',
      fields: const {},
      contentType: _mime(file.path),
      receiveTimeout: const Duration(minutes: 3),
    );
    return res['queue_id']?.toString();
  }

  Future<List<TripQueue>> queues() async {
    final res = await _api.get<Map<dynamic, dynamic>>('$_base/queues');
    return [
      if (res['queues'] case final List list)
        for (final q in list)
          if (q is Map) TripQueue.fromJson(q),
    ];
  }

  Future<TripQueue> queue(String id) async {
    final res = await _api.get<Map<dynamic, dynamic>>(
      '$_base/queues/${Uri.encodeComponent(id)}',
    );
    return TripQueue.fromJson(res['queue'] as Map);
  }

  /// The server merges [patch] into the row and checks it again.
  Future<QueueRow> fixRow(
    String id,
    int index,
    Map<String, Object?> patch,
  ) async {
    final res = await _api.patch<Map<dynamic, dynamic>>(
      '$_base/queues/${Uri.encodeComponent(id)}/rows/$index',
      body: {'raw': patch},
    );
    return QueueRow.fromJson(res['row'] as Map);
  }

  /// Adds every ready and warning row (or just [only]). Safe to send again.
  Future<({int added, int failed})> commit(String id, {List<int>? only}) async {
    final res = await _api.post<Map<dynamic, dynamic>>(
      '$_base/queues/${Uri.encodeComponent(id)}/commit',
      body: only == null
          ? {'mode': 'valid'}
          : {'mode': 'selected', 'rowIndexes': only},
    );
    return (
      added: (res['committed'] as num?)?.toInt() ?? 0,
      failed: (res['failed'] as num?)?.toInt() ?? 0,
    );
  }

  Future<void> discard(String id) =>
      _api.delete<dynamic>('$_base/queues/${Uri.encodeComponent(id)}');
}

final bulkTripRepositoryProvider = Provider<BulkTripRepository>(
  (ref) => BulkTripRepository(ref.watch(apiClientProvider)),
);
