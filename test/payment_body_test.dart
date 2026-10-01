import 'package:awajahi/features/capture/capture_controller.dart';
import 'package:awajahi/features/capture/models/expense_draft.dart';
import 'package:flutter_test/flutter_test.dart';

/// A payment goes to one of two endpoints. `POST /trips/:id/payments` takes
/// the customer from the trip; `POST /payments` needs the customer named and
/// reads a null `trip_id` as an on-account receipt.

void main() {
  final date = DateTime.utc(2026, 9, 30, 10);

  group('payment body', () {
    test('against a trip it carries no customer and no trip_id key', () {
      final body = CaptureController.paymentBody(
        tripId: 'TRIP-1',
        amountRupees: 5000,
        mode: PaymentMode.upi,
        date: date,
      );
      expect(body.containsKey('party_id'), isFalse);
      expect(body.containsKey('trip_id'), isFalse);
      expect(body['payment_type'], 'upi');
      expect(body['amount'], 5000);
    });

    test('on account it names the customer and an explicit null trip', () {
      final body = CaptureController.paymentBody(
        partyId: 'PARTY-1',
        amountRupees: 25000,
        mode: PaymentMode.bank,
        date: date,
      );
      expect(body['party_id'], 'PARTY-1');
      expect(body.containsKey('trip_id'), isTrue);
      expect(body['trip_id'], isNull);
      expect(body['date'], '2026-09-30T10:00:00.000Z');
    });

    test('blank reference and notes are left out, not sent empty', () {
      final body = CaptureController.paymentBody(
        partyId: 'PARTY-1',
        amountRupees: 1,
        mode: PaymentMode.cash,
        date: date,
        refNo: '  ',
        notes: '',
      );
      expect(body.containsKey('ref_no'), isFalse);
      expect(body.containsKey('notes'), isFalse);
    });

    test('a reference is trimmed', () {
      final body = CaptureController.paymentBody(
        tripId: 'TRIP-1',
        amountRupees: 1,
        mode: PaymentMode.cash,
        date: date,
        refNo: ' UTR123 ',
      );
      expect(body['ref_no'], 'UTR123');
    });
  });
}
