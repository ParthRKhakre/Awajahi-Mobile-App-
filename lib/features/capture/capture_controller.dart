import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/error/api_error.dart';
import '../../core/net/api_client.dart';
import '../../core/outbox/outbox.dart';
import '../../core/providers.dart';
import '../auth/auth_controller.dart';
import '../money/models/money_overview.dart';
import '../trips/models/trip.dart';
import '../trips/trip_controller.dart';
import 'models/expense_draft.dart';
import 'models/split_draft.dart';

/// F5-01 … F5-07.
///
/// Everything here goes through the outbox rather than straight to the wire.
/// That is the whole point of the phase: a diesel bill is logged at a fuel
/// stop, which is exactly where there is no signal, and the write has to be
/// durable before the screen says it saved.
class CaptureController {
  const CaptureController(this._outbox, this._tenantId, this._api);

  final Outbox _outbox;
  final String _tenantId;
  final ApiClient _api;

  /// F5-02 — queue an expense.
  ///
  /// The receipt is handed over as a local path, not as bytes: the outbox
  /// presigns, PUTs to S3, persists the returned `s3_key` and only then sends
  /// the JSON. A retry after the upload succeeded re-sends the row without
  /// re-uploading the photo.
  Future<ApiError?> logExpense(ExpenseDraft draft) async {
    try {
      await _outbox.enqueue(
        tenantId: _tenantId,
        method: 'POST',
        path: '/expenses',
        body: draft.toJson(),
        label: draft.outboxLabel,
        attachmentPath: draft.receiptPath,
        attachmentMime: draft.receiptMime,
      );
      return null;
    } on ApiError catch (e) {
      return e;
    }
  }

  /// F-143 — queue a split bill. `POST /expenses/split`, which requires an
  /// idempotency key (every outbox row carries one) and is gated on
  /// `expenses:create`. Queued like a single expense, the bill photo uploaded
  /// first and added to the shared `attachments`, because the bill is split
  /// where it is paid — at the pump.
  Future<ApiError?> logSplit(SplitDraft draft) async {
    try {
      await _outbox.enqueue(
        tenantId: _tenantId,
        method: 'POST',
        path: '/expenses/split',
        body: draft.toJson(),
        label: draft.outboxLabel,
        attachmentPath: draft.receiptPath,
        attachmentMime: draft.receiptMime,
      );
      return null;
    } on ApiError catch (e) {
      return e;
    }
  }

  /// Add a bill to an expense that already exists.
  ///
  /// `PATCH /expenses/:id`, gated on `expenses:update`. Backend 782e2fa added
  /// `attachments` to what the update accepts and let `/expenses/presign` be
  /// called with `update` as well as `create`.
  ///
  /// Queued like a new expense: the bill is photographed where it is found,
  /// and the outbox uploads it before sending. The body carries the bills the
  /// expense already has and the outbox appends the new one, because the
  /// server replaces the array. The route has no idempotency middleware, but a
  /// replay sends the same array again and lands on the same result.
  Future<ApiError?> attachBill(
    Transaction tx, {
    required String path,
    required String mime,
  }) async {
    try {
      await _outbox.enqueue(
        tenantId: _tenantId,
        method: 'PATCH',
        path: '/expenses/${Uri.encodeComponent(tx.id)}',
        body: attachBillBody(tx),
        label: 'Bill for ${tx.title} ${tx.amount.format()}',
        attachmentPath: path,
        attachmentMime: mime,
      );
      return null;
    } on ApiError catch (e) {
      return e;
    }
  }

  /// The queued body, before the outbox adds the uploaded bill.
  static Map<String, dynamic> attachBillBody(Transaction tx) => {
    'attachments': [for (final a in tx.attachments) Map.of(a)],
  };

  /// F5-05 — record money received from a customer.
  ///
  /// With a trip it settles that trip's balance via `POST /trips/:id/payments`,
  /// which derives the customer from the trip. Without one it is an on-account
  /// receipt — `POST /payments` with the customer and an explicit null trip —
  /// that sits against the customer's balance until it is applied.
  Future<ApiError?> recordPayment({
    String? tripId,
    String? partyId,
    required num amountRupees,
    required PaymentMode mode,
    DateTime? date,
    String? refNo,
    String? notes,
    String? label,
  }) async {
    assert(
      tripId != null || partyId != null,
      'A payment needs a trip or a customer',
    );
    try {
      await _outbox.enqueue(
        tenantId: _tenantId,
        method: 'POST',
        path: tripId != null
            ? '/trips/${Uri.encodeComponent(tripId)}/payments'
            : '/payments',
        body: paymentBody(
          tripId: tripId,
          partyId: partyId,
          amountRupees: amountRupees,
          mode: mode,
          date: date ?? DateTime.now(),
          refNo: refNo,
          notes: notes,
        ),
        label: label,
      );
      return null;
    } on ApiError catch (e) {
      return e;
    }
  }

  /// One payment spread across several of the customer's trips:
  /// `POST /payments/split`, one PartyPayment per trip under a `SPLIT-PAY-`
  /// group. [body] comes from `splitPaymentBody`, already checked by
  /// `splitProblem`.
  ///
  /// Queued like a single payment. The route has the idempotency middleware,
  /// so a retry after a timeout the server had committed replays the stored
  /// answer instead of booking the lines again.
  Future<ApiError?> recordSplitPayment(
    Map<String, dynamic> body, {
    String? label,
  }) async {
    try {
      await _outbox.enqueue(
        tenantId: _tenantId,
        method: 'POST',
        path: '/payments/split',
        body: body,
        label: label,
      );
      return null;
    } on ApiError catch (e) {
      return e;
    }
  }

