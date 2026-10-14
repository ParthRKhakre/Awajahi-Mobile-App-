import 'package:awajahi/core/money/money.dart';
import 'package:awajahi/features/trips/models/trip_draft.dart';
import 'package:awajahi/features/trips/models/trip_ledger.dart';
import 'package:flutter_test/flutter_test.dart';

/// The three ledgers come from three collections with three money types on
/// the wire, and the create form has to satisfy the server's own validation
/// before it posts. Both are pinned here.

void main() {
  group('charges', () {
    test('party_bill decides how the row reads', () {
      final rows = TripCharges.decode([
        {
          'charge_id': 'c1',
          'amount': 4500,
          'expense_type': 'Detention',
          'party_bill': true,
          'date': '2026-08-20T00:00:00.000Z',
        },
        {
          'charge_id': 'c2',
          'amount': 2000,
          'expense_type': 'Damage',
          'party_bill': false,
        },
      ]);
      expect(rows[0].tag, 'On the bill');
      expect(rows[0].signPositive, isTrue);
      expect(rows[1].tag, 'Not billed');
      expect(rows[1].signPositive, isFalse);
    });

    test('amounts are plain Numbers here, in rupees', () {
      final rows = TripCharges.decode([
        {
          'charge_id': 'c1',
          'amount': 4500,
          'expense_type': 'Detention',
          'party_bill': true,
        },
      ]);
      expect(rows.single.amount, Money.fromRupees(4500));
    });

    test('a charge with no type still says something', () {
      final rows = TripCharges.decode([
        {
          'charge_id': 'c1',
          'amount': 100,
          'expense_type': '',
          'party_bill': true,
        },
      ]);
      expect(rows.single.title, 'Charge');
    });

    test('rows with no id are dropped', () {
      final rows = TripCharges.decode([
        {'amount': 100, 'expense_type': 'X', 'party_bill': true},
        'garbage',
      ]);
      expect(rows, isEmpty);
    });
  });

  group('payments', () {
    test('a snake_case method reads as words', () {
      final rows = TripPayments.decode([
        {'payment_id': 'p1', 'amount': 40000, 'payment_type': 'bank_transfer'},
      ]);
      expect(rows.single.title, 'Bank transfer');
    });

    test('money received always reads as an inflow', () {
      final rows = TripPayments.decode([
        {'payment_id': 'p1', 'amount': 40000, 'payment_type': 'cash'},
      ]);
      expect(rows.single.signPositive, isTrue);
      expect(rows.single.amount.format(signed: true), '+₹40,000');
    });

    test('a reference number becomes the tag when present', () {
      expect(
        TripPayments.decode([
          {
            'payment_id': 'p1',
            'amount': 1,
            'payment_type': 'cheque',
            'ref_no': '004412',
          },
        ]).single.tag,
        'Ref 004412',
      );
      expect(
        TripPayments.decode([
          {
            'payment_id': 'p1',
            'amount': 1,
            'payment_type': 'cash',
            'ref_no': '',
          },
        ]).single.tag,
        isNull,
      );
    });
  });

  group('expenses', () {
    test('Decimal128 arrives as a String here and still decodes', () {
      // Expense.amount is the one money field on this screen that is not a
      // plain Number.
      final rows = TripExpenses.decode([
        {
          'expense_id': 'e1',
          'amount': '14200.50',
          'category': 'truck',
          'sub_category': 'diesel',
        },
      ]);
      expect(rows.single.amount.format(), '₹14,200.50');
    });

    test('the sub-category is the title, the category is the tag', () {
      final rows = TripExpenses.decode([
        {
          'expense_id': 'e1',
          'amount': '100',
          'category': 'truck',
          'sub_category': 'diesel',
        },
      ]);
      expect(rows.single.title, 'Diesel');
      expect(rows.single.tag, 'Truck');
    });

    test('with no sub-category it falls back to the bucket', () {
      final rows = TripExpenses.decode([
        {'expense_id': 'e1', 'amount': '100', 'category': 'office'},
      ]);
      expect(rows.single.title, 'Office');
      expect(rows.single.tag, isNull);
    });

    test('a receipt is flagged so the row can show a clip', () {
      expect(
        TripExpenses.decode([
          {
            'expense_id': 'e1',
            'amount': '1',
            'category': 'truck',
            'receipt_url': 'https://s3/x.jpg',
          },
        ]).single.hasAttachment,
        isTrue,
      );
      expect(
        TripExpenses.decode([
          {
            'expense_id': 'e1',
            'amount': '1',
            'category': 'truck',
            'receipt_url': '',
          },
        ]).single.hasAttachment,
        isFalse,
      );
    });
    test('txn_no carries through on expenses and payments', () {
      expect(
        TripExpenses.decode([
          {'expense_id': 'e1', 'amount': '1', 'txn_no': 'txn-00012'},
        ]).single.txnNo,
        'txn-00012',
      );
      expect(
        TripPayments.decode([
          {'payment_id': 'p1', 'amount': 1, 'txn_no': 'txn-00013'},
        ]).single.txnNo,
        'txn-00013',
      );
      // Rows from before the backfill carry null.
      expect(
        TripExpenses.decode([
          {'expense_id': 'e1', 'amount': '1', 'txn_no': null},
        ]).single.txnNo,
        isNull,
      );
    });
  });

  group('ledger totals', () {
    test('sums what is in it', () {
      final l = Ledger.of(
        TripExpenses.decode([
          {'expense_id': 'e1', 'amount': '14200', 'category': 'truck'},
          {'expense_id': 'e2', 'amount': '3000', 'category': 'trip'},
        ]),
      );
      expect(l.total, Money.fromRupees(17200));
      expect(l.entries.length, 2);
    });

    test('an empty ledger totals zero rather than being null', () {
      final l = Ledger.of(const []);
      expect(l.isEmpty, isTrue);
      expect(l.total, Money.zero);
    });

    test('a non-list payload yields nothing instead of throwing', () {
      expect(TripCharges.decode(null), isEmpty);
      expect(TripPayments.decode(<String, dynamic>{}), isEmpty);
      expect(TripExpenses.decode('nope'), isEmpty);
    });
  });

  group('create draft', () {
    TripDraft base() => TripDraft(
      origin: 'Nagpur',
      destination: 'Raipur',
      partyId: 'p1',
      partyName: 'Sharma',
      startDate: DateTime.utc(2026, 8, 28),
      truckNo: 'MH 12 AB 1234',
      freight: Money.fromRupees(68000),
      fmNo: 'FM-1',
    );

    test('step 1 needs both ends of the route, a customer and a date', () {
      expect(base().step1Done, isTrue);
      expect(base().copyWith(origin: '  ').step1Done, isFalse);
      expect(const TripDraft().step1Done, isFalse);
    });

    test('an own lorry needs only the lorry', () {
      expect(base().step2Done, isTrue);
      expect(base().copyWith(clearTruck: true).step2Done, isFalse);
    });

    test('a hired lorry additionally needs a supplier and a hire cost', () {
      // The server refuses both; catching it here means the user is told on
      // the step that owns the field rather than after submitting.
      final hired = base().copyWith(hired: true);
      expect(hired.step2Done, isFalse);

      final withSupplier = hired.copyWith(supplierId: 's1');
      expect(withSupplier.step2Done, isFalse, reason: 'hire cost still zero');

      expect(
        withSupplier.copyWith(hireCost: Money.fromRupees(50000)).step2Done,
        isTrue,
      );
    });

    test('step 3 needs a freight above zero and an FM number', () {
      expect(base().step3Done, isTrue);
      expect(base().copyWith(freight: Money.zero).step3Done, isFalse);
      expect(base().copyWith(fmNo: '   ').step3Done, isFalse);
    });

    test('LR is optional but must match the server pattern when given', () {
      expect(TripDraft.lrLooksValid(''), isTrue);
      expect(TripDraft.lrLooksValid('LR-88213'), isTrue);
      expect(TripDraft.lrLooksValid('MH/12/2026'), isTrue);
      expect(TripDraft.lrLooksValid('ab'), isFalse, reason: 'under 3 chars');
      expect(TripDraft.lrLooksValid('LR 88213'), isFalse, reason: 'no spaces');
      expect(TripDraft.lrLooksValid('LR#88213'), isFalse, reason: 'bad char');
    });

    test('lowercase LR passes because it is upper-cased on the way out', () {
      expect(TripDraft.lrLooksValid('lr-88213'), isTrue);
      expect(base().copyWith(lr: 'lr-88213').toJson()['lr'], 'LR-88213');
    });

    test('the body carries exactly what the server validates', () {
      final j = base().toJson();
      expect(j['party_id'], 'p1');
      expect((j['route'] as Map)['origin'], 'Nagpur');
      expect(j['truck_no'], 'MH 12 AB 1234');
      expect(j['fm_no'], 'FM-1');
      expect(j['ownership_mode'], 'self');
      // Money goes over as a plain decimal string in rupees.
      expect(j['amount'], '68000.00');
      // Supplier fields are absent entirely on an own-lorry trip rather than
      // sent as nulls, which the validator would read as present-and-empty.
      expect(j.containsKey('supplier_id'), isFalse);
      expect(j.containsKey('truck_hire_cost'), isFalse);
      expect(j.containsKey('lr'), isFalse, reason: 'blank LR is omitted');
    });

    test('a hired trip carries the supplier and the hire cost', () {
      final j = base()
          .copyWith(
            hired: true,
            supplierId: 's1',
            hireCost: Money.fromRupees(50000),
          )
          .toJson();
      expect(j['ownership_mode'], 'supplier');
      expect(j['supplier_id'], 's1');
      expect(j['truck_hire_cost'], '50000.00');
    });

    test('switching to hired drops the lorry chosen under the old scope', () {
      // availability is scoped by ownership, so a self lorry is not a valid
      // supplier lorry and must not survive the switch.
      final d = base().copyWith(hired: true, clearTruck: true);
      expect(d.truckNo, isNull);
    });
  });

  group('pick options', () {
    test('a truck is addressed by its plate, not its id', () {
      final opts = PickOption.trucks([
        {
          'truck_id': 'T1',
          'truck_no': 'MH 12 AB 1234',
          'truck_type': 'Trailer',
          'busy': true,
        },
      ]);
      expect(opts.single.id, 'MH 12 AB 1234');
      expect(opts.single.busy, isTrue);
      expect(opts.single.sublabel, 'Trailer');
    });

    test('rows missing an id or a name are skipped', () {
      final opts = PickOption.parties([
        {'party_id': 'p1', 'name': 'Sharma'},
        {'party_id': 'p2'},
        {'name': 'No id'},
        'garbage',
      ]);
      expect(opts.length, 1);
    });

    test('busy defaults to free when the flag is absent', () {
      expect(
        PickOption.drivers([
          {'driver_id': 'd1', 'name': 'Ravi'},
        ]).single.busy,
        isFalse,
      );
    });
  });
}
