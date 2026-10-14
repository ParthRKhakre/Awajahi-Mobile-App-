import 'package:awajahi/core/time/ist.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  _relativePhraseSuite();

  group('the night-shift bug does not get ported', () {
    // 23 Aug 20:30 UTC is 24 Aug 02:00 IST. A driver logging a diesel bill at
    // 2am is logging it on the 24th. The web app calls toISOString() here and
    // files it under the 23rd (audit §4.10).
    final nightShift = DateTime.utc(2026, 8, 23, 20, 30);

    test('apiDate uses the IST calendar day', () {
      expect(apiDate(nightShift), '2026-08-24');
    });

    test('and the naive version is demonstrably wrong', () {
      expect(nightShift.toIso8601String().substring(0, 10), '2026-08-23');
      expect(
        apiDate(nightShift),
        isNot(nightShift.toIso8601String().substring(0, 10)),
      );
    });

    test('just before the boundary still belongs to the previous day', () {
      // 23 Aug 18:29 UTC is 23 Aug 23:59 IST.
      expect(apiDate(DateTime.utc(2026, 8, 23, 18, 29)), '2026-08-23');
      // 23 Aug 18:30 UTC is 24 Aug 00:00 IST.
      expect(apiDate(DateTime.utc(2026, 8, 23, 18, 30)), '2026-08-24');
    });

    test('pads month and day', () {
      expect(apiDate(DateTime.utc(2026, 1, 5, 12)), '2026-01-05');
    });
  });

  group('display formats are Indian', () {
    final now = DateTime.utc(2026, 8, 24, 6, 0); // 24 Aug 11:30 IST

    test('short date drops the year within the current year', () {
      expect(shortDate(DateTime.utc(2026, 8, 24, 6), now: now), '24 Aug');
      expect(shortDate(DateTime.utc(2025, 8, 24, 6), now: now), '24 Aug 2025');
    });

    test('never US format', () {
      final s = shortDate(DateTime.utc(2026, 8, 24, 6), now: now);
      expect(s, isNot(contains('/')));
      expect(s, isNot(startsWith('08')));
    });

    test('long date always carries the year', () {
      expect(longDate(DateTime.utc(2026, 8, 24, 6)), '24 Aug 2026');
    });

    test('time is 12-hour with a lowercase meridiem', () {
      // 10:38 UTC is 16:08 IST.
      expect(timeOfDay(DateTime.utc(2026, 8, 24, 10, 38)), '04:08 pm');
      // 04:00 UTC is 09:30 IST.
      expect(timeOfDay(DateTime.utc(2026, 8, 24, 4, 0)), '09:30 am');
      // 18:30 UTC is midnight IST.
      expect(timeOfDay(DateTime.utc(2026, 8, 23, 18, 30)), '12:00 am');
    });
  });

  group('relative time', () {
    final now = DateTime.utc(2026, 8, 24, 6, 0);

    test('the activity-feed vocabulary', () {
      expect(relative(now, now: now), 'Just now');
      expect(
        relative(now.subtract(const Duration(minutes: 2)), now: now),
        '2 minutes ago',
      );
      expect(
        relative(now.subtract(const Duration(hours: 4)), now: now),
        '4 hours ago',
      );
    });

    test('under a day, elapsed time wins even across midnight', () {
      // 23:30 IST on the 23rd, viewed at 00:30 IST on the 24th. Calendar-wise
      // that is "yesterday", but an hour-old entry is more usefully described
      // by how long ago it was.
      final late = DateTime.utc(2026, 8, 23, 18, 0);
      final justAfter = DateTime.utc(2026, 8, 23, 19, 0);
      expect(relative(late, now: justAfter), '1 hour ago');
    });

    test('past a day, "Yesterday" means the previous IST calendar date', () {
      // 25 hours apart, and two different IST dates.
      expect(
        relative(
          DateTime.utc(2026, 8, 23, 5),
          now: DateTime.utc(2026, 8, 24, 6),
        ),
        'Yesterday',
      );
    });

    test('switches to an absolute date past a week', () {
      expect(
        relative(now.subtract(const Duration(days: 9)), now: now),
        '15 Aug',
      );
    });
  });

  group('expiry vocabulary', () {
    // Board 22. One helper decides what "expiring" means, so the compliance
    // dashboard, the Home alert and the push notification can never disagree.
    final now = DateTime.utc(2026, 8, 24, 6);

    test('expired, soon and valid', () {
      expect(
        expiryState(DateTime.utc(2026, 8, 11), now: now),
        ExpiryState.expired,
      );
      expect(
        expiryState(DateTime.utc(2026, 8, 28), now: now),
        ExpiryState.soon,
      );
      expect(expiryState(DateTime.utc(2026, 9, 6), now: now), ExpiryState.soon);
      expect(
        expiryState(DateTime.utc(2026, 12, 12), now: now),
        ExpiryState.valid,
      );
    });

    test('the 30-day boundary is inclusive', () {
      expect(daysUntil(DateTime.utc(2026, 9, 23), now: now), 30);
      expect(
        expiryState(DateTime.utc(2026, 9, 23), now: now),
        ExpiryState.soon,
      );
      expect(
        expiryState(DateTime.utc(2026, 9, 24), now: now),
        ExpiryState.valid,
      );
    });

    test('labels match the design', () {
      expect(
        expiryLabel(DateTime.utc(2026, 8, 11), now: now),
        'Expired 11 Aug',
      );
      expect(expiryLabel(DateTime.utc(2026, 8, 28), now: now), 'In 4 days');
      expect(expiryLabel(DateTime.utc(2026, 8, 25), now: now), 'In 1 day');
      expect(expiryLabel(DateTime.utc(2026, 8, 24), now: now), 'Expires today');
      expect(expiryLabel(DateTime.utc(2026, 12, 12), now: now), '12 Dec');
    });
  });
}

/// Regression cover for "Checked 17 aug" — the preview harness caught a
/// lowercased month name on the challan sync screen. Five call sites were
/// lowercasing relative() blindly, which is right for "6 days ago" and wrong
/// for the absolute-date branch.
void _relativePhraseSuite() {
  group('relativePhrase is safe mid-sentence', () {
    final now = DateTime.utc(2026, 8, 24, 6);

    test('relative phrases fold to lowercase', () {
      expect(relativePhrase(now, now: now), 'just now');
      expect(
        relativePhrase(now.subtract(const Duration(hours: 4)), now: now),
        '4 hours ago',
      );
      expect(
        relativePhrase(DateTime.utc(2026, 8, 23, 5), now: now),
        'yesterday',
      );
    });

    test('an absolute date keeps its casing and gains a preposition', () {
      // "Checked 17 aug" was the bug. A month is a proper noun.
      final out = relativePhrase(
        now.subtract(const Duration(days: 9)),
        now: now,
      );
      expect(out, 'on 15 Aug');
      expect(out, isNot(contains('aug')));
    });

    test('every branch reads correctly after "Checked "', () {
      for (final d in [0, 2, 26, 100, 240]) {
        final phrase = relativePhrase(
          now.subtract(Duration(hours: d)),
          now: now,
        );
        expect(phrase.trim(), isNotEmpty);
        // No branch may start with a capital, unless it is the "on <Date>"
        // form, which starts with a lowercase "on".
        expect(phrase[0], equals(phrase[0].toLowerCase()), reason: phrase);
      }
    });
  });
}