  /// The body for either endpoint. Separate so the on-account shape — party
  /// present, trip an explicit null rather than absent — can be tested.
  static Map<String, dynamic> paymentBody({
    String? tripId,
    String? partyId,
    required num amountRupees,
    required PaymentMode mode,
    required DateTime date,
    String? refNo,
    String? notes,
  }) => {
    'amount': amountRupees,
    'payment_type': mode.wire,
    'date': date.toUtc().toIso8601String(),
    // The trip endpoint takes the customer from the trip. /payments needs
    // it named, and treats a null trip_id as on-account.
    if (tripId == null) ...{'party_id': partyId, 'trip_id': null},
    if (refNo != null && refNo.trim().isNotEmpty) 'ref_no': refNo.trim(),
    if (notes != null && notes.trim().isNotEmpty) 'notes': notes.trim(),
  };

  /// Customer paid the driver directly: `POST /expenses/party-to-driver`
  /// books the income from the customer and the advance to the driver as one
  /// pair, linked by a `PTD-` split group.
  Future<ApiError?> recordPartyToDriver({
    required String partyId,
    required String driverId,
    required num amountRupees,
    required PaymentMode mode,
    DateTime? date,
    String? idempotencyKey,
  }) => _sendNow(
    '/expenses/party-to-driver',
    partyToDriverBody(
      partyId: partyId,
      driverId: driverId,
      amountRupees: amountRupees,
      mode: mode,
      date: date ?? DateTime.now(),
    ),
    idempotencyKey,
  );

  /// Money moved between two of the company's own accounts:
  /// `POST /expenses/contra` books it out of one and into the other as a pair
  /// linked by a `CONTRA-` split group.
  Future<ApiError?> recordContra({
    required String fromAccountId,
    required String toAccountId,
    required num amountRupees,
    required PaymentMode mode,
    DateTime? date,
    String? notes,
    String? idempotencyKey,
  }) => _sendNow(
    '/expenses/contra',
    contraBody(
      fromAccountId: fromAccountId,
      toAccountId: toAccountId,
      amountRupees: amountRupees,
      mode: mode,
      date: date ?? DateTime.now(),
      notes: notes,
    ),
    idempotencyKey,
  );

  /// Sent once, now, and never queued.
  ///
  /// [idempotencyKey] comes from the screen's RetryToken, so a second tap
  /// after a timeout carries the same key and body. A backend with the
  /// idempotency middleware on these routes (awajahi_v2 fix/route-permissions)
  /// replays the first answer; an older backend ignores the header. Until every
  /// deployed backend honours it, these stay off the outbox — a blind replay
  /// against an older server would book the pair twice — and without signal
  /// they simply fail and say so.
  ///
  /// A timeout is the one ambiguous outcome — the request may have landed —
  /// so it gets its own message rather than an invitation to tap again.
  Future<ApiError?> _sendNow(
    String path,
    Map<String, dynamic> body, [
    String? idempotencyKey,
  ]) async {
    try {
      await _api.post<dynamic>(
        path,
        body: body,
        idempotencyKey: idempotencyKey,
      );
      return null;
    } on ApiError catch (e) {
      if (e.code == ApiErrorCode.timeout) {
        return ApiError(
          code: e.code,
          message:
              'No reply from the server. It may have saved — check '
              'Transactions before trying again.',
          path: e.path,
        );
      }
      if (e.code == ApiErrorCode.offline) {
        return ApiError(
          code: e.code,
          message: 'No signal. Nothing was saved — try again when online.',
          path: e.path,
        );
      }
      return e;
    }
  }

  static Map<String, dynamic> partyToDriverBody({
    required String partyId,
    required String driverId,
    required num amountRupees,
    required PaymentMode mode,
    required DateTime date,
  }) => {
    'amount': amountRupees,
    'date': date.toUtc().toIso8601String(),
    'party_id': partyId,
    'driver_id': driverId,
    'payment_mode': mode.wire,
  };

  static Map<String, dynamic> contraBody({
    required String fromAccountId,
    required String toAccountId,
    required num amountRupees,
    required PaymentMode mode,
    required DateTime date,
    String? notes,
  }) => {
    'amount': amountRupees,
    'date': date.toUtc().toIso8601String(),
    'from_account_id': fromAccountId,
    'to_account_id': toAccountId,
    'payment_mode': mode.wire,
    // Left out when blank: the server writes "Contra to HDFC (...1234)"
    // itself, which says more than an empty note.
    if (notes != null && notes.trim().isNotEmpty) 'notes': notes.trim(),
  };
}

final captureControllerProvider = Provider<CaptureController>((ref) {
  return CaptureController(
    ref.watch(outboxProvider),
    ref.watch(tenantIdProvider),
    ref.watch(apiClientProvider),
  );
});

/// The active trip a lorry is currently running, if any.
///
/// Board 18: choosing the lorry infers the trip, so the common case — a
/// diesel bill against the lorry that is out right now — costs zero extra
/// taps. Read from the trip list already in hand, so it works offline.
Trip? activeTripForLorry(WidgetRef ref, String truckNo) {
  final plate = truckNo.replaceAll(RegExp(r'\s+'), '').toUpperCase();
  for (final t in ref.read(tripListProvider).trips) {
    if (!t.isActive) continue;
    final other = (t.truckNo ?? '')
        .replaceAll(RegExp(r'\s+'), '')
        .toUpperCase();
    if (other.isNotEmpty && other == plate) return t;
  }
  return null;
}
