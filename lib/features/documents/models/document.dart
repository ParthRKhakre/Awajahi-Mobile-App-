import '../../../core/time/ist.dart';

/// F2-11 … F2-20.
///
/// `owner_type` on the model has nine values, but two of them — `truck` and
/// `lorry` — mean the same thing. That is historical drift, and the app folds
/// them into one bucket: leaving them apart would scatter a lorry's papers
/// across two groups, one of which nobody looks at.
enum DocOwner {
  lorry('truck', 'Lorry', {'truck', 'lorry'}),
  driver('driver', 'Driver', {'driver'}),
  trip('trip', 'Trip', {'trip'}),
  party('party', 'Customer', {'party'}),
  supplier('supplier', 'Supplier', {'supplier'}),
  company('company', 'Company', {'company', 'user'}),
  other('other', 'Other', {'other'});

  const DocOwner(this.wire, this.label, this.aliases);

  /// What we send on create.
  final String wire;
  final String label;

  /// Every stored value that folds into this bucket.
  final Set<String> aliases;

  static DocOwner from(String? raw) {
    final v = (raw ?? '').trim().toLowerCase();
    for (final o in DocOwner.values) {
      if (o.aliases.contains(v)) return o;
    }
    return DocOwner.other;
  }
}

class DocumentFile {
  const DocumentFile({
    required this.id,
    required this.ownerType,
    required this.ownerId,
    required this.name,
    this.docType,
    this.mimeType,
    this.detectedType,
    this.sizeBytes,
    this.validityDate,
    this.uploadedDate,
    this.reminderOffsets = const [30, 7, 3, 1],
  });

  final String id;
  final DocOwner ownerType;
  final String ownerId;

  /// display_name, falling back to original_name then filename. One of them is
  /// always present in practice, but never assume.
  final String name;

  /// Free text on the model, not an enum — regional paperwork does not fit a
  /// fixed list.
  final String? docType;

  final String? mimeType;

  /// `magic_byte_type` — what the server *detected*, deliberately not what the
  /// upload claimed. When it disagrees with [mimeType] the file is not what
  /// its extension says.
  final String? detectedType;

  final int? sizeBytes;
  final DateTime? validityDate;
  final DateTime? uploadedDate;
  final List<int> reminderOffsets;

  bool get isPdf => (mimeType ?? '').contains('pdf');
  bool get isImage => (mimeType ?? '').startsWith('image/');

  /// True when the detected bytes contradict the claimed type. The viewer says
  /// so rather than trying to render it.
  bool get typeMismatch {
    final claimed = mimeType?.trim().toLowerCase();
    final actual = detectedType?.trim().toLowerCase();
    if (claimed == null ||
        actual == null ||
        claimed.isEmpty ||
        actual.isEmpty) {
      return false;
    }
    return claimed != actual;
  }

  /// Null when the document never expires — genuinely common, and not the same
  /// as a missing date.
  ExpiryState? get state =>
      validityDate == null ? null : expiryState(validityDate!);

  bool get isExpired => state == ExpiryState.expired;
  bool get isExpiringSoon => state == ExpiryState.soon;

  /// Whether this can be drawn inside the app.
  ///
  /// Decided on the **detected** type, not the claimed one, and refused
  /// outright when the two disagree: handing bytes that are not what they say
  /// they are to an image decoder is how a viewer turns into a grey box with
  /// no explanation. The server accepts only JPEG, PNG and PDF, so images are
  /// exactly the first two.
  bool get canPreviewInApp {
    if (typeMismatch) return false;
    final type = (detectedType ?? mimeType ?? '').toLowerCase();
    return type.contains('jpeg') ||
        type.contains('jpg') ||
        type.contains('png');
  }

  /// The extension to save a downloaded copy under.
  ///
  /// Taken from the *detected* type in preference to the claimed one: Android
  /// picks a viewer by extension, so a PDF whose upload claimed `image/jpeg`
  /// must land as `.pdf` or it opens in nothing. Empty when neither is known —
  /// better no extension than a wrong one.
  String get fileExtension {
    final type = (detectedType ?? mimeType ?? '').toLowerCase();
    if (type.contains('pdf')) return '.pdf';
    if (type.contains('png')) return '.png';
    if (type.contains('jpeg') || type.contains('jpg')) return '.jpg';
    return '';
  }

