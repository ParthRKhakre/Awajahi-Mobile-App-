import 'package:awajahi/core/money/money.dart';
import 'package:awajahi/features/auth/session.dart';
import 'package:awajahi/features/capture/models/expense_draft.dart';
import 'package:awajahi/features/munshi/models/munshi.dart';
import 'package:awajahi/features/munshi/munshi_controller.dart';
import 'package:flutter_test/flutter_test.dart';

/// Phase 13. Munshi proposes and never writes, its reply envelope is flat, and
/// the proposal it hands back can be one `POST /expenses` would refuse. All
/// three are pinned here.

SessionAccess access({
  Map<String, List<String>> grants = const {},
  bool entityLinked = false,
}) => SessionAccess(
  permissions: Permissions.fromJson(grants),
  isEntityLinked: entityLinked,
);

Map<String, Object?> expenseJson({
  Object? amount = 4200,
  String category = 'trip',
  String sub = 'Diesel / Fuel',
  String? tripId = 'TRP-1',
  String? truckId = 'TRK-1',
  String? driverId,
  String mode = 'cash',
  String type = 'debit',
  Map<String, Object?>? attachment,
}) => {
  'transaction_type': type,
  'date': '2026-09-26',
  'amount': amount,
  'category': category,
  'sub_category': sub,
  'payment_mode': mode,
  'trip_id': tripId,
  'truck_id': truckId,
  'driver_id': driverId,
  'notes': 'Diesel at Sharma pump',
  '_truck_no': 'MH12AB1234',
  '_trip_label': 'FM-9: Pune → Nagpur [MH12AB1234]',
  if (attachment != null) '_attachment': attachment,
};

Map<String, Object?> reply({
  String type = 'action',
  String text = 'I found a Diesel / Fuel expense of ₹4,200.',
  Map<String, Object?>? action,
}) => {'type': type, 'text': text, 'action': action};

