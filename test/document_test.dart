import 'package:awajahi/core/time/ist.dart';
import 'package:awajahi/features/documents/document_controller.dart';
import 'package:awajahi/features/documents/models/document.dart';
import 'package:flutter_test/flutter_test.dart';

/// `GET /api/documents` returns rows straight off the Mongo model, which
/// carries nine `owner_type` values, two of which mean the same thing, and
/// three competing name fields. These tests pin the folding, the fallbacks and
/// the grouping — the parts that would go wrong quietly rather than loudly.

String _iso(int daysFromNow) =>
    DateTime.now().toUtc().add(Duration(days: daysFromNow)).toIso8601String();

Map<String, dynamic> row({
  String? id = 'doc-1',
  String owner = 'truck',
  String ownerId = 'MH 12 AB 1234',
  String? displayName = 'Insurance',
  String? originalName,
  String? filename,
  String? docType,
  String? mime = 'application/pdf',
  String? magic,
  Object? size = 1024,
  String? validity,
  String? uploaded,
  Object? offsets,
}) => {
  'document_id': ?id,
  'owner_type': owner,
  'owner_id': ownerId,
  'display_name': displayName,
  'original_name': originalName,
  'filename': filename,
  'doc_type': docType,
  'mime_type': mime,
  'magic_byte_type': magic,
  'size_bytes': size,
  'validity_date': validity,
  'uploaded_date': uploaded,
  'reminder_offsets_days': offsets,
};

