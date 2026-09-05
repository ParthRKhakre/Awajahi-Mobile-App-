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

  /// F5-05 — record money received from a customer against a trip.
  Future<ApiError?> recordPayment({
    required String tripId,
    required num amountRupees,
    required PaymentMode mode,
    DateTime? date,
    String? refNo,
    String? notes,
    String? label,
  }) async {
    try {
      await _outbox.enqueue(
        tenantId: _tenantId,
        method: 'POST',
        path: '/trips/${Uri.encodeComponent(tripId)}/payments',
        body: {
          'amount': amountRupees,
          'payment_type': mode.wire,
          'date': (date ?? DateTime.now()).toUtc().toIso8601String(),
          if (refNo != null && refNo.trim().isNotEmpty) 'ref_no': refNo.trim(),
          if (notes != null && notes.trim().isNotEmpty) 'notes': notes.trim(),
        },
        label: label,
      );
      return null;
    } on ApiError catch (e) {
      return e;
    }
  }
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
