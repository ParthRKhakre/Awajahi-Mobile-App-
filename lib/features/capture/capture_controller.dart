import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/error/api_error.dart';
import '../../core/outbox/outbox.dart';
import '../auth/auth_controller.dart';
import '../trips/models/trip.dart';
import '../trips/trip_controller.dart';
import 'models/expense_draft.dart';

/// F5-01 … F5-07.
///
/// Everything here goes through the outbox rather than straight to the wire.
/// That is the whole point of the phase: a diesel bill is logged at a fuel
/// stop, which is exactly where there is no signal, and the write has to be
/// durable before the screen says it saved.
class CaptureController {
  const CaptureController(this._outbox, this._tenantId);

  final Outbox _outbox;
  final String _tenantId;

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
}

final captureControllerProvider = Provider<CaptureController>((ref) {
  return CaptureController(
    ref.watch(outboxProvider),
    ref.watch(tenantIdProvider),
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
