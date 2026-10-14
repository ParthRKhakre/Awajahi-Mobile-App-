import 'package:awajahi/core/net/retry_token.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('RetryToken', () {
    final t0 = DateTime.utc(2026, 10, 14, 9);
    final t1 = DateTime.utc(2026, 10, 14, 9, 5);

    test('a re-tap with the same inputs reuses the key and the date', () {
      final token = RetryToken();
      final a = token.attempt('BA-1|BA-2|500000|bank|', now: t0);
      final b = token.attempt('BA-1|BA-2|500000|bank|', now: t1);
      expect(b.key, a.key);
      expect(b.at, t0);
    });

    test('changing an input starts a new attempt', () {
      final token = RetryToken();
      final a = token.attempt('BA-1|BA-2|500000|bank|', now: t0);
      final b = token.attempt('BA-1|BA-2|600000|bank|', now: t1);
      expect(b.key, isNot(a.key));
      expect(b.at, t1);
    });

    test('after clear the same inputs are a new attempt', () {
      final token = RetryToken();
      final a = token.attempt('x', now: t0);
      token.clear();
      final b = token.attempt('x', now: t1);
      expect(b.key, isNot(a.key));
    });

    test('the key matches the server format', () {
      final key = RetryToken().attempt('x').key;
      expect(RegExp(r'^[a-zA-Z0-9_-]{16,64}$').hasMatch(key), isTrue);
    });
  });
}
