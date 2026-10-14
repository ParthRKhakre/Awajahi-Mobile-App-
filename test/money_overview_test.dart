import 'package:awajahi/core/money/money.dart';
import 'package:awajahi/features/money/models/money_overview.dart';
import 'package:awajahi/features/money/models/report.dart';
import 'package:flutter_test/flutter_test.dart';

/// Money & Reports reads three shapes: the overview (where `cash_in` may or
/// may not exist depending on how old the server is), the expense list, and
/// the self-describing report envelope that one renderer has to cover.

void main() {
  group('overview', () {
    test('prefers cash_in, and says the figure is exact', () {
      final o = MoneyOverview.fromJson({
        'money_in': 2400000,
        'cash_in': 1842000,
        'money_out': 1196500,
      });
      expect(o.moneyIn, Money.fromRupees(1842000));
      expect(o.exact, isTrue);
      expect(o.net, Money.fromRupees(1842000 - 1196500));
    });

    test('falls back to money_in and flags itself as approximate', () {
      // Board 14 carried that caveat permanently; it now applies only to a
      // server that predates the fix.
      final o = MoneyOverview.fromJson({
        'money_in': 2400000,
        'money_out': 1196500,
      });
      expect(o.moneyIn, Money.fromRupees(2400000));
      expect(o.exact, isFalse);
    });

    test('a zero cash_in is still exact, not a missing field', () {
      final o = MoneyOverview.fromJson({'money_in': 500, 'cash_in': 0});
      expect(o.moneyIn, Money.zero);
      expect(o.exact, isTrue);
    });

    test('net goes negative rather than clamping', () {
      final o = MoneyOverview.fromJson({'cash_in': 100, 'money_out': 400});
      expect(o.net.paise, lessThan(0));
    });
  });

  group('spend slices', () {
    test('are ordered, and empty buckets are dropped', () {
      final slices = SpendSlice.decode({
        'truck': 14200,
        'trip': 3000,
        'office': 0,
        'driver_advance': 500,
      });
      expect(slices.map((s) => s.key).toList(), [
        'truck',
        'trip',
        'driver_advance',
      ]);
    });

    test('a bucket this build has never seen folds into Other, last', () {
      // Otherwise it would vanish and the slices would not sum to the total.
      final slices = SpendSlice.decode({'truck': 1000, 'crypto_mining': 250});
      expect(slices.last.key, 'other');
      expect(slices.last.amount, Money.fromRupees(250));
    });

    test('the slices sum to the total the donut prints', () {
      final o = MoneyOverview.fromJson({
        'cash_in': 0,
        'money_out': 17700,
        'breakdown_by_category': {'truck': 14200, 'trip': 3000, 'office': 500},
      });
      expect(o.totalSpend, Money.fromRupees(17700));
    });

    test('a malformed breakdown yields no slices rather than throwing', () {
      expect(SpendSlice.decode(null), isEmpty);
      expect(SpendSlice.decode('nope'), isEmpty);
    });
  });

  group('periods', () {
    test('this month runs from the first to today', () {
      final r = MoneyPeriod.thisMonth.range(now: DateTime.utc(2026, 8, 28, 6));
      expect(r.from, '2026-08-01');
      expect(r.to, '2026-08-28');
    });

    test('last month is the whole previous month', () {
      final r = MoneyPeriod.lastMonth.range(now: DateTime.utc(2026, 8, 28, 6));
      expect(r.from, '2026-07-01');
      expect(r.to, '2026-07-31');
    });

    test('last 30 days is inclusive of today', () {
      final r = MoneyPeriod.last30.range(now: DateTime.utc(2026, 8, 28, 6));
      expect(r.from, '2026-07-30');
      expect(r.to, '2026-08-28');
    });

    test('a January date rolls last month back into December', () {
      final r = MoneyPeriod.lastMonth.range(now: DateTime.utc(2026, 1, 15, 6));
      expect(r.from, '2025-12-01');
      expect(r.to, '2025-12-31');
    });
  });

  group('transactions', () {
    Map<String, dynamic> tx({
      Object? id = 'e1',
      Object? amount = 14200,
      String type = 'debit',
      String? sub = 'diesel',
      String? cat = 'truck',
      Object? truck = 'MH 12 AB 1234',
      Object? status,
      Object? receipt,
    }) => {
      'expense_id': id,
      'amount': amount,
      'transaction_type': type,
      'sub_category': sub,
      'category': cat,
      'truck_no': truck,
      'date': '2026-08-20T00:00:00.000Z',
      'payment_mode': 'fuel_card',
      'status': status,
      'receipt_url': receipt,
    };

    test('Decimal128 amounts arriving as Strings decode', () {
      expect(
        Transaction.fromJson(tx(amount: '14200.50')).amount.format(),
        '₹14,200.50',
      );
    });

    test('direction comes off transaction_type', () {
      expect(Transaction.fromJson(tx(type: 'credit')).incoming, isTrue);
      expect(Transaction.fromJson(tx(type: 'debit')).incoming, isFalse);
    });

    test('what it is attached to is never lost', () {
      expect(Transaction.fromJson(tx()).attachedTo, 'MH 12 AB 1234');
      // Falls through the labels populateExpenses may have attached.
      final trip = Transaction.fromJson(
        tx(truck: null)..['trip_route'] = 'Nagpur → Raipur',
      );
      expect(trip.attachedTo, 'Nagpur → Raipur');
    });

    test('snake_case wire words read as words', () {
      final t = Transaction.fromJson(tx(sub: 'driver_advance'));
      expect(t.title, 'Driver advance');
      expect(t.mode, 'Fuel card');
    });

    test('a voided row is flagged — the one thing red is for here', () {
      expect(Transaction.fromJson(tx(status: 'voided')).voided, isTrue);
      expect(Transaction.fromJson(tx(status: 'approved')).voided, isFalse);
    });

    test('a receipt is detected from either shape', () {
      expect(
        Transaction.fromJson(tx(receipt: 'https://s3/x')).hasReceipt,
        isTrue,
      );
      final withAttachments = Transaction.fromJson(
        tx()
          ..['attachments'] = [
            {'s3_key': 'k'},
          ],
      );
      expect(withAttachments.hasReceipt, isTrue);
      expect(Transaction.fromJson(tx()).hasReceipt, isFalse);
    });

    test('txn_no is read when present and null when not', () {
      expect(
        Transaction.fromJson(tx()..['txn_no'] = 'txn-00012').txnNo,
        'txn-00012',
      );
      // Rows from before the backfill migration, or a blank string.
      expect(Transaction.fromJson(tx()).txnNo, isNull);
      expect(Transaction.fromJson(tx()..['txn_no'] = '  ').txnNo, isNull);
    });

    test('the bank account reads as bank and last four', () {
      final t = Transaction.fromJson(
        tx()
          ..['bank_account'] = {
            'bank_account_id': 'ba1',
            'bank_name': 'HDFC',
            'account_number_masked': '••••••••1234',
            'ifsc_code': 'HDFC0000123',
            'is_active': true,
          },
      );
      expect(t.bankAccount!.label, 'HDFC ••1234');
      expect(t.bankAccount!.ifsc, 'HDFC0000123');
    });

    test('a bank account missing parts still says something sensible', () {
      BankAccountSummary? b(Map<String, dynamic> m) =>
          BankAccountSummary.fromJson({'bank_account_id': 'ba1', ...m});
      expect(b({'account_number_masked': '••••5678'})!.label, 'A/c ••5678');
      expect(b({'bank_name': 'SBI'})!.label, 'SBI');
      expect(b({})!.label, 'Bank account');
      // A short number is fully masked server-side — no digits to show.
      expect(
        b({'bank_name': 'SBI', 'account_number_masked': '•••'})!.label,
        'SBI',
      );
    });

    test('no bank account — cash, unlinked or withheld — is null', () {
      expect(Transaction.fromJson(tx()).bankAccount, isNull);
      expect(
        Transaction.fromJson(tx()..['bank_account'] = null).bankAccount,
        isNull,
      );
      expect(
        Transaction.fromJson(
          tx()..['bank_account'] = {'bank_name': 'X'},
        ).bankAccount,
        isNull,
      );
    });

    test('an on-account receipt is flagged', () {
      expect(
        Transaction.fromJson(
          tx(type: 'credit')..['is_on_account'] = true,
        ).onAccount,
        isTrue,
      );
      expect(Transaction.fromJson(tx()).onAccount, isFalse);
    });

    test('a plain expense is deleted by its expense_id', () {
      final t = Transaction.fromJson(tx(id: 'EXP-1'));
      expect(t.kind, TxKind.expense);
      expect(t.deletePath, '/expenses/EXP-1');
    });

    test(
      'a payment in the In list is deleted as a payment, not an expense',
      () {
        // enrichPayments copies payment_id into expense_id. Deleting through
        // /expenses with it would 404.
        final t = Transaction.fromJson(
          tx(id: 'PAY-abc', type: 'credit')..['payment_id'] = 'PAY-abc',
        );
        expect(t.kind, TxKind.payment);
        expect(t.id, 'PAY-abc');
        expect(t.deletePath, '/payments/PAY-abc');
      },
    );

    test('a line of a payment split across trips deletes every line', () {
      // `enrichPayments` spreads the whole PartyPayment, so the group rides
      // along. The sheet says "Delete whole split"; the request has to agree.
      final t = Transaction.fromJson(
        tx(id: 'PAY-abc', type: 'credit')
          ..['payment_id'] = 'PAY-abc'
          ..['split_group_id'] = 'SPLIT-PAY-xyz',
      );
      expect(t.kind, TxKind.payment);
      expect(t.splitGroup, SplitGroup.split);
      expect(t.deletePath, '/payments/PAY-abc?deleteAllSplits=true');
    });

    test('a split line deletes its whole group', () {
      final t = Transaction.fromJson(
        tx(id: 'EXP-2')..['split_group_id'] = 'SPL-9',
      );
      expect(t.kind, TxKind.splitLine);
      expect(t.splitGroupId, 'SPL-9');
      expect(t.deletePath, '/expenses/split/SPL-9');
    });

    test('ids are encoded into the path', () {
      expect(Transaction.fromJson(tx(id: 'a/b')).deletePath, '/expenses/a%2Fb');
    });

    test('reference and notes are read for the detail sheet', () {
      final t = Transaction.fromJson(
        tx()
          ..['ref_no'] = 'UTR123'
          ..['notes'] = 'Paid at Nagpur',
      );
      expect(t.refNo, 'UTR123');
      expect(t.notes, 'Paid at Nagpur');
      // Statement imports carry it as transaction_ref instead.
      expect(
        Transaction.fromJson(tx()..['transaction_ref'] = 'IMPS9').refNo,
        'IMPS9',
      );
    });

    test('the page envelope carries total and drops id-less rows', () {
      final p = TransactionPage.fromJson({
        'data': [tx(), tx(id: null)..remove('expense_id'), 'junk'],
        'total': 42,
        'page': 1,
      });
      expect(p.rows.length, 1);
      expect(p.total, 42);
      expect(p.hasMoreAfter(20), isTrue);
      expect(p.hasMoreAfter(42), isFalse);
    });
  });

  group('the generic report', () {
    Map<String, dynamic> envelope() => {
      'success': true,
      'report': {'key': 'truck_costs', 'label': 'Truck Costs'},
      'view': 'compare',
      'views': ['compare', 'detail'],
      'columns': [
        {
          'key': 'truck_no',
          'label': 'Truck',
          'type': 'text',
          'views': ['compare'],
        },
        {
          'key': 'total_cost',
          'label': 'Total Cost',
          'type': 'money',
          'views': ['compare'],
        },
        {
          'key': 'diesel_liters',
          'label': 'Diesel (L)',
          'type': 'number',
          'views': ['compare'],
        },
        {
          'key': 'date',
          'label': 'Date',
          'type': 'date',
          'views': ['detail'],
        },
      ],
      'rows': [
        {
          'truck_no': 'MH 12 AB 1234',
          'total_cost': '48200.00',
          'diesel_liters': 612.5,
        },
      ],
      'totals': {'total_cost': '48200.00'},
      'pagination': {'page': 1, 'limit': 20, 'total': 1, 'totalPages': 1},
    };

    test('decodes without knowing what the report is', () {
      final r = ReportResult.fromJson(envelope());
      expect(r.key, 'truck_costs');
      expect(r.label, 'Truck Costs');
      expect(r.columns.length, 4);
      expect(r.rows.length, 1);
    });

    test('shows only the columns belonging to the current view', () {
      final r = ReportResult.fromJson(envelope());
      expect(r.view, 'compare');
      expect(r.visibleColumns.map((c) => c.key), isNot(contains('date')));
      expect(r.visibleColumns.length, 3);
    });

    test('a column with no views declared belongs to every view', () {
      final e = envelope();
      (e['columns'] as List).add({
        'key': 'note',
        'label': 'Note',
        'type': 'text',
      });
      final r = ReportResult.fromJson(e);
      expect(r.visibleColumns.map((c) => c.key), contains('note'));
    });

    test('each type formats itself', () {
      final r = ReportResult.fromJson(envelope());
      final by = {for (final c in r.columns) c.key: c};
      expect(by['total_cost']!.format('48200.00'), '₹48,200');
      expect(by['diesel_liters']!.format(612.5), '612.50');
      expect(by['diesel_liters']!.format(612), '612');
      expect(by['truck_no']!.format('MH 12 AB 1234'), 'MH 12 AB 1234');
      expect(by['date']!.format('2026-08-20T00:00:00.000Z'), isNotEmpty);
    });

    test('a null cell renders as a dash, not as "null"', () {
      final r = ReportResult.fromJson(envelope());
      for (final c in r.columns) {
        expect(c.format(null), '—');
      }
    });

    test(
      'an unknown column type renders as text rather than being dropped',
      () {
        // A column the server adds is still worth showing.
        final col = ReportColumn.decode([
          {'key': 'x', 'label': 'X', 'type': 'sparkline'},
        ]).single;
        expect(col.type, ColumnType.text);
        expect(col.format('hello'), 'hello');
      },
    );

    test('columns with no key are skipped', () {
      expect(
        ReportColumn.decode([
          {'label': 'Nameless'},
        ]),
        isEmpty,
      );
      expect(ReportColumn.decode('nope'), isEmpty);
    });

    test('an empty report is empty rather than broken', () {
      final e = envelope()..['rows'] = [];
      final r = ReportResult.fromJson(e);
      expect(r.isEmpty, isTrue);
      expect(r.hasMore, isFalse);
    });

    test('the catalogue decodes and skips keyless entries', () {
      final metas = ReportMeta.decode([
        {
          'key': 'trip_pl',
          'label': 'Trip P&L',
          'views': ['summary'],
        },
        {'label': 'No key'},
      ]);
      expect(metas.length, 1);
      expect(metas.single.label, 'Trip P&L');
    });
  });
}