void main() {
  group('who may talk to Munshi', () {
    test('a role holding both sides of the ledger may', () {
      expect(
        canUseMunshi(
          access(
            grants: const {
              'invoices': ['read'],
              'expenses': ['read'],
            },
          ),
        ),
        isTrue,
      );
    });

    test('a role holding one side may not', () {
      // askMunshi bakes per-trip freight, hire cost and net profit into its
      // prompt, so this is the money gate, not an expenses gate.
      expect(
        canUseMunshi(
          access(
            grants: const {
              'expenses': ['read'],
            },
          ),
        ),
        isFalse,
      );
    });

    test('an outside party may not, whatever it holds', () {
      // A supplier could otherwise ask what we made on its own loads.
      expect(
        canUseMunshi(
          access(
            grants: const {
              '*': ['*'],
            },
            entityLinked: true,
          ),
        ),
        isFalse,
      );
    });
  });

  group('the reply envelope', () {
    test('an action reply carries its action', () {
      final r = MunshiReply.fromJson(
        reply(action: {'intent': 'add_expense', 'expense': expenseJson()}),
      );

      expect(r.hasAction, isTrue);
      expect(r.action!.intent, MunshiIntent.addExpense);
      expect(r.action!.expense!.amount, Money.fromRupees(4200));
    });

    test('an action block on an answer reply is ignored', () {
      // The server nulls the action itself when type is 'answer'. Trusting
      // the block over the type would show a card it had decided against.
      final r = MunshiReply.fromJson(
        reply(
          type: 'answer',
          action: {'intent': 'add_expense', 'expense': expenseJson()},
        ),
      );
      expect(r.hasAction, isFalse);
    });

    test('an empty text still reads as something', () {
      final r = MunshiReply.fromJson(reply(text: '', action: null));
      expect(r.text, isNotEmpty);
    });

    test('a bank statement is an action with no expense', () {
      final r = MunshiReply.fromJson(
        reply(action: {'intent': 'import_bank_statement'}),
      );
      expect(r.action!.intent, MunshiIntent.importBankStatement);
      expect(r.action!.isExpense, isFalse);
    });

    test('an intent added after this build reads as unknown', () {
      final r = MunshiReply.fromJson(reply(action: {'intent': 'file_gst'}));
      expect(r.action!.intent, MunshiIntent.unknown);
      expect(r.action!.isExpense, isFalse);
    });
  });

  group('confidence', () {
    test('only an upload carries one', () {
      // askMunshi returns no confidence at all, and a made-up 100 would be
      // worse than none.
      final typed = MunshiReply.fromJson(
        reply(action: {'intent': 'add_expense', 'expense': expenseJson()}),
      );
      expect(typed.action!.confidence, isNull);
      expect(typed.action!.isUncertain, isFalse);

      final scanned = MunshiReply.fromJson(
        reply(
          action: {
            'intent': 'add_expense',
            'confidence': 62,
            'expense': expenseJson(),
          },
        ),
      );
      expect(scanned.action!.isUncertain, isTrue);
    });
  });

  group('what the confirm would post', () {
    test('a complete trip expense is postable', () {
      final e = ProposedExpense.fromJson(expenseJson());
      expect(e.isPostable, isTrue);
      expect(e.blocker, isNull);
    });

    test('a trip expense with no trip is refused before it is queued', () {
      // The Zod schema refines that a trip expense names a trip. Munshi's
      // enrichment adopts the only active trip when there is one, and can
      // legitimately come up empty.
      final e = ProposedExpense.fromJson(expenseJson(tripId: null));
      expect(e.isPostable, isFalse);
      expect(e.blocker, contains('trip'));
    });

    test('a lorry expense with no lorry is refused', () {
      final e = ProposedExpense.fromJson(
        expenseJson(category: 'truck', truckId: null, tripId: null),
      );
      expect(e.isPostable, isFalse);
    });

    test('an office expense needs no link', () {
      final e = ProposedExpense.fromJson(
        expenseJson(
          category: 'office',
          sub: 'Miscellaneous Office',
          tripId: null,
          truckId: null,
        ),
      );
      expect(e.isPostable, isTrue);
    });

    test('a zero amount is refused', () {
      final e = ProposedExpense.fromJson(expenseJson(amount: 0));
      expect(e.isPostable, isFalse);
      expect(e.blocker, contains('amount'));
    });

    test('the body carries the link field the category demands', () {
      final body = ProposedExpense.fromJson(expenseJson()).toJson();
      expect(body['category'], 'trip');
      expect(body['trip_id'], 'TRP-1');
      expect(body['transaction_type'], 'debit');
      expect(body['amount'], '4200.00');
    });

    test('income keeps its transaction_type', () {
      // ExpenseDraft hardcodes debit, which is why a proposal does not go
      // through it.
      final body = ProposedExpense.fromJson(
        expenseJson(
          type: 'credit',
          category: 'office',
          sub: 'Other Income',
          tripId: null,
          truckId: null,
        ),
      ).toJson();
      expect(body['transaction_type'], 'credit');
    });

    test(
      'an already-stored receipt travels as attachments, not a re-upload',
      () {
        // uploadReceipt PUTs to S3 before it answers and hands back the key.
        final e = ProposedExpense.fromJson(
          expenseJson(
            attachment: {
              's3_key': 'tenants/t1/expenses/abc.jpg',
              'file_type': 'image/jpeg',
            },
          ),
        );
        final body = e.toJson();

        expect(body['has_bill'], isTrue);
        expect((body['attachments'] as List).single, {
          's3_key': 'tenants/t1/expenses/abc.jpg',
          'file_type': 'image/jpeg',
        });
      },
    );

    test('no receipt means no attachments key at all', () {
      final body = ProposedExpense.fromJson(expenseJson()).toJson();
      expect(body.containsKey('attachments'), isFalse);
      expect(body['has_bill'], isFalse);
    });
  });

  group('decode leniency', () {
    test('an unknown category falls back rather than throwing', () {
      final e = ProposedExpense.fromJson(expenseJson(category: 'vibes'));
      expect(e.category, ExpenseCategory.office);
    });

    test('an unknown payment mode falls back to cash', () {
      final e = ProposedExpense.fromJson(expenseJson(mode: 'barter'));
      expect(e.mode, PaymentMode.cash);
    });

    test('an amount that arrives as a string still decodes', () {
      // The model is told "no symbols" and the server does not re-check.
      final e = ProposedExpense.fromJson(expenseJson(amount: '4,200.50'));
      expect(e.amount.paise, 420050);
    });

    test('the display labels are read but never sent back', () {
      final e = ProposedExpense.fromJson(expenseJson());
      expect(e.truckNo, 'MH12AB1234');
      expect(e.linkLabel, 'FM-9: Pune → Nagpur [MH12AB1234]');

      final body = e.toJson();
      expect(body.containsKey('_truck_no'), isFalse);
      expect(body.containsKey('_trip_label'), isFalse);
    });
  });
}