void main() {
  group('owner_type folding', () {
    test('truck and lorry are the same bucket', () {
      expect(DocOwner.from('truck'), DocOwner.lorry);
      expect(DocOwner.from('lorry'), DocOwner.lorry);
      expect(DocOwner.from('LORRY'), DocOwner.lorry);
      expect(DocOwner.from('  Truck '), DocOwner.lorry);
    });

    test('user folds into company', () {
      expect(DocOwner.from('user'), DocOwner.company);
      expect(DocOwner.from('company'), DocOwner.company);
    });

    test('an unknown value lands in other rather than throwing', () {
      expect(DocOwner.from('spaceship'), DocOwner.other);
      expect(DocOwner.from(null), DocOwner.other);
      expect(DocOwner.from(''), DocOwner.other);
    });

    test('we always upload lorry documents as truck', () {
      // The server enum accepts both; picking one keeps new rows consistent.
      expect(DocOwner.lorry.wire, 'truck');
    });
  });

  group('decode', () {
    test('a row with no usable id is dropped, not shown as blank', () {
      final out = DocumentRepository.decode([
        row(),
        row(id: null),
        {'document_id': '', 'owner_type': 'truck'},
      ]);
      expect(out.length, 1);
      expect(out.single.id, 'doc-1');
    });

    test('_id is accepted when document_id is absent', () {
      final out = DocumentRepository.decode([
        {'_id': 'abc123', 'owner_type': 'driver', 'display_name': 'DL'},
      ]);
      expect(out.single.id, 'abc123');
      expect(out.single.ownerType, DocOwner.driver);
    });

    test('a non-list payload yields nothing instead of blowing up', () {
      expect(DocumentRepository.decode(null), isEmpty);
      expect(DocumentRepository.decode(<String, dynamic>{}), isEmpty);
      expect(DocumentRepository.decode('nope'), isEmpty);
    });

    test('non-map entries in the list are skipped', () {
      final out = DocumentRepository.decode([row(), 'garbage', 42, null]);
      expect(out.length, 1);
    });
  });

  group('name fallbacks', () {
    test('display_name wins', () {
      final d = DocumentFile.fromJson(
        row(displayName: 'Policy 2025', originalName: 'scan_0001.pdf'),
      );
      expect(d.name, 'Policy 2025');
    });

    test('falls through display → original → filename', () {
      expect(
        DocumentFile.fromJson(
          row(displayName: null, originalName: 'scan_0001.pdf'),
        ).name,
        'scan_0001.pdf',
      );
      expect(
        DocumentFile.fromJson(
          row(displayName: '   ', originalName: null, filename: 'f.pdf'),
        ).name,
        'f.pdf',
      );
    });

    test('never renders as an empty string', () {
      final d = DocumentFile.fromJson(
        row(displayName: null, originalName: null, filename: null),
      );
      expect(d.name, 'Untitled document');
    });
  });

  group('type mismatch', () {
    test('detected bytes disagreeing with the claim is a mismatch', () {
      final d = DocumentFile.fromJson(
        row(mime: 'application/pdf', magic: 'image/jpeg'),
      );
      expect(d.typeMismatch, isTrue);
    });

    test('agreement is not a mismatch, case and padding aside', () {
      expect(
        DocumentFile.fromJson(
          row(mime: 'application/pdf', magic: 'APPLICATION/PDF'),
        ).typeMismatch,
        isFalse,
      );
    });

    test('a missing magic byte type is not evidence of anything', () {
      // Older rows predate detection. Silence is not an accusation.
      expect(DocumentFile.fromJson(row(magic: null)).typeMismatch, isFalse);
      expect(DocumentFile.fromJson(row(magic: '')).typeMismatch, isFalse);
      expect(
        DocumentFile.fromJson(row(mime: null, magic: 'image/png')).typeMismatch,
        isFalse,
      );
    });
  });

  group('expiry', () {
    test('a document with no validity date never expires', () {
      final d = DocumentFile.fromJson(row(validity: null));
      expect(d.state, isNull);
      expect(d.isExpired, isFalse);
      expect(d.isExpiringSoon, isFalse);
    });

    test('past, near and far map to the three states', () {
      expect(
        DocumentFile.fromJson(row(validity: _iso(-1))).state,
        ExpiryState.expired,
      );
      expect(
        DocumentFile.fromJson(row(validity: _iso(10))).state,
        ExpiryState.soon,
      );
      expect(
        DocumentFile.fromJson(row(validity: _iso(200))).state,
        ExpiryState.valid,
      );
    });

    test('an unparseable date is treated as absent, not as expired', () {
      final d = DocumentFile.fromJson(row(validity: 'not a date'));
      expect(d.validityDate, isNull);
      expect(d.isExpired, isFalse);
    });
  });

  group('size label', () {
    test('scales and hides nonsense', () {
      expect(DocumentFile.fromJson(row(size: 512)).sizeLabel, '512 B');
      expect(DocumentFile.fromJson(row(size: 2048)).sizeLabel, '2 KB');
      expect(
        DocumentFile.fromJson(row(size: 3 * 1024 * 1024)).sizeLabel,
        '3.0 MB',
      );
      expect(DocumentFile.fromJson(row(size: 0)).sizeLabel, '');
      expect(DocumentFile.fromJson(row(size: null)).sizeLabel, '');
    });
  });

  group('reminder offsets', () {
    test('a sane list is kept', () {
      final d = DocumentFile.fromJson(row(offsets: [60, 15]));
      expect(d.reminderOffsets, [60, 15]);
    });

    test('missing or non-list falls back to the server default', () {
      expect(DocumentFile.fromJson(row(offsets: null)).reminderOffsets, [
        30,
        7,
        3,
        1,
      ]);
      expect(DocumentFile.fromJson(row(offsets: 'weekly')).reminderOffsets, [
        30,
        7,
        3,
        1,
      ]);
    });

    test('zero and negative offsets are dropped', () {
      expect(
        DocumentFile.fromJson(row(offsets: [30, 0, -5, 1])).reminderOffsets,
        [30, 1],
      );
    });
  });

  group('grouping', () {
    test("a lorry's papers stay in one group even across truck/lorry", () {
      final lib = DocumentLibrary.from(
        DocumentRepository.decode([
          row(id: 'a', owner: 'truck', ownerId: 'MH 12 AB 1234'),
          row(id: 'b', owner: 'lorry', ownerId: 'MH 12 AB 1234'),
        ]),
      );
      expect(lib.groups.length, 1);
      expect(lib.groups.single.documents.length, 2);
      expect(lib.groups.single.ownerType, DocOwner.lorry);
    });

    test('different owners of the same id do not merge', () {
      final lib = DocumentLibrary.from(
        DocumentRepository.decode([
          row(id: 'a', owner: 'truck', ownerId: 'X1'),
          row(id: 'b', owner: 'driver', ownerId: 'X1'),
        ]),
      );
      expect(lib.groups.length, 2);
    });

    test('the group with expired papers sorts to the top', () {
      final lib = DocumentLibrary.from(
        DocumentRepository.decode([
          row(id: 'a', ownerId: 'AAA', validity: _iso(300)),
          row(id: 'b', ownerId: 'ZZZ', validity: _iso(-3)),
          row(id: 'c', ownerId: 'MMM', validity: _iso(5)),
        ]),
      );
      // Expired first, then expiring, then the rest.
      expect(lib.groups.map((g) => g.ownerId).toList(), ['ZZZ', 'MMM', 'AAA']);
    });

    test('within a group the newest upload is first, undated last', () {
      final lib = DocumentLibrary.from(
        DocumentRepository.decode([
          row(id: 'old', ownerId: 'A', uploaded: _iso(-100)),
          row(id: 'none', ownerId: 'A', uploaded: null),
          row(id: 'new', ownerId: 'A', uploaded: _iso(-1)),
        ]),
      );
      expect(lib.groups.single.documents.map((d) => d.id).toList(), [
        'new',
        'old',
        'none',
      ]);
    });

    test('created_at stands in for a missing uploaded_date', () {
      final d = DocumentFile.fromJson({
        'document_id': 'x',
        'owner_type': 'truck',
        'created_at': _iso(-2),
      });
      expect(d.uploadedDate, isNotNull);
    });
  });

  group('filtering and counts', () {
    final docs = DocumentRepository.decode([
      row(id: 'a', owner: 'truck', ownerId: 'A', validity: _iso(-1)),
      row(id: 'b', owner: 'lorry', ownerId: 'B'),
      row(id: 'c', owner: 'driver', ownerId: 'C', validity: _iso(5)),
    ]);

    test('a filter narrows the library and its rollups with it', () {
      final all = DocumentLibrary.from(docs);
      expect(all.documents.length, 3);
      expect(all.expiredCount, 1);
      expect(all.expiringCount, 1);

      final drivers = DocumentLibrary.from(docs, filter: DocOwner.driver);
      expect(drivers.documents.length, 1);
      expect(drivers.expiredCount, 0);
      expect(drivers.expiringCount, 1);
    });

    test('countFor tallies whatever library it is asked about', () {
      final all = DocumentLibrary.from(docs);
      expect(all.countFor(DocOwner.lorry), 2);
      expect(all.countFor(DocOwner.driver), 1);
      expect(all.countFor(DocOwner.party), 0);
    });

    test('countsOf keeps every bucket reachable while a filter is on', () {
      // The chip row must be built from countsOf(unfiltered), not from the
      // filtered library: otherwise filtering to Driver makes the Lorry chip
      // read zero, drop out of the row, and strand you on Driver.
      final filtered = DocumentLibrary.from(docs, filter: DocOwner.driver);
      expect(filtered.countFor(DocOwner.lorry), 0);

      final counts = DocumentLibrary.countsOf(docs);
      expect(counts[DocOwner.lorry], 2);
      expect(counts[DocOwner.driver], 1);
      expect(counts.containsKey(DocOwner.party), isFalse);
      expect(counts.values.fold(0, (a, b) => a + b), 3);
    });

    test('an empty library is empty, not null', () {
      final lib = DocumentLibrary.from(const []);
      expect(lib.isEmpty, isTrue);
      expect(lib.groups, isEmpty);
    });
  });

  group('download extension', () {
    test('follows the claimed type when nothing contradicts it', () {
      expect(
        DocumentFile.fromJson(row(mime: 'application/pdf')).fileExtension,
        '.pdf',
      );
      expect(
        DocumentFile.fromJson(row(mime: 'image/png')).fileExtension,
        '.png',
      );
      expect(
        DocumentFile.fromJson(row(mime: 'image/jpeg')).fileExtension,
        '.jpg',
      );
    });

    test('the detected type wins, because Android opens by extension', () {
      // A PDF uploaded with a .jpg name must land as .pdf or it opens in
      // nothing at all.
      final d = DocumentFile.fromJson(
        row(mime: 'image/jpeg', magic: 'application/pdf'),
      );
      expect(d.typeMismatch, isTrue);
      expect(d.fileExtension, '.pdf');
    });

    test('no extension is better than a wrong one', () {
      expect(DocumentFile.fromJson(row(mime: null)).fileExtension, '');
      expect(
        DocumentFile.fromJson(row(mime: 'application/msword')).fileExtension,
        '',
      );
    });
  });

  group('subtitle', () {
    test('reads as type, size, date', () {
      final d = DocumentFile.fromJson(
        row(mime: 'application/pdf', size: 1200000, uploaded: _iso(-1)),
      );
      expect(d.subtitle, startsWith('PDF  ·  1.1 MB  ·  '));
    });

    test('an image names its own format', () {
      final d = DocumentFile.fromJson(
        row(mime: 'image/jpeg', size: null, uploaded: null),
      );
      expect(d.subtitle, 'JPEG');
    });

    test('a document with nothing known produces no stray separators', () {
      final d = DocumentFile.fromJson(
        row(mime: null, size: null, uploaded: null),
      );
      expect(d.subtitle, '');
    });
  });
}
