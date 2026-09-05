/// F0-14 — every date in the product goes through here.
///
/// The business runs on IST and the backend resolves report periods in
/// `Asia/Kolkata`, but returns UTC instants. The web app calls
/// `new Date().toISOString()` for date fields, which dates a 01:30 IST
/// night-shift entry to the *previous* day (audit §4.10). That bug is not
/// getting ported.
///
/// The rule: no `toIso8601String()` on a date field anywhere else in this
/// codebase. Use [apiDate].
library;

/// IST is UTC+05:30 year round. India has had no DST since 1945, so a fixed
/// offset is correct rather than merely convenient.
const istOffset = Duration(hours: 5, minutes: 30);

/// The current instant as IST wall-clock time.
///
/// The returned value is flagged UTC so no further offset is ever applied to
/// it. Read its `year`/`month`/`day`/`hour` fields; do **not** read its
/// `millisecondsSinceEpoch`, which is deliberately shifted.
DateTime nowIst() => DateTime.now().toUtc().add(istOffset);

/// [instant] rendered as IST wall-clock. Same caveat as [nowIst].
DateTime toIst(DateTime instant) => instant.toUtc().add(istOffset);

/// Midnight IST at the start of [instant]'s day.
DateTime istStartOfDay(DateTime instant) {
  final d = toIst(instant);
  return DateTime.utc(d.year, d.month, d.day);
}

String _pad2(int n) => n.toString().padLeft(2, '0');

/// `yyyy-MM-dd` in IST. **The** formatter for any API date field.
String apiDate([DateTime? instant]) {
  final d = instant == null ? nowIst() : toIst(instant);
  return '${d.year}-${_pad2(d.month)}-${_pad2(d.day)}';
}

/// `yyyy-MM-dd` for today, IST.
String istToday() => apiDate();

const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

/// `24 Aug` this year, `24 Aug 2026` otherwise. Never `08/24/26`.
String shortDate(DateTime instant, {DateTime? now}) {
  final d = toIst(instant);
  final ref = now == null ? nowIst() : toIst(now);
  final base = '${d.day} ${_months[d.month - 1]}';
  return d.year == ref.year ? base : '$base ${d.year}';
}

/// `24 Aug 2026` — always with the year, for a detail row where the date is
/// the value rather than a timestamp.
String longDate(DateTime instant) {
  final d = toIst(instant);
  return '${d.day} ${_months[d.month - 1]} ${d.year}';
}

/// `04:08 pm` — 12-hour, lowercase meridiem, as the web app renders it.
String timeOfDay(DateTime instant) {
  final d = toIst(instant);
  final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
  return '${_pad2(h)}:${_pad2(d.minute)} ${d.hour < 12 ? 'am' : 'pm'}';
}

/// Activity-feed phrasing: `Just now`, `2 hours ago`, `Yesterday`, `19 Aug`.
///
/// Switches to an absolute date past a week — "23 days ago" is harder to act
/// on than "02 Aug".
String relative(DateTime instant, {DateTime? now}) {
  final ref = now ?? DateTime.now();
  final diff = ref.toUtc().difference(instant.toUtc());

  if (diff.isNegative) return 'Just now';
  if (diff.inMinutes < 1) return 'Just now';
  if (diff.inMinutes < 60) {
    final m = diff.inMinutes;
    return '$m minute${m == 1 ? '' : 's'} ago';
  }
  if (diff.inHours < 24) {
    final h = diff.inHours;
    return '$h hour${h == 1 ? '' : 's'} ago';
  }

  // Past a day, switch from elapsed time to IST calendar days, so "Yesterday"
  // means the previous calendar date rather than "somewhere between 24 and 48
  // hours ago". Under a day, elapsed time wins: something an hour old is more
  // usefully "1 hour ago" than "Yesterday", even when it crossed midnight.
  final days = istStartOfDay(ref).difference(istStartOfDay(instant)).inDays;
  if (days <= 0) return 'Today';
  if (days == 1) return 'Yesterday';
  if (days < 7) return '$days days ago';
  return shortDate(instant, now: ref);
}

/// [relative] wrapped for use mid-sentence — "Checked &lt;phrase&gt;".
///
/// Callers used to lowercase [relative] directly, which is right for
/// "6 days ago" and wrong for the absolute-date branch: it rendered
/// "Checked 17 aug". A month is a proper noun. So a date keeps its casing and
/// gains the preposition it needs, and only the relative phrases are folded.
String relativePhrase(DateTime instant, {DateTime? now}) {
  final phrase = relative(instant, now: now);
  final isAbsoluteDate = _months.any(phrase.contains);
  return isAbsoluteDate ? 'on $phrase' : phrase.toLowerCase();
}

/// Whole days from now until [expiry], IST calendar days.
/// Negative when already expired.
int daysUntil(DateTime expiry, {DateTime? now}) => istStartOfDay(
  expiry,
).difference(istStartOfDay(now ?? DateTime.now())).inDays;

/// The compliance vocabulary: expired / expiring within 30 days / valid.
///
/// This is the only place in the app that decides what counts as "expiring",
/// so the dashboard, the Home alert card and the push notification can never
/// disagree about a date.
enum ExpiryState { expired, soon, valid }

ExpiryState expiryState(DateTime expiry, {DateTime? now, int soonDays = 30}) {
  final d = daysUntil(expiry, now: now);
  if (d < 0) return ExpiryState.expired;
  if (d <= soonDays) return ExpiryState.soon;
  return ExpiryState.valid;
}

/// `Expired 11 Aug` · `In 4 days` · `28 Aug`
String expiryLabel(DateTime expiry, {DateTime? now}) {
  final d = daysUntil(expiry, now: now);
  if (d < 0) return 'Expired ${shortDate(expiry, now: now)}';
  if (d == 0) return 'Expires today';
  if (d == 1) return 'In 1 day';
  if (d <= 30) return 'In $d days';
  return shortDate(expiry, now: now);
}
