import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

part 'database.g.dart';

/// F0-11 — the read cache.
///
/// Every list and detail response lands here so a screen can render before the
/// network answers, and keep rendering when it never does. [fetchedAt] drives
/// both revalidation and the "updated 4 hours ago" chip.
///
/// Rows are keyed by tenant as well as by cache key. Switching tenant must
/// never show tenant A's data to tenant B, and scoping the key is a stronger
/// guarantee than remembering to clear on switch.
class CacheEntries extends Table {
  TextColumn get key => text()();
  TextColumn get tenantId => text()();
  TextColumn get payload => text()();
  DateTimeColumn get fetchedAt => dateTime()();

  @override
  Set<Column<Object>> get primaryKey => {key, tenantId};
}

enum OutboxStatus { pending, inflight, done, failed }

/// F0-12 — the write queue.
///
/// Every mutation goes in here first and the UI returns immediately. The
/// idempotency key is generated at **enqueue** time, not at send time — that is
/// the whole point: a retry after a dropped connection replays the same key and
/// the server returns its cached response instead of creating a second expense.
class OutboxEntries extends Table {
  TextColumn get id => text()();
  TextColumn get tenantId => text()();

  TextColumn get method => text()();
  TextColumn get path => text()();
  TextColumn get body => text()();

  /// Matches the server's `^[a-zA-Z0-9_-]{16,64}$`.
  TextColumn get idempotencyKey => text()();

  /// Local file awaiting a presign → PUT → POST. Deleted only after the
  /// owning request returns 2xx.
  TextColumn get attachmentPath => text().nullable()();
  TextColumn get attachmentMime => text().nullable()();

  /// Set once the attachment has been uploaded, so a retry of the JSON POST
  /// does not re-upload the bytes.
  TextColumn get attachmentKey => text().nullable()();

  /// When set, the row is sent as **multipart** with the file under this form
  /// field name, and [body] as the accompanying fields — rather than as JSON
  /// with an S3 presign first.
  ///
  /// Documents take that path: `POST /api/documents` accepts the file directly
  /// through multer, with no presign step. Expenses do not.
  TextColumn get attachmentField => text().nullable()();

  TextColumn get status => textEnum<OutboxStatus>()();
  IntColumn get attempts => integer().withDefault(const Constant(0))();
  TextColumn get lastError => text().nullable()();

  DateTimeColumn get createdAt => dateTime()();
  DateTimeColumn get nextAttemptAt => dateTime().nullable()();

  /// What to show the user in the pending-items list — "Diesel ₹14,200".
  TextColumn get label => text().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// F0-17 / F8-05 — crash reports waiting to be sent.
///
/// Deliberately not the outbox. A crash report has different rules: it must
/// survive the crash that produced it, it must never block a business write,
/// and it is dropped rather than retried forever. Keeping it in its own table
/// means a crash loop cannot fill the outbox and stall real work.
class CrashReports extends Table {
  TextColumn get id => text()();

  /// Null when the app crashed before anyone signed in.
  TextColumn get tenantId => text().nullable()();

  TextColumn get message => text()();
  TextColumn get stack => text()();

  /// Where in the app it happened, when the handler knows.
  TextColumn get context => text().nullable()();

  /// App version, Android release, model — enough to reproduce.
  TextColumn get device => text()();

  BoolColumn get fatal => boolean().withDefault(const Constant(false))();
  DateTimeColumn get occurredAt => dateTime()();
  IntColumn get attempts => integer().withDefault(const Constant(0))();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

@DriftDatabase(tables: [CacheEntries, OutboxEntries, CrashReports])
class AppDatabase extends _$AppDatabase {
  AppDatabase([QueryExecutor? executor])
    : super(executor ?? driftDatabase(name: 'awajahi'));

  @override
  int get schemaVersion => 3;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) => m.createAll(),
    onUpgrade: (m, from, to) async {
      // v2 — multipart uploads. Documents post the file directly rather
      // than through an S3 presign, so the outbox has to know which form
      // field it belongs under.
      if (from < 2) {
        await m.addColumn(outboxEntries, outboxEntries.attachmentField);
      }
      // v3 — crash reports, in their own table so a crash loop cannot
      // stall the outbox.
      if (from < 3) {
        await m.createTable(crashReports);
      }
    },
  );

  // ── cache ───────────────────────────────────────────────────────────────

  /// How long a cached response is served without a background revalidation.
  ///
  /// Stale data is still shown past the TTL — the TTL only decides whether a
  /// refetch fires, never whether the user sees something.
  static const dashboardTtl = Duration(minutes: 5);
  static const listTtl = Duration(minutes: 15);
  static const detailTtl = Duration(minutes: 30);

  /// Categories, parties, trucks and drivers for pickers. Rarely change, and
  /// a stale picker is far better than a picker that cannot open offline.
  static const referenceTtl = Duration(hours: 24);

  Future<CachedPayload?> readCache(String key, String tenantId) async {
    final row =
        await (select(cacheEntries)
              ..where((t) => t.key.equals(key) & t.tenantId.equals(tenantId)))
            .getSingleOrNull();
    if (row == null) return null;
    return CachedPayload(
      data: jsonDecode(row.payload),
      fetchedAt: row.fetchedAt,
    );
  }

  Future<void> writeCache(String key, String tenantId, Object? data) {
    return into(cacheEntries).insertOnConflictUpdate(
      CacheEntriesCompanion.insert(
        key: key,
        tenantId: tenantId,
        payload: jsonEncode(data),
        fetchedAt: DateTime.now().toUtc(),
      ),
    );
  }

