import 'package:awajahi/core/money/money.dart';
import 'package:awajahi/features/home/models/dashboard.dart';
import 'package:flutter_test/flutter_test.dart';

/// Home reads four endpoints whose money arrives in rupees — as a Number from
/// `dashboardService`, as a Decimal128-turned-String from the Invoice sums.
/// These tests pin the units, the nulls that are not zeroes, and the rule that
/// one dead section must not take the other three with it.

void main() {
  group('summary', () {
    test('decodes the counts', () {
      final s = DashboardSummary.fromJson({
        'fleet': {'total': 12, 'on_trip': 7, 'available': 5},
        'trips': {'active': 8, 'in_transit': 3, 'completed_this_month': 14},
        'parties': {'total': 22},
        'revenue': {'current_month_inr': 1842000, 'mom_growth_pct': 16.6},
      });
      expect(s.fleet.onTrip, 7);
      expect(s.fleet.total, 12);
      expect(s.trips.active, 8);
      expect(s.partyCount, 22);
      expect(s.momGrowthPct, 16.6);
    });

    test('revenue is rupees, not paise', () {
      // dashboardService rounds PartyPayment.amount to whole rupees and names
      // the key `_inr`. Reading it as paise would show ₹18,420 for ₹18,42,000.
      final s = DashboardSummary.fromJson({
        'revenue': {'current_month_inr': 1842000},
      });
      expect(s.revenueThisMonth, Money.fromRupees(1842000));
      expect(s.revenueThisMonth.format(), '₹18,42,000');
    });

    test('a null growth stays null — it is not zero', () {
      // The server sends null when last month was zero. "0%" would read as
      // "flat", which is a claim the data does not support.
      final s = DashboardSummary.fromJson({
        'revenue': {'current_month_inr': 500, 'mom_growth_pct': null},
      });
      expect(s.momGrowthPct, isNull);
    });

    test('a negative growth survives', () {
      final s = DashboardSummary.fromJson({
        'revenue': {'mom_growth_pct': -12.4},
      });
      expect(s.momGrowthPct, -12.4);
    });

    test('missing sections decode to zeroes rather than throwing', () {
      final s = DashboardSummary.fromJson({});
      expect(s.fleet.total, 0);
      expect(s.trips.active, 0);
      expect(s.revenueThisMonth, Money.zero);
      expect(s.momGrowthPct, isNull);
    });

    test('a lorry that is neither running nor free is still in the total', () {
      // on_trip + available does not have to equal total — one in the
      // workshop is neither, and the footnote must not imply otherwise.
      final s = DashboardSummary.fromJson({
        'fleet': {'total': 12, 'on_trip': 7, 'available': 4},
      });
      expect(s.fleet.other, 1);
    });

    test('a brand new account is recognised', () {
      final empty = DashboardSummary.fromJson({
        'fleet': {'total': 0},
        'trips': {'active': 0},
      });
      expect(empty.isNewAccount, isTrue);

      final running = DashboardSummary.fromJson({
        'fleet': {'total': 1},
        'trips': {'active': 0},
      });
      expect(running.isNewAccount, isFalse);
    });
  });

  group('receivables', () {
    Map<String, dynamic> recon({
      Object? total = 984000,
      Object? b0_30 = 708000,
      Object? b31_60 = 164000,
      Object? b61_90 = 78000,
      Object? b91 = 34000,
    }) => {
      'pending_receivable': total,
      'pending_payable': 999999, // must be ignored entirely
      'ageing': {
        'b0_30': b0_30,
        'b31_60': b31_60,
        'b61_90': b61_90,
        'b91_plus': b91,
      },
    };

    test('overdue is everything past thirty days', () {
      final r = Receivables.fromJson(recon());
      expect(r.overdue, Money.fromRupees(164000 + 78000 + 34000));
    });

    test('current is derived so the parts sum to the headline', () {
      // The ageing buckets only count invoices with a balance and a date, so
      // they can sum to less than pending_receivable. Taking current as
      // "everything not overdue" keeps the meter honest against the figure
      // printed directly above it.
      final r = Receivables.fromJson(recon(total: 1000000));
      expect(r.current.paise + r.overdue.paise, r.total.paise);
    });

    test('an unaged remainder lands in current, not nowhere', () {
      final r = Receivables.fromJson(
        recon(total: 500000, b0_30: 0, b31_60: 0, b61_90: 0, b91: 0),
      );
      expect(r.overdue, Money.zero);
      expect(r.current, Money.fromRupees(500000));
    });

    test('overdue larger than the total cannot make current negative', () {
      final r = Receivables.fromJson(
        recon(total: 100, b0_30: 0, b31_60: 900, b61_90: 0, b91: 0),
      );
      expect(r.current.paise, 0);
    });

    test('Decimal128 sums arriving as Strings decode as rupees', () {
      // Invoice.balance is Decimal128; $sum over it serialises to a String.
      final r = Receivables.fromJson({
        'pending_receivable': '984000.50',
        'ageing': {'b31_60': '164000.25'},
      });
      expect(r.total.format(), '₹9,84,000.50');
      expect(r.b31_60.format(), '₹1,64,000.25');
    });

    test('an empty ledger is empty', () {
      final r = Receivables.fromJson({'pending_receivable': 0});
      expect(r.isEmpty, isTrue);
      expect(r.overdue, Money.zero);
      expect(r.current, Money.zero);
    });
  });

  group('money strip', () {
    test('prefers cash_in over the double-counting money_in', () {
      // money_in adds accrued freight to the payments that settle it. cash_in
      // is what actually arrived.
      final m = MoneyStrip.fromJson({
        'money_in': 2000000,
        'cash_in': 1842000,
        'money_out': 1196500,
      });
      expect(m.moneyIn, Money.fromRupees(1842000));
      expect(m.net, Money.fromRupees(1842000 - 1196500));
    });

    test('falls back to money_in against a server without the fix', () {
      final m = MoneyStrip.fromJson({'money_in': 2000000, 'money_out': 500000});
      expect(m.moneyIn, Money.fromRupees(2000000));
    });

    test('a zero cash_in is still preferred over a non-zero money_in', () {
      // `?? ` on the value, not on presence — 0 is a real answer, and must not
      // fall through to the inflated figure.
      final m = MoneyStrip.fromJson({'money_in': 500000, 'cash_in': 0});
      expect(m.moneyIn, Money.zero);
    });

    test('net goes negative when you spent more than you took', () {
      final m = MoneyStrip.fromJson({'cash_in': 100, 'money_out': 400});
      expect(m.net.paise, lessThan(0));
      expect(m.net.format(), '−₹300');
    });
  });

  group('activity', () {
    Map<String, dynamic> act({
      String? action = 'PAID',
      String entity = 'INVOICE',
      String? summary = 'Invoice #INV-1 marked as paid',
      String actor = 'Ravi Kumar',
      String? at = '2026-08-25T09:00:00.000Z',
    }) => {
      'id': 'a1',
      'action': action,
      'entity': entity,
      'summary': summary,
      'actor_name': actor,
      'created_at': at,
    };

    test(
      'the uppercase actions the backend actually writes are recognised',
      () {
        // InvoiceService is the only writer today and it writes upper case.
        expect(
          ActivityItem.fromJson(act(action: 'PAID')).kind,
          ActivityKind.paid,
        );
        expect(
          ActivityItem.fromJson(act(action: 'CREATED')).kind,
          ActivityKind.created,
        );
        expect(
          ActivityItem.fromJson(act(action: 'VOIDED')).kind,
          ActivityKind.voided,
        );
        expect(
          ActivityItem.fromJson(act(action: 'APPROVED')).kind,
          ActivityKind.approved,
        );
        expect(
          ActivityItem.fromJson(act(action: 'DELETED')).kind,
          ActivityKind.deleted,
        );
      },
    );

    test('lower case works too, so a future writer is not a bug', () {
      expect(
        ActivityItem.fromJson(act(action: 'paid')).kind,
        ActivityKind.paid,
      );
      expect(
        ActivityItem.fromJson(act(action: 'create')).kind,
        ActivityKind.created,
      );
    });

    test('an unknown action still renders rather than being dropped', () {
      final a = ActivityItem.fromJson(act(action: 'REPOSSESSED'));
      expect(a.kind, ActivityKind.other);
      expect(a.summary, isNotEmpty);
    });

    test(
      'a row with no summary builds one rather than showing a blank line',
      () {
        final a = ActivityItem.fromJson(act(summary: null));
        expect(a.summary, 'Invoice paid');
      },
    );

    test('rows with nothing to say at all are dropped', () {
      final out = decodeActivity([
        act(),
        act(summary: '', action: null, entity: ''),
        'garbage',
        null,
      ]);
      expect(out.length, 1);
    });

    test('an unknown actor is not printed as "Unknown"', () {
      expect(ActivityItem.fromJson(act(actor: 'Unknown')).hasActor, isFalse);
      expect(ActivityItem.fromJson(act(actor: '')).hasActor, isFalse);
      expect(ActivityItem.fromJson(act(actor: 'Ravi Kumar')).hasActor, isTrue);
    });

    test('an unparseable timestamp is null, not an epoch date', () {
      expect(ActivityItem.fromJson(act(at: 'nonsense')).at, isNull);
      expect(ActivityItem.fromJson(act(at: null)).at, isNull);
    });

    test('a non-list payload yields nothing instead of throwing', () {
      expect(decodeActivity(null), isEmpty);
      expect(decodeActivity(<String, dynamic>{}), isEmpty);
    });
  });

  group('partial failure', () {
    test('three sections render when the fourth is missing', () {
      final d = HomeData.fromCache({
        'summary': {
          'fleet': {'total': 3},
        },
        'receivables': {'pending_receivable': 100},
        'money': null, // this endpoint was down
        'activity': [],
      });
      expect(d.summary, isNotNull);
      expect(d.receivables, isNotNull);
      expect(d.money, isNull);
      expect(d.isEmpty, isFalse);
    });

    test('a malformed section does not take the others down with it', () {
      final d = HomeData.fromCache({
        'summary': {
          'fleet': {'total': 3},
        },
        // A money value that is not money at all. Money.from throws on this
        // by design; the decode must contain the damage.
        'money': {
          'cash_in': <String, String>{'nope': 'x'},
        },
      });
      expect(d.summary, isNotNull);
      expect(d.money, isNull);
    });

    test('merge keeps the older value for a section that failed this time', () {
      final first = HomeData.fromCache({
        'summary': {
          'fleet': {'total': 9},
        },
        'money': {'cash_in': 500},
      });
      final second = HomeData.fromCache({
        'summary': {
          'fleet': {'total': 10},
        },
        'money': null, // failed on this pass
      });

      final merged = first.merge(second);
      expect(merged.summary!.fleet.total, 10, reason: 'newer wins');
      expect(merged.money, isNotNull, reason: 'stale beats vanishing');
      expect(merged.money!.moneyIn, Money.fromRupees(500));
    });

    test('an entirely empty bundle is empty', () {
      expect(HomeData.fromCache(null).isEmpty, isTrue);
      expect(const HomeData().isEmpty, isTrue);
    });
  });
}