  String get sizeLabel {
    final b = sizeBytes;
    if (b == null || b <= 0) return '';
    if (b < 1024) return '$b B';
    if (b < 1024 * 1024) return '${(b / 1024).round()} KB';
    return '${(b / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  /// "PDF · 1.2 MB · 14 Mar 2025"
  String get subtitle {
    final bits = <String>[
      if (isPdf)
        'PDF'
      else if (isImage)
        (mimeType!.split('/').last.toUpperCase()),
      if (sizeLabel.isNotEmpty) sizeLabel,
      if (uploadedDate != null) shortDate(uploadedDate!),
    ];
    return bits.join('  ·  ');
  }

  static DateTime? _date(Object? v) {
    final s = v?.toString();
    if (s == null || s.isEmpty) return null;
    return DateTime.tryParse(s);
  }

  static String? _str(Object? v) {
    final s = v?.toString().trim();
    return (s == null || s.isEmpty) ? null : s;
  }

  factory DocumentFile.fromJson(Map<dynamic, dynamic> j) {
    final offsets = j['reminder_offsets_days'];
    return DocumentFile(
      id: j['document_id']?.toString() ?? j['_id']?.toString() ?? '',
      ownerType: DocOwner.from(j['owner_type']?.toString()),
      ownerId: j['owner_id']?.toString() ?? '',
      name:
          _str(j['display_name']) ??
          _str(j['original_name']) ??
          _str(j['filename']) ??
          'Untitled document',
      docType: _str(j['doc_type']),
      mimeType: _str(j['mime_type']),
      detectedType: _str(j['magic_byte_type']),
      sizeBytes: (j['size_bytes'] as num?)?.toInt(),
      validityDate: _date(j['validity_date']),
      uploadedDate: _date(j['uploaded_date']) ?? _date(j['created_at']),
      reminderOffsets: offsets is List
          ? offsets
                .map((e) => (e as num?)?.toInt() ?? 0)
                .where((e) => e > 0)
                .toList()
          : const [30, 7, 3, 1],
    );
  }

  DocumentFile copyWith({String? name}) => DocumentFile(
    id: id,
    ownerType: ownerType,
    ownerId: ownerId,
    name: name ?? this.name,
    docType: docType,
    mimeType: mimeType,
    detectedType: detectedType,
    sizeBytes: sizeBytes,
    validityDate: validityDate,
    uploadedDate: uploadedDate,
    reminderOffsets: reminderOffsets,
  );
}

/// Documents grouped by what they belong to. You look for "that lorry's
/// insurance", never for "all insurances".
class DocumentGroup {
  const DocumentGroup({
    required this.ownerType,
    required this.ownerId,
    required this.documents,
  });

  final DocOwner ownerType;
  final String ownerId;
  final List<DocumentFile> documents;

  int get expiredCount => documents.where((d) => d.isExpired).length;
  int get expiringCount => documents.where((d) => d.isExpiringSoon).length;
}

/// List or grid. A grid shows more folders at once and reads faster when you
/// know the plate you are after; a list carries the second line — expiry,
/// size, date — that a grid tile has no room for. Neither is right for
/// everyone, so it is a choice rather than a decision.
enum DocView { list, grid }

/// How the library is ordered. The label is shown above the list, because a
/// list whose order is not stated is a list the reader cannot trust.
enum DocSort {
  urgency('Most urgent first'),
  newest('Newest first'),
  name('Name A-Z');

  const DocSort(this.label);

  final String label;
}

class DocumentLibrary {
  const DocumentLibrary({
    required this.documents,
    required this.groups,
    required this.expiredCount,
    required this.expiringCount,
  });

  final List<DocumentFile> documents;
  final List<DocumentGroup> groups;
  final int expiredCount;
  final int expiringCount;

  bool get isEmpty => documents.isEmpty;

  int countFor(DocOwner owner) =>
      documents.where((d) => d.ownerType == owner).length;

  /// One folder, by the pair that identifies it.
  ///
  /// Looked up rather than passed through the route so a folder opened before
  /// a refresh still shows the newest contents, and so the screen can tell
  /// "this lorry has no papers" apart from "this lorry is gone".
  DocumentGroup? groupFor(DocOwner ownerType, String ownerId) {
    for (final g in groups) {
      if (g.ownerType == ownerType && g.ownerId == ownerId) return g;
    }
    return null;
  }