  /// Drops every cached row for a tenant. Called on logout and on tenant
  /// switch. Does **not** touch the outbox — queued writes belong to the user,
  /// not to the session, and must survive a re-login.
  Future<int> clearCache(String tenantId) =>
      (delete(cacheEntries)..where((t) => t.tenantId.equals(tenantId))).go();

  Future<int> evictCache(String keyPrefix, String tenantId) =>
      (delete(cacheEntries)..where(
            (t) => t.key.like('$keyPrefix%') & t.tenantId.equals(tenantId),
          ))
          .go();

  // ── outbox ──────────────────────────────────────────────────────────────

  Future<void> enqueue(OutboxEntriesCompanion entry) =>
      into(outboxEntries).insert(entry);

  /// The next item to send, oldest first.
  ///
  /// Returns one row, never a batch: the drain is serial on purpose. Two
  /// simultaneous requests can both slip past the server's check-then-insert
  /// idempotency guard (audit §2.6), and sending one at a time sidesteps it
  /// entirely.
  Future<OutboxEntry?> nextPending() {
    final now = DateTime.now().toUtc();
    return (select(outboxEntries)
          ..where(
            (t) =>
                t.status.equalsValue(OutboxStatus.pending) &
                (t.nextAttemptAt.isNull() |
                    t.nextAttemptAt.isSmallerOrEqualValue(now)),
          )
          ..orderBy([(t) => OrderingTerm.asc(t.createdAt)])
          ..limit(1))
        .getSingleOrNull();
  }

  Stream<List<OutboxEntry>> watchUnsent(String tenantId) {
    return (select(outboxEntries)
          ..where(
            (t) =>
                t.tenantId.equals(tenantId) &
                t.status.equalsValue(OutboxStatus.done).not(),
          )
          ..orderBy([(t) => OrderingTerm.asc(t.createdAt)]))
        .watch();
  }

  Future<int> unsentCount(String tenantId) async {
    final q = selectOnly(outboxEntries)
      ..addColumns([outboxEntries.id.count()])
      ..where(
        outboxEntries.tenantId.equals(tenantId) &
            outboxEntries.status.equalsValue(OutboxStatus.done).not(),
      );
    final row = await q.getSingle();
    return row.read(outboxEntries.id.count()) ?? 0;
  }

  Future<void> markStatus(
    String id,
    OutboxStatus status, {
    String? lastError,
    DateTime? nextAttemptAt,
    bool bumpAttempts = false,
  }) async {
    final row = await (select(
      outboxEntries,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
    if (row == null) return;
    await (update(outboxEntries)..where((t) => t.id.equals(id))).write(
      OutboxEntriesCompanion(
        status: Value(status),
        lastError: Value(lastError),
        nextAttemptAt: Value(nextAttemptAt),
        attempts: bumpAttempts ? Value(row.attempts + 1) : const Value.absent(),
      ),
    );
  }

  /// The status of one row, or null once it has been purged.
  Future<OutboxStatus?> statusOf(String id) async {
    final row = await (select(
      outboxEntries,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
    return row?.status;
  }

  Future<void> setAttachmentKey(String id, String key) {
    return (update(outboxEntries)..where((t) => t.id.equals(id))).write(
      OutboxEntriesCompanion(attachmentKey: Value(key)),
    );
  }

  Future<int> purgeSent({Duration keepFor = const Duration(days: 3)}) {
    final cutoff = DateTime.now().toUtc().subtract(keepFor);
    return (delete(outboxEntries)..where(
          (t) =>
              t.status.equalsValue(OutboxStatus.done) &
              t.createdAt.isSmallerThanValue(cutoff),
        ))
        .go();
  }

  /// Anything left `inflight` when the process died. Reset so the next drain
  /// picks it up — replaying is safe, that is what the idempotency key is for.
  Future<int> recoverInflight() {
    return (update(
      outboxEntries,
    )..where((t) => t.status.equalsValue(OutboxStatus.inflight))).write(
      const OutboxEntriesCompanion(status: Value(OutboxStatus.pending)),
    );
  }

  // ── crash reports ───────────────────────────────────────────────────────

  Future<void> recordCrash(CrashReportsCompanion report) =>
      into(crashReports).insertOnConflictUpdate(report);

  /// Oldest first, capped: a crash loop can produce thousands, and sending
  /// them all would be its own outage.
  Future<List<CrashReport>> pendingCrashes({int limit = 20}) =>
      (select(crashReports)
            ..orderBy([(t) => OrderingTerm.asc(t.occurredAt)])
            ..limit(limit))
          .get();

  Future<void> deleteCrash(String id) =>
      (delete(crashReports)..where((t) => t.id.equals(id))).go();

  Future<void> bumpCrashAttempts(String id, int attempts) =>
      (update(crashReports)..where((t) => t.id.equals(id))).write(
        CrashReportsCompanion(attempts: Value(attempts)),
      );

  /// Keeps the table from growing without bound on a device that is offline
  /// for a long time, or against a server that never accepts them.
  Future<void> trimCrashes({int keep = 50}) async {
    final rows = await (select(
      crashReports,
    )..orderBy([(t) => OrderingTerm.desc(t.occurredAt)])).get();
    if (rows.length <= keep) return;
    for (final row in rows.skip(keep)) {
      await deleteCrash(row.id);
    }
  }
}

class CachedPayload {
  const CachedPayload({required this.data, required this.fetchedAt});

  final dynamic data;
  final DateTime fetchedAt;

  Duration get age => DateTime.now().toUtc().difference(fetchedAt);
  bool isStale(Duration ttl) => age > ttl;
}
