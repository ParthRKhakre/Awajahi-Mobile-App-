/// F0-18 — when to look again.
///
/// Every feature controller loads once, from `build()`, and a controller
/// inside the tab shell is never rebuilt: `StatefulShellRoute.indexedStack`
/// keeps all four branches alive, so switching tabs does not re-run it. The
/// result was an app that fetched once per launch and then went quiet — a
/// trip advanced on the web, or an expense the outbox finally sent, would sit
/// invisible until the user thought to pull down.
///
/// The cache TTLs in [AppDatabase] were written for exactly this and nothing
/// consulted them after the first load. This is the thing that does.
///
/// Two kinds of signal, because they deserve different answers:
///
///  * **[ping]** — something happened that *might* mean new server state.
///    Coming back to the foreground is the case that matters: the phone was
///    in a pocket for six hours, or for six seconds. Refetching after six
///    seconds is a waste of a fleet owner's data, so this is gated on the
///    feature's own TTL.
///  * **[pingAfterWrite]** — the outbox sent something. That is not a guess:
///    the server state changed, this app changed it, and every TTL is now
///    wrong. Refresh regardless of age.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

class RevalidateSignal {
  const RevalidateSignal({required this.tick, required this.afterWrite});

  /// Increments on every signal, so listeners fire even when [afterWrite]
  /// has not changed.
  final int tick;

  /// True when a queued write reached the server, which makes cached reads
  /// known-stale rather than merely possibly-stale.
  final bool afterWrite;
}

class Revalidate extends Notifier<RevalidateSignal> {
  @override
  RevalidateSignal build() =>
      const RevalidateSignal(tick: 0, afterWrite: false);

  /// Server state may have moved. Listeners decide, using their own TTL.
  void ping() =>
      state = RevalidateSignal(tick: state.tick + 1, afterWrite: false);

  /// A queued write landed. Listeners refresh regardless of age.
  void pingAfterWrite() =>
      state = RevalidateSignal(tick: state.tick + 1, afterWrite: true);
}

final revalidateProvider = NotifierProvider<Revalidate, RevalidateSignal>(
  Revalidate.new,
);

/// True when [fetchedAt] is old enough to be worth refetching.
///
/// Null means nothing has ever loaded, which is always worth a try.
bool isStale(DateTime? fetchedAt, Duration ttl) {
  if (fetchedAt == null) return true;
  return DateTime.now().toUtc().difference(fetchedAt.toUtc()) > ttl;
}

/// Wires a controller to the signal.
///
/// Call from `build()`. [refresh] is only invoked in the background sense —
/// whatever is on screen stays on screen while the request runs, because a
/// spinner appearing over good data because the user unlocked their phone is
/// worse than data a few seconds old.
void listenForRevalidate(
  Ref ref, {
  required Duration ttl,
  required DateTime? Function() fetchedAt,
  required void Function() refresh,
}) {
  ref.listen(revalidateProvider, (previous, next) {
    if (previous?.tick == next.tick) return;
    if (next.afterWrite || isStale(fetchedAt(), ttl)) refresh();
  });
}
