import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The version is written twice (README "things that have bitten"): the
/// `version:` in pubspec.yaml and `CrashReporter.appVersion` in main.dart.
/// 0.9.18 to 0.10.0 bumped only the first, so every crash report from those
/// builds said 0.9.17+21. This keeps the two together.
void main() {
  test('crash reports carry the version the APK was built as', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final main = File('lib/main.dart').readAsStringSync();
    final built = RegExp(
      r'^version:\s*(\S+)',
      multiLine: true,
    ).firstMatch(pubspec)?.group(1);
    final reported = RegExp(
      r"CrashReporter\.appVersion\s*=\s*'([^']+)'",
    ).firstMatch(main)?.group(1);
    expect(built, isNotNull);
    expect(reported, built);
  });
}
