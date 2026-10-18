import 'package:awajahi/core/money/money.dart';
import 'package:awajahi/core/theme/app_theme.dart';
import 'package:awajahi/features/auth/auth_controller.dart';
import 'package:awajahi/features/auth/session.dart';
import 'package:awajahi/features/tools/emi.dart';
import 'package:awajahi/features/tools/emi_screen.dart';
import 'package:awajahi/features/tools/tools_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// F-156 — the EMI maths against known answers, and saving.

const reducing = LoanQuote(amount: 1000000, rate: 10, months: 60);
const flat = LoanQuote(
  amount: 1000000,
  rate: 9,
  months: 60,
  rateType: RateType.flat,
  lender: 'Shriram',
);

class FakeTools implements ToolsRepository {
  final saved = <Object>[];

  @override
  Future<void> saveLoan(
    Map<String, Object?> body, {
    required String idempotencyKey,
  }) async => saved.add(body);

  @override
  Future<void> saveComparison(
    List<Map<String, Object?>> quotes, {
    required String idempotencyKey,
  }) async => saved.add(quotes);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('reducing: ₹10 lakh at 10% for 5 years', () {
    final r = reducing.result!;
    expect(r.emi, Money.fromPaise(2124704));
    // As the web: the unrounded EMI × 60, then rounded.
    expect(r.totalPayable, Money.fromPaise(127482268));
    expect(r.totalInterest, Money.fromPaise(27482268));
    expect(r.reducingEquivalent, isNull);
  });

  test('flat: 9% on the whole amount, and what it really is', () {
    final r = flat.result!;
    // 10L + 10L × 9% × 5 = 14.5L over 60 months.
    expect(r.emi, Money.fromPaise(2416667));
    final eq = r.reducingEquivalent!;
    expect(eq, greaterThan(15.5));
    expect(eq, lessThan(16.5));
    // The equivalent really gives the same EMI.
    expect(reducingEmi(1000000, eq, 60), closeTo(24166.67, 3));
  });

  test('a zero rate is the amount split evenly', () {
    expect(reducingEmi(120000, 0, 12), 10000);
  });

  test('the schedule pays the loan off exactly', () {
    final years = reducing.byYear;
    expect(years, hasLength(5));
    expect(years.last.balance, Money.zero);
    final principal = Money.sum(years.map((y) => y.principal));
    expect((principal.paise - 100000000).abs(), lessThan(100));
    expect(years.first.interest > years.last.interest, isTrue);
  });

  test('the body the web saves, and reading it back', () {
    final b = flat.body(name: 'Tata 4825');
    expect(b['rate_type'], 'flat');
    expect(b['loan_amount'], 1000000);
    expect(b['tenure_months'], 60);
    expect(b['emi'], 24166.67);
    expect(b['reducing_equivalent_pct'], isNotNull);

    final rows = SavedLoan.decodeAll([
      {
        'is_comparison': true,
        'comparison_id': 'cmp_1',
        'quotes': [
          {
            ...b,
            'calculation_id': 'calc_1',
            'loan_amount': {r'$numberDecimal': '1000000'},
          },
          {...reducing.body(), 'calculation_id': 'calc_2'},
        ],
      },
      {
        ...reducing.body(name: 'Bank'),
        'calculation_id': 'calc_3',
        'is_comparison': false,
      },
    ]);
    expect(rows.first.isComparison, isTrue);
    expect(rows.first.quotes.first.quote.amount, 1000000);
    expect(rows.first.quotes.first.quote.rateType, RateType.flat);
    expect(rows.last.name, 'Bank');
  });

  testWidgets('two quotes: the cheaper is flagged and they save together', (
    tester,
  ) async {
    final tools = FakeTools();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          toolsRepositoryProvider.overrideWithValue(tools),
          accessProvider.overrideWithValue(
            SessionAccess(
              permissions: Permissions.fromJson({
                '*': ['*'],
              }),
              isEntityLinked: false,
            ),
          ),
        ],
        child: MaterialApp(
          theme: buildAppTheme(Brightness.dark),
          home: const EmiScreen(initial: [reducing, flat]),
        ),
      ),
    );
    await tester.pumpAndSettle();
    // Reducing at 10% beats 9% flat; its chip carries the star.
    expect(find.byIcon(Icons.star), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('cheapest'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Side by side'), findsOneWidget);
    expect(find.text('cheapest'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('Save the comparison'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Save the comparison'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Tata 4825');
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();
    final quotes = tools.saved.single as List;
    expect(quotes, hasLength(2));
    expect((quotes.first as Map)['name'], 'Tata 4825');
  });

  test('only a write grant may save', () {
    SessionAccess a(Map<String, Object?> g) => SessionAccess(
      permissions: Permissions.fromJson(g),
      isEntityLinked: false,
    );
    expect(
      canSaveLoans(
        a({
          'tools': ['read'],
        }),
      ),
      isFalse,
    );
    expect(
      canSaveLoans(
        a({
          '*': ['*'],
        }),
      ),
      isTrue,
    );
  });
}
