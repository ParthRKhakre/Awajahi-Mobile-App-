import 'package:awajahi/features/documents/models/document.dart';
import 'package:flutter_test/flutter_test.dart';

/// Search and ordering for the document library. Both run entirely on the
/// cached list — there is no server-side search — so these tests are the whole
/// contract, not a mirror of one.

String _iso(int daysFromNow) =>
    DateTime.now().toUtc().add(Duration(days: daysFromNow)).toIso8601String();

DocumentFile doc({
  required String id,
  String owner = 'truck',
  String ownerId = 'MH 12 AB 1234',
  String name = 'Insurance',
  String? docType,
  int? validityDays,
  int uploadedDaysAgo = 0,
}) => DocumentFile.fromJson({
  'document_id': id,
  'owner_type': owner,
  'owner_id': ownerId,
  'display_name': name,
  'doc_type': docType,
  'mime_type': 'application/pdf',
  'validity_date': validityDays == null ? null : _iso(validityDays),
  'uploaded_date': _iso(-uploadedDaysAgo),
});

List<String> idsOf(DocumentLibrary lib) =>
    lib.documents.map((d) => d.id).toList();

void main() {
  group('search', () {
    test('an empty query is not a filter', () {
      // Order is the sort's business, not the search's, so this asserts on
      // membership — two undated rows tie, and a tie has no defined order.
      final docs = [doc(id: 'a'), doc(id: 'b', ownerId: 'CG 04 EF 9012')];
      expect(idsOf(DocumentLibrary.from(docs, query: '')), hasLength(2));
      expect(
        idsOf(DocumentLibrary.from(docs, query: '   ')),
        containsAll(['a', 'b']),
      );
    });

    test('matches the file name, case-insensitively', () {
      final docs = [
        doc(id: 'a', name: 'Insurance policy'),
        doc(id: 'b', name: 'Permit'),
      ];
      expect(idsOf(DocumentLibrary.from(docs, query: 'insur')), ['a']);
      expect(idsOf(DocumentLibrary.from(docs, query: 'PERMIT')), ['b']);
    });

    test('matches the owner id, which for a lorry is the plate', () {
      final docs = [
        doc(id: 'a', ownerId: 'MH 12 AB 1234'),
        doc(id: 'b', ownerId: 'CG 04 EF 9012'),
      ];
      expect(idsOf(DocumentLibrary.from(docs, query: 'CG 04')), ['b']);
    });

    test('a plate matches however the user spaces it', () {
      final docs = [doc(id: 'a', ownerId: 'MH 12 AB 1234')];
      for (final q in ['mh12ab1234', 'MH12AB1234', 'mh-12-ab-1234', '12ab']) {
        expect(
          idsOf(DocumentLibrary.from(docs, query: q)),
          ['a'],
          reason: 'query "$q" should find the lorry',
        );
      }
    });

    test('matches the free-text doc type', () {
      final docs = [
        doc(id: 'a', docType: 'Fitness certificate'),
        doc(id: 'b', docType: 'POD'),
      ];
      expect(idsOf(DocumentLibrary.from(docs, query: 'fitness')), ['a']);
    });

    test('search and owner filter compose rather than override', () {
      final docs = [
        doc(id: 'a', owner: 'truck', name: 'Insurance'),
        doc(id: 'b', owner: 'driver', ownerId: 'drv-1', name: 'Insurance'),
      ];
      final lib = DocumentLibrary.from(
        docs,
        filter: DocOwner.driver,
        query: 'insurance',
      );
      expect(idsOf(lib), ['b']);
    });

    test(
      'a query that matches nothing yields an empty library, not a throw',
      () {
        final lib = DocumentLibrary.from([doc(id: 'a')], query: 'zzzz');
        expect(lib.isEmpty, isTrue);
        expect(lib.groups, isEmpty);
      },
    );
  });

  group('sort', () {
    test('urgency puts the soonest expiry first, undated last', () {
      final docs = [
        doc(id: 'far', validityDays: 200),
        doc(id: 'none'),
        doc(id: 'soon', validityDays: 3),
      ];
      final lib = DocumentLibrary.from(docs, sort: DocSort.urgency);
      expect(idsOf(lib), ['soon', 'far', 'none']);
    });

    test('newest orders by upload date, undated last', () {
      final docs = [
        doc(id: 'old', uploadedDaysAgo: 30),
        doc(id: 'new', uploadedDaysAgo: 1),
      ];
      final lib = DocumentLibrary.from(docs, sort: DocSort.newest);
      expect(idsOf(lib), ['new', 'old']);
    });

    test('name is alphabetical and ignores case', () {
      final docs = [
        doc(id: 'b', name: 'permit'),
        doc(id: 'a', name: 'Insurance'),
      ];
      final lib = DocumentLibrary.from(docs, sort: DocSort.name);
      expect(idsOf(lib), ['a', 'b']);
    });

    test('groups follow the chosen order, not always urgency', () {
      final docs = [
        doc(id: 'a', ownerId: 'ZZ 01 AA 0001', validityDays: 400),
        doc(id: 'b', ownerId: 'AA 01 AA 0001', validityDays: -5),
      ];

      // Worst-first puts the expired lorry's group at the top.
      expect(
        DocumentLibrary.from(docs, sort: DocSort.urgency).groups.first.ownerId,
        'AA 01 AA 0001',
      );

      // By name, the plate decides and the expiry does not.
      expect(
        DocumentLibrary.from(docs, sort: DocSort.name).groups.first.ownerId,
        'AA 01 AA 0001',
      );
      expect(
        DocumentLibrary.from(docs, sort: DocSort.name).groups.last.ownerId,
        'ZZ 01 AA 0001',
      );
    });

    test('the default is unchanged — urgency', () {
      final docs = [
        doc(id: 'far', validityDays: 200),
        doc(id: 'soon', validityDays: 3),
      ];
      expect(idsOf(DocumentLibrary.from(docs)), ['soon', 'far']);
    });
  });

  group('folders', () {
    test('groupFor finds a folder by owner type and id', () {
      final lib = DocumentLibrary.from([
        doc(id: 'a', ownerId: 'MH 12 AB 1234'),
        doc(id: 'b', owner: 'driver', ownerId: 'drv-1'),
      ]);
      expect(lib.groupFor(DocOwner.lorry, 'MH 12 AB 1234')?.documents, [
        isA<DocumentFile>(),
      ]);
      expect(lib.groupFor(DocOwner.driver, 'drv-1')?.ownerId, 'drv-1');
    });

    test('the same id under a different owner type is a different folder', () {
      // owner_id is only unique within a type — a truck and a party can both
      // be "1234" — so the pair identifies the folder, never the id alone.
      final lib = DocumentLibrary.from([
        doc(id: 'a', owner: 'truck', ownerId: '1234'),
        doc(id: 'b', owner: 'party', ownerId: '1234'),
      ]);
      expect(lib.groups, hasLength(2));
      expect(lib.groupFor(DocOwner.lorry, '1234')?.documents.single.id, 'a');
      expect(lib.groupFor(DocOwner.party, '1234')?.documents.single.id, 'b');
    });

    test('a folder that does not exist is null, not a throw', () {
      final lib = DocumentLibrary.from([doc(id: 'a')]);
      expect(lib.groupFor(DocOwner.driver, 'nobody'), isNull);
    });
  });

  group('in-app preview', () {
    DocumentFile withTypes({String? mime, String? magic}) =>
        DocumentFile.fromJson({
          'document_id': 'd',
          'owner_type': 'truck',
          'owner_id': 'MH 12 AB 1234',
          'display_name': 'Scan',
          'mime_type': mime,
          'magic_byte_type': magic,
        });

    test('JPEG and PNG can be drawn in the app', () {
      expect(withTypes(mime: 'image/jpeg').canPreviewInApp, isTrue);
      expect(withTypes(mime: 'image/png').canPreviewInApp, isTrue);
    });

    test('a PDF cannot — no engine is bundled', () {
      expect(withTypes(mime: 'application/pdf').canPreviewInApp, isFalse);
    });

    test('bytes that disagree with the claim are never rendered', () {
      // A PDF uploaded as image/jpeg would otherwise be handed to an image
      // decoder, which fails as a grey box with no explanation.
      final lying = withTypes(mime: 'image/jpeg', magic: 'application/pdf');
      expect(lying.typeMismatch, isTrue);
      expect(lying.canPreviewInApp, isFalse);
    });

    test('the detected type wins when both are present and agree', () {
      expect(
        withTypes(mime: 'image/png', magic: 'image/png').canPreviewInApp,
        isTrue,
      );
    });

    test('an unknown type is not guessed at', () {
      expect(withTypes().canPreviewInApp, isFalse);
      expect(withTypes(mime: 'application/zip').canPreviewInApp, isFalse);
    });
  });
}
