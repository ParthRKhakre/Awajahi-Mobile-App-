import 'package:awajahi/core/theme/app_theme.dart';
import 'package:awajahi/features/auth/screens/register_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('RegisterRules, as authSchemas.js and config/security.js say', () {
    test('password: ten characters, a capital and a number', () {
      expect(RegisterRules.password('short1A'), 'At least 10 characters');
      expect(RegisterRules.password('longenough1'), 'Needs a capital letter');
      expect(RegisterRules.password('LongEnoughNo'), 'Needs a number');
      expect(RegisterRules.password('Roadways2026'), isNull);
    });

    test('mobile: ten digits however typed', () {
      expect(RegisterRules.phone('+91 98765 43210'), isNull);
      expect(RegisterRules.phone('98765'), isNotNull);
    });

    test('email and names', () {
      expect(RegisterRules.email('owner@sharma.in'), isNull);
      expect(RegisterRules.email('owner@'), isNotNull);
      expect(RegisterRules.name('A'), isNotNull);
      expect(RegisterRules.name('Sharma Roadways'), isNull);
    });
  });

  testWidgets('a blank form says what each field needs', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: buildAppTheme(Brightness.dark),
          home: const RegisterScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Create account'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Create account'));
    await tester.pumpAndSettle();

    expect(find.text('At least 2 letters'), findsNWidgets(2));
    expect(find.text('Not a valid email address'), findsOneWidget);
    expect(find.text('A 10-digit mobile number'), findsOneWidget);
    expect(find.text('At least 10 characters'), findsOneWidget);
  });
}
