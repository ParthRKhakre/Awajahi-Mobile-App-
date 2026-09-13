import 'package:awajahi/core/money/money.dart';
import 'package:awajahi/features/auth/session.dart';
import 'package:awajahi/features/contacts/models/contact.dart';
import 'package:flutter_test/flutter_test.dart';

/// The four lists look alike and their balances do not mean the same thing.
/// `Party.balance` is what the customer still owes us; `Driver.current_balance`
/// is commented on its own model as "Positive = we owe, Negative = driver
/// owes". Getting that backwards would tell an owner to chase money they
/// actually owe.

void main() {
  group('balance direction', () {
    test('a positive customer balance means they owe us', () {
      final c = Contact.fromJson({
        'party_id': 'p1',
        'name': 'Sharma',
        'balance': 32500,
      }, ContactKind.customers);
      expect(c.balanceReading!.label, 'Owes you');
      expect(c.balanceReading!.weOwe, isFalse);
    });

    test('a positive driver balance means we owe them', () {
      final d = Contact.fromJson({
        'driver_id': 'd1',
        'name': 'Ravi',
        'current_balance': '5000.00',
      }, ContactKind.drivers);
      expect(d.balanceReading!.label, 'You owe');
      expect(d.balanceReading!.weOwe, isTrue);
    });

    test('a negative driver balance flips the label, not just the colour', () {
      // The driver is carrying an advance they have not worked off.
      final d = Contact.fromJson({
        'driver_id': 'd1',
        'name': 'Ravi',
        'current_balance': '-2000.00',
      }, ContactKind.drivers);
      expect(d.balanceReading!.label, 'Owes you');
      expect(d.balanceReading!.weOwe, isFalse);
    });

    test('a negative customer balance means we owe them — an overpayment', () {
      final c = Contact.fromJson({
        'party_id': 'p1',
        'name': 'Sharma',
        'balance': -1500,
      }, ContactKind.customers);
      expect(c.balanceReading!.label, 'You owe');
    });

    test('a supplier reads like a driver, not like a customer', () {
      final s = Contact.fromJson({
        'supplier_id': 's1',
        'name': 'Verma',
        'balance': 50000,
      }, ContactKind.suppliers);
      expect(s.balanceReading!.label, 'You owe');
    });

    test('zero is settled, not an empty state', () {
      final c = Contact.fromJson({
        'party_id': 'p1',
        'name': 'Sharma',
        'balance': 0,
      }, ContactKind.customers);
      expect(c.balanceReading!.label, 'Settled');
      expect(c.hasBalance, isFalse);
    });

    test('a lorry has no balance at all', () {
      final l = Contact.fromJson({
        'truck_no': 'MH 12 AB 1234',
      }, ContactKind.lorries);
      expect(l.balanceReading, isNull);
    });

    test(
      'the figure is always shown unsigned — the label carries direction',
      () {
        final d = Contact.fromJson({
          'driver_id': 'd1',
          'name': 'Ravi',
          'current_balance': '-2000.00',
        }, ContactKind.drivers);
        expect(d.balanceMagnitude, Money.fromRupees(2000));
        expect(d.balanceMagnitude.format(), '₹2,000');
      },
    );
  });

  group('decode', () {
    test('a driver balance is Decimal128, unlike the other three', () {
      final d = Contact.fromJson({
        'driver_id': 'd1',
        'name': 'Ravi',
        'current_balance': '5000.50',
      }, ContactKind.drivers);
      expect(d.balance!.format(), '₹5,000.50');
    });

    test('an inactive driver is flagged', () {
      Contact make(String? status) => Contact.fromJson({
        'driver_id': 'd1',
        'name': 'Ravi',
        'status': status,
      }, ContactKind.drivers);
      expect(make('active').inactive, isFalse);
      expect(make('blacklisted').inactive, isTrue);
      expect(make('inactive').inactive, isTrue);
    });

    test('a blacklisted lorry is flagged from its nested data', () {
      final l = Contact.fromJson({
        'truck_no': 'CG 04 EF 9012',
        'model': 'Tata 3118',
        'ownership': 'Self',
        'data': {'blacklist_status': true},
      }, ContactKind.lorries);
      expect(l.inactive, isTrue);
      expect(l.subtitle, 'Tata 3118  ·  Self');
    });

    test('a customer shows its trip count, singular where it should be', () {
      Contact make(int n) => Contact.fromJson({
        'party_id': 'p1',
        'name': 'X',
        'trip_count': n,
      }, ContactKind.customers);
      expect(make(1).subtitle, '1 trip');
      expect(make(12).subtitle, '12 trips');
    });

    test('rows with no id or no name are dropped', () {
      final rows = Contact.decode([
        {'party_id': 'p1', 'name': 'Sharma', 'balance': 0},
        {'party_id': 'p2', 'name': '   '},
        {'name': 'No id'},
        'garbage',
      ], ContactKind.customers);
      expect(rows.length, 1);
    });

    test('a non-list payload yields nothing rather than throwing', () {
      expect(Contact.decode(null, ContactKind.customers), isEmpty);
      expect(Contact.decode('nope', ContactKind.drivers), isEmpty);
    });
  });

  group('ordering', () {
    test('the biggest balance first, whichever way it points', () {
      final rows = Contact.decode([
        {'party_id': 'a', 'name': 'Alpha', 'balance': 1000},
        {'party_id': 'b', 'name': 'Bravo', 'balance': -9000},
        {'party_id': 'c', 'name': 'Charlie', 'balance': 5000},
      ], ContactKind.customers);
      // An overpayment of 9,000 is as worth seeing as a debt of 9,000.
      expect(rows.map((r) => r.name).toList(), ['Bravo', 'Charlie', 'Alpha']);
    });

    test('equal balances fall back to the name', () {
      final rows = Contact.decode([
        {'party_id': 'b', 'name': 'Bravo', 'balance': 0},
        {'party_id': 'a', 'name': 'Alpha', 'balance': 0},
      ], ContactKind.customers);
      expect(rows.map((r) => r.name).toList(), ['Alpha', 'Bravo']);
    });

    test('lorries sort alphabetically — a fleet list has no urgency', () {
      final rows = Contact.decode([
        {'truck_no': 'MH 12 AB 1234'},
        {'truck_no': 'CG 04 EF 9012'},
      ], ContactKind.lorries);
      expect(rows.first.name, 'CG 04 EF 9012');
    });
  });

  group('kinds', () {
    test('each knows its endpoint and which way its balance points', () {
      expect(ContactKind.customers.path, '/parties');
      expect(ContactKind.customers.balanceMeaning, BalanceMeaning.owedToUs);
      expect(ContactKind.suppliers.balanceMeaning, BalanceMeaning.owedByUs);
      expect(ContactKind.drivers.balanceMeaning, BalanceMeaning.owedByUs);
      expect(ContactKind.lorries.balanceMeaning, BalanceMeaning.none);
    });
  });

  group('deep link', () {
    test('every kind round-trips through its key', () {
      for (final k in ContactKind.values) {
        expect(ContactKind.fromKey(k.key), k, reason: k.key);
      }
    });

    test('an unknown or missing kind falls back rather than throwing', () {
      // Home links here with ?kind=lorries. A stale or hand-edited link must
      // land somewhere real instead of crashing the screen.
      expect(ContactKind.fromKey(null), ContactKind.customers);
      expect(ContactKind.fromKey(''), ContactKind.customers);
      expect(ContactKind.fromKey('trucks'), ContactKind.customers);
    });
  });

  /// Phase 6. One screen, four resources — and the screen was gated on
  /// `parties` alone, so a role that could read customers was handed drivers,
  /// suppliers and the lorry list with them.
  group('each list is its own resource', () {
    test('the four kinds map to the four resources', () {
      expect(ContactKind.customers.resource, Res.parties);
      expect(ContactKind.suppliers.resource, Res.suppliers);
      expect(ContactKind.drivers.resource, Res.drivers);
      expect(ContactKind.lorries.resource, Res.trucks);
    });

    test('every kind names a resource the backend knows', () {
      // Same protection the tab bar has: a typo here is a chip that silently
      // never appears for anyone, because the permission map has no such key.
      for (final k in ContactKind.values) {
        expect(Res.all, contains(k.resource), reason: k.label);
      }
    });

    test('no two kinds share a resource', () {
      // If two did, gating one would gate the other, and the screen would be
      // back to answering one question for two lists.
      final resources = ContactKind.values.map((k) => k.resource).toList();
      expect(resources.toSet(), hasLength(resources.length));
    });

    test('the endpoint and the resource agree', () {
      // `/parties` is gated on `parties` server-side, `/trucks` on `trucks`,
      // and so on. This pins the app asking the same question the server
      // answers, rather than a resource that merely sounds right.
      for (final k in ContactKind.values) {
        expect(
          k.path,
          '/${k.resource}',
          reason: '${k.label} fetches ${k.path} but is gated on ${k.resource}',
        );
      }
    });
  });
}
