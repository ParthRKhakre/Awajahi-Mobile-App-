import 'package:awajahi/core/router.dart';
import 'package:awajahi/features/auth/session.dart';
import 'package:awajahi/features/shell/app_shell.dart';
import 'package:flutter_test/flutter_test.dart';

/// Phase 5 — a hidden tab is not a closed branch.
///
/// Everything up to here hid a *control*: a tab absent from the bar, a button
/// not drawn, a card left out. None of that closes the route behind it.
/// `/money` still resolved for a driver who followed a link, and `/` still
/// resolved for an owner who had just switched into a company where they
/// drive — which is where this started.

SessionAccess staff(Permissions p) =>
    SessionAccess(permissions: p, isEntityLinked: false);

SessionAccess outside(Permissions p) =>
    SessionAccess(permissions: p, isEntityLinked: true);

final owner = staff(
  Permissions.fromJson({
    '*': ['*'],
  }),
);

/// The §2 grant. Trips and expenses, no dashboard, no invoices.
final driver = outside(
  Permissions.fromJson({
    'trips': ['read', 'update'],
    'expenses': ['read', 'create'],
    'documents': ['read', 'create', 'share'],
    'compliance': ['read'],
    'trucks': ['read'],
  }),
);

/// Trips and invoices, and nothing else at all.
final supplier = outside(
  Permissions.fromJson({
    'trips': ['read'],
    'invoices': ['read'],
  }),
);

void main() {
  group('tabFor', () {
    test('a branch owns its subtree', () {
      expect(tabFor('/trips')?.path, '/trips');
      expect(tabFor('/trips/abc')?.path, '/trips');
      expect(tabFor('/money/reports/party-ledger')?.path, '/money');
    });

    test('Home is matched exactly, never as a prefix', () {
      // Every path starts with '/'. Treating Home as a prefix would make it
      // the answer for the entire app.
      expect(tabFor('/')?.path, '/');
      expect(tabFor('/documents'), isNull);
      expect(tabFor('/compliance'), isNull);
      expect(tabFor('/challans'), isNull);
    });

    test('a sibling path is not a subtree', () {
      // '/moreish' starts with '/more'. It is not the More tab, and a
      // startsWith that forgot the slash would say it was.
      expect(tabFor('/moreish'), isNull);
      expect(tabFor('/more')?.path, '/more');
      expect(tabFor('/more/settings')?.path, '/more');
    });

    test('a route pushed over the shell belongs to no tab', () {
      // These are guarded by the widget wrapper instead, which can explain
      // itself rather than silently moving you.
      for (final loc in ['/documents/new', '/contacts', '/capture/expense']) {
        expect(tabFor(loc), isNull, reason: loc);
      }
    });
  });

  group('signedInRedirect', () {
    test('the doors all lead to the landing tab', () {
      for (final loc in ['/splash', '/login', '/otp', '/set-password']) {
        expect(signedInRedirect(owner, loc), '/', reason: loc);
        expect(signedInRedirect(driver, loc), '/trips', reason: loc);
      }
    });

    test('a role standing somewhere it can read is left alone', () {
      expect(signedInRedirect(owner, '/'), isNull);
      expect(signedInRedirect(owner, '/money/transactions'), isNull);
      expect(signedInRedirect(driver, '/trips/abc'), isNull);
    });

    test('the tenant switch case', () {
      // The live bug. switchTenant swaps the permission map and the switcher
      // pops its sheet, leaving the session on whatever screen it was on. An
      // owner in one company who switches into a company where they drive was
      // left on a Home they could no longer read, with no tab selected.
      expect(signedInRedirect(driver, '/'), '/trips');
    });

    test('a deep link into a hidden tab does not open it', () {
      expect(signedInRedirect(driver, '/money'), '/trips');
      expect(signedInRedirect(supplier, '/money'), '/trips');
      expect(signedInRedirect(supplier, '/'), '/trips');
    });

    test('the whole subtree moves, not just the branch root', () {
      // Gating the list and leaving the detail screen open is the same bug one
      // level down.
      expect(signedInRedirect(driver, '/money/reports'), '/trips');
      expect(signedInRedirect(supplier, '/money/transactions'), '/trips');
    });

    test('routes over the shell are left to their own guard', () {
      // Null here is correct, not a gap: _Guard renders DeniedState in place,
      // which says what happened. A redirect from a link someone sent you
      // looks like the app losing its place.
      expect(signedInRedirect(supplier, '/documents'), isNull);
      expect(signedInRedirect(supplier, '/compliance'), isNull);
    });

    test('never sends a role somewhere it cannot read', () {
      // The property. Every answer this function gives has to be a place the
      // role can actually open, or it is the original bug with a new number.
      for (final access in [owner, driver, supplier]) {
        for (final loc in ['/splash', '/', '/trips', '/money', '/more']) {
          final to = signedInRedirect(access, loc) ?? loc;
          final tab = tabFor(to);
          expect(
            tab == null || tab.visibleTo(access),
            isTrue,
            reason: 'from $loc it chose $to',
          );
        }
      }
    });
  });
}
