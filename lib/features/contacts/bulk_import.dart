import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/net/api_client.dart';
import '../../core/providers.dart';
import '../auth/session.dart';

/// F-158 — loading many contacts from a spreadsheet, as the web's bulk
/// import does it: `POST <kind>/bulk/analyze` reads the file and has the AI
/// suggest which column is which field; the person checks the matches;
/// `POST <kind>/bulk/import` sends the same file with the confirmed
/// mapping and creates one record per row.
class BulkField {
  const BulkField(this.key, this.label, {this.required = false});

  final String key;
  final String label;
  final bool required;
}

/// Each kind's fields, as its server controller lists them.
enum BulkKind {
  customers('/parties', 'customers', Res.parties, true, [
    BulkField('name', 'Customer name', required: true),
    BulkField('contact_number', 'Contact number', required: true),
    BulkField('contact_person', 'Contact person'),
    BulkField('address', 'Address'),
    BulkField('gst_number', 'GSTIN'),
    BulkField('pan_number', 'PAN'),
    BulkField('email', 'Email'),
  ]),
  suppliers('/suppliers', 'suppliers', Res.suppliers, true, [
    BulkField('name', 'Supplier name', required: true),
    BulkField('contact_number', 'Contact number'),
    BulkField('gst_number', 'GSTIN'),
    BulkField('pan_number', 'PAN'),
  ]),
  // Drivers are read from spreadsheets only; the server has no PDF path.
  drivers('/drivers', 'drivers', Res.drivers, false, [
    BulkField('name', 'Driver name', required: true),
    BulkField('contact_number', 'Mobile number', required: true),
    BulkField('alt_phone', 'Other number'),
    BulkField('license_no', 'Licence number'),
    BulkField('license_validity_date', 'Licence valid until'),
    BulkField('address', 'Address'),
    BulkField('city', 'City'),
    BulkField('pincode', 'PIN code'),
    BulkField('last_joining_date', 'Joined on'),
    BulkField('status', 'Status (active / inactive)'),
  ]),
  lorries('/trucks', 'lorries', Res.trucks, true, [
    BulkField('truck_no', 'Lorry number', required: true),
    BulkField('truck_type', 'Type (open / container / trailer / tanker)'),
    BulkField('model', 'Model'),
    BulkField('capacity', 'Capacity (tons)'),
    BulkField('body_length', 'Body length (ft)'),
    BulkField('ownership', 'Ownership (self / market)'),
  ]),
  shops('/shop-khata', 'shops', Res.shopKhata, true, [
    BulkField('name', 'Shop name', required: true),
    BulkField('contact_number', 'Mobile number'),
    BulkField('gst_number', 'GSTIN'),
    BulkField('pan_number', 'PAN'),
    BulkField('address', 'Address'),
  ]);

  const BulkKind(this.path, this.label, this.resource, this.pdf, this.fields);

  final String path;
  final String label;
  final String resource;
  final bool pdf;
  final List<BulkField> fields;

  List<String> get extensions => ['xlsx', 'xls', 'csv', if (pdf) 'pdf'];
}

String _mime(String path) => switch (path.split('.').last.toLowerCase()) {
  'csv' => 'text/csv',
  'xls' => 'application/vnd.ms-excel',
  'pdf' => 'application/pdf',
  _ => 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
};

/// What analyze found: the file's columns, a few rows, and the AI's guess
/// of which column is which field.
class BulkAnalysis {
  const BulkAnalysis({
    required this.headers,
    required this.sample,
    required this.mapping,
    required this.totalRows,
    this.dateFormat,
  });

  final List<String> headers;
  final List<Map<String, Object?>> sample;

  /// Field key → column header, or null for "not in the file".
  final Map<String, String?> mapping;
  final int totalRows;
  final String? dateFormat;

