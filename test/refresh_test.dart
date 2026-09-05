import 'package:awajahi/core/db/database.dart';
import 'package:awajahi/core/refresh.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// When the app looks again.
///
/// Every feature controller loads from build(), and a controller inside the
/// tab shell is never rebuilt — so without a signal the app fetched once per
/// launch and then went quiet.
void main() {
  group('staleness', () {
    test('never loaded is always worth a try', () {
      expect(isStale(null, AppDatabase.listTtl), isTrue);
    });

    test('just loaded is not', () {
      expect(isStale(DateTime.now().toUtc(), AppDatabase.listTtl), isFalse);
    });

    test('past the TTL is', () {
      final old = DateTime.now().toUtc().subtract(
        AppDatabase.listTtl + const Duration(minutes: 1),
      );
      expect(isStale(old, AppDatabase.listTtl), isTrue);
    });

    test('a local timestamp is compared in UTC, not by wall clock', () {
      // fetchedAt is written as UTC; a naive comparison against a local
      // DateTime would be wrong by the offset — five and a half hours here,
      // which is longer than every TTL in the app.
      expect(isStale(DateTime.now(), AppDatabase.listTtl), isFalse);
    });
  });

  group('signal', () {
    ProviderContainer container() {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      return c;
    }

    test('starts quiet', () {
      final signal = container().read(revalidateProvider);
      expect(signal.tick, 0);
      expect(signal.afterWrite, isFalse);
    });

    test('every ping is a distinct tick, so listeners always fire', () {
      final c = container();
      c.read(revalidateProvider.notifier).ping();
      final first = c.read(revalidateProvider).tick;
      c.read(revalidateProvider.notifier).ping();
      expect(c.read(revalidateProvider).tick, first + 1);
    });

    test('a resume ping is not marked as following a write', () {
      final c = container();
      c.read(revalidateProvider.notifier).ping();
      expect(c.read(revalidateProvider).afterWrite, isFalse);
    });

    test('a landed write is marked, so listeners ignore their TTL', () {
      final c = container();
      c.read(revalidateProvider.notifier).pingAfterWrite();
      expect(c.read(revalidateProvider).afterWrite, isTrue);
    });

    test('a later resume clears the write flag', () {
      // Otherwise one queued expense would force every feature to refetch on
      // every resume for the rest of the session.
      final c = container();
      c.read(revalidateProvider.notifier).pingAfterWrite();
      c.read(revalidateProvider.notifier).ping();
      expect(c.read(revalidateProvider).afterWrite, isFalse);
    });
  });

  group('what a listener decides', () {
    bool wouldRefresh(RevalidateSignal s, DateTime? fetchedAt, Duration ttl) =>
        s.afterWrite || isStale(fetchedAt, ttl);

    test('fresh data is left alone on a resume', () {
      expect(
        wouldRefresh(
          const RevalidateSignal(tick: 1, afterWrite: false),
          DateTime.now().toUtc(),
          AppDatabase.listTtl,
        ),
        isFalse,
      );
    });

    test('fresh data is refetched anyway once a write has landed', () {
      // The app changed the server state itself, so age says nothing.
      expect(
        wouldRefresh(
          const RevalidateSignal(tick: 1, afterWrite: true),
          DateTime.now().toUtc(),
          AppDatabase.listTtl,
        ),
        isTrue,
      );
    });

    test('the dashboard gives up sooner than a list', () {
      final fiveAgo = DateTime.now().toUtc().subtract(
        const Duration(minutes: 6),
      );
      expect(isStale(fiveAgo, AppDatabase.dashboardTtl), isTrue);
      expect(isStale(fiveAgo, AppDatabase.listTtl), isFalse);
    });
  });
}
