import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../db/database.dart';
import '../error/api_error.dart';
import '../net/api_client.dart';
import '../providers.dart';

/// F0-12 — the write queue.
///
/// Nothing in this app POSTs directly. A capture screen calls [enqueue] and
/// returns; [drain] does the network work whenever there is a connection.
///
/// The three rules that make it safe:
///
/// 1. **The idempotency key is generated at enqueue time.** A retry after a
///    dropped connection replays the same key, and the server returns its
///    cached response instead of creating a second expense.
/// 2. **The drain is serial.** The server's idempotency check is
///    check-then-insert-after-response, so two genuinely simultaneous requests
///    with the same key can both slip through (audit §2.6). One at a time
///    sidesteps that entirely.
/// 3. **A transport failure stops the drain, it does not fail the row.** Being
///    offline is the normal condition; only the server saying no is a failure.
class Outbox {
  Outbox(this._db, this._api);

  final AppDatabase _db;
  final ApiClient _api;

  static const _uuid = Uuid();

  /// Give up after this many server-side failures and surface the row to the
  /// user. Transport failures do not count towards it.
  static const maxAttempts = 8;

  bool _draining = false;

  /// Fired after a drain in which at least one row reached the server.
  ///
  /// Cached reads are known-stale at that moment, not merely old: this app
  /// changed the server state, so the trip list, the money figures and the
  /// ledgers are all describing a world one write out of date.
  void Function()? onSent;

  /// Queues a mutation and returns its idempotency key.
  ///
  /// [label] is what the pending-items list shows the user — "Diesel ₹14,200".
  /// [attachmentPath] is a local file that must be presigned and PUT to S3
  /// before the request body is sent; its returned `s3_key` is merged into the
  /// body as `attachments`.
  Future<String> enqueue({
    required String tenantId,
    required String method,
    required String path,
    required Map<String, dynamic> body,
    String? label,
    String? attachmentPath,
    String? attachmentMime,

    /// When set, the row is sent as multipart with the file under this form
    /// field and [body] as the accompanying fields — the path documents take,
    /// since `POST /api/documents` accepts the file directly with no presign.
    String? attachmentField,
  }) async {
    final key = ApiClient.newIdempotencyKey();
    await _db.enqueue(
      OutboxEntriesCompanion.insert(
        id: _uuid.v4(),
        tenantId: tenantId,
        method: method.toUpperCase(),
        path: path,
        body: jsonEncode(body),
        idempotencyKey: key,
        status: OutboxStatus.pending,
        createdAt: DateTime.now().toUtc(),
        label: Value(label),
        attachmentPath: Value(attachmentPath),
        attachmentMime: Value(attachmentMime),
        attachmentField: Value(attachmentField),
      ),
    );
    unawaited(drain());
    return key;
  }

  /// Sends queued rows one at a time until the queue empties or the network
  /// gives out. Safe to call from anywhere, as often as you like.
  Future<void> drain() async {
    if (_draining) return;
    _draining = true;
    var sentAny = false;
    try {
      await _db.recoverInflight();
      while (true) {
        final entry = await _db.nextPending();
        if (entry == null) break;
        final before = entry.id;
        final keepGoing = await _send(entry);
        // A row that left the queue is a row the server now has. Rows that
        // failed permanently also leave, so this asks the table rather than
        // assuming — it is the difference between "we sent something" and
        // "we tried".
        final still = await _db.statusOf(before);
        if (still == OutboxStatus.done) sentAny = true;
        if (!keepGoing) break;
      }
      await _db.purgeSent();
    } finally {
      _draining = false;
    }
    if (sentAny) onSent?.call();
  }

  /// Returns false when the drain should stop — no connection, so the next row
  /// would fail the same way.
  Future<bool> _send(OutboxEntry entry) async {
    await _db.markStatus(entry.id, OutboxStatus.inflight);
    final body = jsonDecode(entry.body) as Map<String, dynamic>;

    try {
      // Multipart rows go in one shot: the file and the fields travel
      // together, so there is nothing to persist between steps and a retry
      // simply replays the whole request under the same idempotency key.
      final field = entry.attachmentField;
      if (field != null && entry.attachmentPath != null) {
        final file = File(entry.attachmentPath!);
        if (!await file.exists()) {
          await _db.markStatus(
            entry.id,
            OutboxStatus.failed,
            lastError:
                'The file was removed from the device before it could '
                'be uploaded.',
          );
          return true;
        }
        await _api.postMultipart<dynamic>(
          entry.path,
          file: file,
          fileField: field,
          fields: body.map((k, v) => MapEntry(k, v?.toString() ?? '')),
          contentType: entry.attachmentMime,
          idempotencyKey: entry.idempotencyKey,
        );
        await _db.markStatus(entry.id, OutboxStatus.done);
        await _deleteLocalFile(entry.attachmentPath);
        return true;
      }

      // Attachment first, and only once: the key is persisted so a retry of
      // the JSON request never re-uploads the bytes.
      var s3Key = entry.attachmentKey;
      if (entry.attachmentPath != null && s3Key == null) {
        s3Key = await _uploadAttachment(entry);
        if (s3Key != null) await _db.setAttachmentKey(entry.id, s3Key);
      }
      final sent = s3Key == null
          ? body
          : withAttachment(body, s3Key, entry.attachmentMime ?? 'image/jpeg');

      await switch (entry.method) {
        'PATCH' => _api.patch<dynamic>(
          entry.path,
          body: sent,
          idempotencyKey: entry.idempotencyKey,
        ),
        'PUT' => _api.put<dynamic>(
          entry.path,
          body: sent,
          idempotencyKey: entry.idempotencyKey,
        ),
        _ => _api.post<dynamic>(
          entry.path,
          body: sent,
          idempotencyKey: entry.idempotencyKey,
        ),
      };

      await _db.markStatus(entry.id, OutboxStatus.done);
      await _deleteLocalFile(entry.attachmentPath);
      return true;
    } on ApiError catch (e) {
      return _handleFailure(entry, e);
    } catch (e) {
      return _handleFailure(
        entry,
        ApiError(code: ApiErrorCode.unknown, message: e.toString()),
      );
    }
  }