  static BulkAnalysis fromJson(
    Map<dynamic, dynamic> j,
    List<BulkField> fields,
  ) {
    final headers = [
      if (j['headers'] case final List h)
        for (final x in h) x.toString(),
    ];
    final raw = j['mapping'] is Map ? j['mapping'] as Map : const {};
    return BulkAnalysis(
      headers: headers,
      sample: [
        if (j['sampleRows'] case final List rows)
          for (final r in rows)
            if (r is Map)
              {for (final e in r.entries) e.key.toString(): e.value},
      ],
      // Only a column that is really in the file counts as a match.
      mapping: {
        for (final f in fields)
          f.key: headers.contains(raw[f.key]?.toString())
              ? raw[f.key].toString()
              : null,
      },
      totalRows: (j['totalRows'] as num?)?.toInt() ?? 0,
      dateFormat:
          j['dateFormat']?.toString() ??
          j['detectedDateFormat']?.toString() ??
          raw['detected_date_format']?.toString(),
    );
  }
}

List<String> missingRequired(
  List<BulkField> fields,
  Map<String, String?> mapping,
) => [
  for (final f in fields)
    if (f.required && mapping[f.key] == null) f.label,
];

class BulkResult {
  const BulkResult({
    required this.created,
    required this.skipped,
    this.errors = const [],
  });

  final int created;
  final int skipped;

  /// Spreadsheet row number (header is row 1) and why it was left out.
  final List<(int, String)> errors;

  static BulkResult fromJson(Object? j) {
    final r = j is Map ? j : const {};
    return BulkResult(
      created: (r['created'] as num?)?.toInt() ?? 0,
      skipped: (r['skipped'] as num?)?.toInt() ?? 0,
      errors: [
        if (r['errors'] case final List list)
          for (final e in list)
            if (e is Map)
              (
                (e['row'] as num?)?.toInt() ?? 0,
                (e['message'] ?? e['reason'] ?? 'Not imported').toString(),
              ),
      ],
    );
  }
}

/// `POST /trucks/bulk/delete`: what went and what stayed, with why — the
/// server keeps any lorry with an active trip or expense history.
typedef LorryDeletion = ({List<String> deleted, List<(String, String)> kept});

class BulkImportRepository {
  BulkImportRepository(this._api);

  final ApiClient _api;

  Future<BulkAnalysis> analyze(BulkKind kind, File file) async {
    final res = await _api.postMultipart<Map<dynamic, dynamic>>(
      '${kind.path}/bulk/analyze',
      file: file,
      fileField: 'file',
      fields: const {},
      contentType: _mime(file.path),
      receiveTimeout: const Duration(minutes: 2),
    );
    return BulkAnalysis.fromJson(res, kind.fields);
  }

  /// Creates one record per row. Not idempotent: sending the file twice
  /// adds everything twice, except where the server refuses a duplicate.
  Future<BulkResult> import(
    BulkKind kind,
    File file, {
    required Map<String, String?> mapping,
    String? dateFormat,
  }) async {
    final res = await _api.postMultipart<Map<dynamic, dynamic>>(
      '${kind.path}/bulk/import',
      file: file,
      fileField: 'file',
      fields: {
        'mapping': jsonEncode({
          for (final e in mapping.entries)
            if (e.value != null) e.key: e.value,
        }),
        'dateFormat': ?dateFormat,
      },
      contentType: _mime(file.path),
      receiveTimeout: const Duration(minutes: 5),
    );
    return BulkResult.fromJson(res['results']);
  }

  Future<LorryDeletion> deleteLorries(List<String> truckNos) async {
    final res = await _api.post<Map<dynamic, dynamic>>(
      '/trucks/bulk/delete',
      body: {'truck_nos': truckNos},
    );
    return (
      deleted: [
        if (res['deleted'] case final List d)
          for (final n in d) n.toString(),
      ],
      kept: [
        if (res['skipped'] case final List s)
          for (final k in s)
            if (k is Map)
              (k['truck_no'].toString(), k['reason']?.toString() ?? 'Kept'),
      ],
    );
  }
}

final bulkImportRepositoryProvider = Provider<BulkImportRepository>(
  (ref) => BulkImportRepository(ref.watch(apiClientProvider)),
);
