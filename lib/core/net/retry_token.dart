import 'api_client.dart';

/// One idempotency key per thing the user means to send, held by a screen
/// across taps of its Save button.
///
/// Contra and party-to-driver go straight to the wire rather than through the
/// outbox. When one times out the server may have booked it, and the user's
/// natural move is to tap Save again. If that second tap carries the same key
/// and the same body, the server's idempotency middleware replays the first
/// answer instead of booking the pair twice.
///
/// "The same body" includes the date, which callers otherwise stamp with
/// `DateTime.now()` on every tap — so the token pins that too. Change any input
/// and it is a different entry: a fresh key and a fresh date, because reusing a
/// key with a different body is a 422 from the server.
class RetryToken {
  String? _signature;
  String? _key;
  DateTime? _at;

  /// The key and date for an attempt whose inputs are summarised by
  /// [signature]. Same signature as the last unfinished attempt → same key and
  /// date; anything else starts a new one.
  ({String key, DateTime at}) attempt(String signature, {DateTime? now}) {
    if (_key == null || _signature != signature) {
      _signature = signature;
      _key = ApiClient.newIdempotencyKey();
      _at = now ?? DateTime.now();
    }
    return (key: _key!, at: _at!);
  }

  /// The attempt landed (or definitely did not): the next one is new.
  void clear() {
    _signature = null;
    _key = null;
    _at = null;
  }
}