  Future<bool> _handleFailure(OutboxEntry entry, ApiError e) async {
    // Nothing reached the server. Not a failure — put it back and stop.
    if (e.isTransport) {
      await _db.markStatus(
        entry.id,
        OutboxStatus.pending,
        lastError: e.message,
      );
      return false;
    }

    // The body changed between enqueue and send. That is a bug in this code,
    // not a server problem, and retrying will never fix it.
    if (e.code == ApiErrorCode.idempotencyKeyReused) {
      await _db.markStatus(
        entry.id,
        OutboxStatus.failed,
        lastError:
            'Idempotency key reused with a different body — '
            'the queued request was mutated after enqueue.',
      );
      return true;
    }

    // The session is gone. Leave the row pending; it will go out after the
    // next login rather than being thrown away.
    if (e.isFatalAuth || e.code == ApiErrorCode.passwordChangeRequired) {
      await _db.markStatus(
        entry.id,
        OutboxStatus.pending,
        lastError: e.message,
      );
      return false;
    }

    // The role cannot do this, and no amount of waiting changes that.
    //
    // Two ways to get here, and the row cannot tell them apart: the UI failed
    // to hide a control (`ApiError.isPermissionBug` — a bug in this app), or
    // the role changed between enqueue and send. The second is ordinary on a
    // phone: a driver queues an expense in a yard with no signal and the
    // owner narrows the role before it drains.
    //
    // The generic branch below would also park this row, with the server's
    // message — "Your role doesn't allow that." True, and it reads like
    // something to try again later. This one says the row is finished.
    if (e.isPermissionBug) {
      await _db.markStatus(
        entry.id,
        OutboxStatus.failed,
        lastError:
            "Your role doesn't allow this any more. It was not sent, and "
            'it will not be retried.',
        bumpAttempts: true,
      );
      return true;
    }

    final status = e.status ?? 0;
    final permanent = status >= 400 && status < 500 && status != 429;
    final attempts = entry.attempts + 1;

    if (permanent || attempts >= maxAttempts) {
      await _db.markStatus(
        entry.id,
        OutboxStatus.failed,
        lastError: e.message,
        bumpAttempts: true,
      );
      return true;
    }

    // Exponential backoff, capped at five minutes.
    final delay = Duration(seconds: (1 << attempts).clamp(2, 300));
    await _db.markStatus(
      entry.id,
      OutboxStatus.pending,
      lastError: e.message,
      bumpAttempts: true,
      nextAttemptAt: DateTime.now().toUtc().add(delay),
    );
    return false;
  }

  /// [body] with the uploaded file added to its `attachments`.
  ///
  /// Appended, not assigned. A new expense queues no `attachments` and gets a
  /// list of one; attaching a bill to an existing expense queues the bills it
  /// already has, because `PATCH /expenses/:id` replaces the whole array and
  /// assigning would delete them.
  static Map<String, dynamic> withAttachment(
    Map<String, dynamic> body,
    String s3Key,
    String mime,
  ) {
    final existing = body['attachments'];
    return {
      ...body,
      'attachments': [
        if (existing is List) ...existing,
        {'s3_key': s3Key, 'file_type': mime},
      ],
    };
  }

  /// presign → PUT → return the `s3_key`.
  ///
  /// The presign URL has a one-hour TTL, which a queued row can easily outlive
  /// on a long drive, so it is always freshly requested here rather than stored
  /// at enqueue time.
  Future<String?> _uploadAttachment(OutboxEntry entry) async {
    final path = entry.attachmentPath;
    if (path == null) return null;
    final file = File(path);
    if (!await file.exists()) return null;

    final mime = entry.attachmentMime ?? 'image/jpeg';
    final presign = await _api.post<Map<dynamic, dynamic>>(
      '/expenses/presign',
      body: {
        'file_name': path.split(Platform.pathSeparator).last,
        'file_type': mime,
      },
    );
    final data = presign['data'];
    if (data is! Map) return null;

    final url = data['url']?.toString();
    final key = data['s3_key']?.toString();
    if (url == null || key == null) return null;

    // Content-Type is part of the signature. A mismatch fails with an opaque
    // 403, so it must be byte-identical to the file_type sent above.
    await _api.putToS3(url: url, file: file, contentType: mime);
    return key;
  }

  Future<void> _deleteLocalFile(String? path) async {
    if (path == null) return;
    try {
      final f = File(path);
      if (await f.exists()) await f.delete();
    } catch (_) {
      // A leftover temp file is not worth surfacing.
    }
  }
}

final outboxProvider = Provider<Outbox>(
  (ref) => Outbox(ref.watch(databaseProvider), ref.watch(apiClientProvider)),
);

/// Rows the user can still see as pending or failed.
///
/// Keyed by tenant rather than reading the session directly, so `core/` never
/// has to import `features/auth/`. Call sites pass `ref.watch(tenantIdProvider)`.
final pendingWritesProvider = StreamProvider.family<List<OutboxEntry>, String>((
  ref,
  tenantId,
) {
  return ref.watch(databaseProvider).watchUnsent(tenantId);
});