  /// Tally by owner over whatever list is handed in. The filter chips call
  /// this with the *unfiltered* set, so a bucket you are not currently looking
  /// at still shows its real count and stays reachable.
  static Map<DocOwner, int> countsOf(List<DocumentFile> docs) {
    final out = <DocOwner, int>{};
    for (final d in docs) {
      out[d.ownerType] = (out[d.ownerType] ?? 0) + 1;
    }
    return out;
  }

  /// Plates are written a dozen ways — `MH 12 AB 1234`, `MH12AB1234`,
  /// `mh-12-ab-1234`. Searching for any of them has to find the others, so
  /// both sides of the comparison lose their spaces and dashes first.
  static String _squash(String s) =>
      s.toLowerCase().replaceAll(RegExp(r'[\s\-]'), '');

  /// True when [d] answers [query]. Matches the document's own name, its free
  /// text type, and the owner it is filed under — which for a lorry is the
  /// registration number, so "search by lorry number" needs no separate field.
  static bool _matches(DocumentFile d, String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return true;
    if (d.name.toLowerCase().contains(q)) return true;
    if ((d.docType ?? '').toLowerCase().contains(q)) return true;
    if (d.ownerId.toLowerCase().contains(q)) return true;
    // Plate-shaped query against a plate-shaped owner id.
    final sq = _squash(query);
    return sq.isNotEmpty && _squash(d.ownerId).contains(sq);
  }

  static int _byNewest(DocumentFile a, DocumentFile b) {
    final ad = a.uploadedDate, bd = b.uploadedDate;
    if (ad == null && bd == null) return 0;
    if (ad == null) return 1;
    if (bd == null) return -1;
    return bd.compareTo(ad);
  }

  /// Soonest expiry first among the documents that carry one; everything with
  /// no validity date sorts after, newest first.
  static int _byUrgency(DocumentFile a, DocumentFile b) {
    final av = a.validityDate, bv = b.validityDate;
    if (av != null && bv != null) return av.compareTo(bv);
    if (av != null) return -1;
    if (bv != null) return 1;
    return _byNewest(a, b);
  }

  factory DocumentLibrary.from(
    List<DocumentFile> docs, {
    DocOwner? filter,
    String query = '',
    DocSort sort = DocSort.urgency,
  }) {
    final visible = docs
        .where((d) => filter == null || d.ownerType == filter)
        .where((d) => _matches(d, query))
        .toList();

    final rowOrder = switch (sort) {
      DocSort.urgency => _byUrgency,
      DocSort.newest => _byNewest,
      DocSort.name =>
        (DocumentFile a, DocumentFile b) =>
            a.name.toLowerCase().compareTo(b.name.toLowerCase()),
    };

    // The flat list is ordered too, not just the groups. A library whose
    // `documents` disagreed with its `groups` about what comes first would be
    // a trap for the next caller that reads the flat one.
    visible.sort(rowOrder);

    // Group by owner. What "first" means then depends on the chosen order.
    final byOwner = <String, List<DocumentFile>>{};
    for (final d in visible) {
      byOwner.putIfAbsent('${d.ownerType.name}::${d.ownerId}', () => []).add(d);
    }

    final groups = byOwner.entries.map((e) {
      final list = [...e.value]..sort(rowOrder);
      return DocumentGroup(
        ownerType: list.first.ownerType,
        ownerId: list.first.ownerId,
        documents: list,
      );
    }).toList();

    groups.sort((a, b) {
      switch (sort) {
        case DocSort.urgency:
          final byExpired = b.expiredCount.compareTo(a.expiredCount);
          if (byExpired != 0) return byExpired;
          final byExpiring = b.expiringCount.compareTo(a.expiringCount);
          if (byExpiring != 0) return byExpiring;
          return a.ownerId.compareTo(b.ownerId);
        case DocSort.newest:
          // A group is as new as its newest paper, which is the first row
          // under this order.
          return _byNewest(a.documents.first, b.documents.first);
        case DocSort.name:
          return a.ownerId.toLowerCase().compareTo(b.ownerId.toLowerCase());
      }
    });

    return DocumentLibrary(
      documents: visible,
      groups: groups,
      expiredCount: visible.where((d) => d.isExpired).length,
      expiringCount: visible.where((d) => d.isExpiringSoon).length,
    );
  }
}
