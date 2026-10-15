import 'package:awajahi/core/outbox/outbox.dart';
import 'package:awajahi/features/capture/capture_controller.dart';
import 'package:awajahi/features/money/models/money_overview.dart';
import 'package:flutter_test/flutter_test.dart';

/// Adding a bill to an expense that already exists. `PATCH /expenses/:id`
/// replaces the `attachments` array outright, so the bills already there have
/// to travel with the new one or they are deleted.

Map<String, Object?> expenseJson({
  List<Object?>? attachments,
  String status = 'submitted',
  String? paymentId,
  String? splitGroupId,
}) => {
  'expense_id': 'EXP-1',
  'payment_id': paymentId,
  'split_group_id': splitGroupId,
  'category': 'truck',
  'sub_category': 'Tyres',
  'amount': '4200.00',
  'status': status,
  'transaction_type': 'debit',
  'attachments': attachments,
};

void main() {
  group('the outbox adds the upload to the body', () {
    test('a new expense gets a list of one', () {
      final body = Outbox.withAttachment({'amount': 10}, 'k1', 'image/jpeg');
      expect(body['attachments'], [
        {'s3_key': 'k1', 'file_type': 'image/jpeg'},
      ]);
      expect(body['amount'], 10);
    });

    test('an existing list is appended to, not replaced', () {
      final body = Outbox.withAttachment(
        {
          'attachments': [
            {'s3_key': 'old', 'file_type': 'application/pdf'},
          ],
        },
        'new',
        'image/jpeg',
      );
      expect(body['attachments'], [
        {'s3_key': 'old', 'file_type': 'application/pdf'},
        {'s3_key': 'new', 'file_type': 'image/jpeg'},
      ]);
    });

    test('the queued body itself is not mutated', () {
      // A retry re-reads the stored body; appending in place would add the
      // key twice on the second attempt.
      final queued = <String, dynamic>{
        'attachments': [
          {'s3_key': 'old'},
        ],
      };
      Outbox.withAttachment(queued, 'new', 'image/jpeg');
      expect(queued['attachments'], hasLength(1));
    });
  });

  group('which rows can take a bill', () {
    test('the server array is kept whole, every field', () {
      final tx = Transaction.fromJson(
        expenseJson(
          attachments: [
            {'s3_key': 'a', 'file_type': 'image/png', 'file_name': 'x.png'},
            'not a map',
          ],
        ),
      );
      expect(tx.attachments, [
        {'s3_key': 'a', 'file_type': 'image/png', 'file_name': 'x.png'},
      ]);
      expect(CaptureController.attachBillBody(tx), {
        'attachments': [
          {'s3_key': 'a', 'file_type': 'image/png', 'file_name': 'x.png'},
        ],
      });
    });

    test('a plain expense can, with or without bills', () {
      expect(Transaction.fromJson(expenseJson()).canAttachBill, isTrue);
      expect(
        CaptureController.attachBillBody(Transaction.fromJson(expenseJson())),
        {'attachments': <Object?>[]},
      );
    });

    test('a voided expense, a payment and a split line cannot', () {
      expect(
        Transaction.fromJson(expenseJson(status: 'voided')).canAttachBill,
        isFalse,
      );
      expect(
        Transaction.fromJson(expenseJson(paymentId: 'PAY-1')).canAttachBill,
        isFalse,
      );
      expect(
        Transaction.fromJson(expenseJson(splitGroupId: 'SPL-1')).canAttachBill,
        isFalse,
      );
    });
  });
}
