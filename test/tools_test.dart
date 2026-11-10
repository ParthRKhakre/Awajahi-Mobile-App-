import 'package:awajahi/core/flags.dart';
import 'package:awajahi/core/money/money.dart';
import 'package:awajahi/core/net/api_client.dart';
import 'package:awajahi/core/theme/app_theme.dart';
import 'package:awajahi/features/tools/tools_repository.dart';
import 'package:awajahi/features/tools/tools_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// F-155 — tolls and fuel prices, against toolsService.

class FakeApi implements ApiClient {
  FakeApi(this.fuel);

  /// What fuel-prices answers, by place.
  final Map<String, Map<String, Object?>> fuel;
  final asked = <Map<String, dynamic>?>[];

  @override
  Future<T> get<T>(String path, {Map<String, dynamic>? query}) async {
    asked.add({'path': path, ...?query});
    if (path == '/tools/calculate-toll') {
      return {
            'success': true,
            'data': {
              'total_cost': 2840,
              'fuel_cost': 99999,
              'distance_km': 290,
              'duration': '402 mins',
              'plazas': ['Bori', 'Kondhali'],
            },
          }
          as T;
    }
    final place = query?[query['type']] as String;
    return {
          'success': true,
          'data':
              fuel[place] ??
              {'source': 'fallback', 'diesel': 91.2, 'petrol': 99.9, 'cng': 80},
        }
        as T;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  // These screens are switched off for release (F-164); the tests cover
  // them for the day they come back.
  setUp(() => Flags.fuelPrices = true);
  tearDown(() => Flags.fuelPrices = false);

  test('a toll quote: minutes as hours, the server fuel cost ignored', () {
    final q = TollQuote.fromJson({
      'total_cost': 2840,
      'fuel_cost': 99999,
      'distance_km': 290,
      'duration': '402 mins',
      'plazas': ['Bori', ''],
    });
    expect(q.tolls, Money.fromRupees(2840));
    expect(q.duration, '6 h 42 min');
    expect(q.plazas, ['Bori']);
    // 290 km at 4 km/L is 72.5 L; at ₹90 that is ₹6,525.
    expect(
      q.diesel(kmPerLitre: 4, pricePerLitre: Money.fromRupees(90)),
      Money.fromRupees(6525),
    );
    expect(
      q.diesel(kmPerLitre: 0, pricePerLitre: Money.fromRupees(90)),
      isNull,
    );
  });

  test('a made-up price is no price; CNG is never read', () {
    final fake = FuelPrice.fromJson({
      'source': 'fallback',
      'diesel': 91.2,
    }, 'X');
    expect(fake.live, isFalse);
    expect(fake.diesel, isNull);
    final real = FuelPrice.fromJson({
      'source': 'indian_api',
      'diesel': 90.03,
      'petrol': 104.5,
      'cng': 80,
    }, 'Nagpur');
    expect(real.diesel, Money.fromPaise(9003));
    expect(real.petrol, Money.fromPaise(10450));
  });

  test('the city first, then its state when the city is not listed', () async {
    final api = FakeApi({
      'Maharashtra': {'source': 'indian_api', 'diesel': 90.5, 'petrol': 104},
    });
    final p = await ToolsRepository(api).fuel('Butibori, Maharashtra');
    expect(p.place, 'Maharashtra');
    expect(p.diesel, Money.fromPaise(9050));
    expect(api.asked.map((q) => q?['type']), ['city', 'state']);
    expect(api.asked.first?['city'], 'Butibori');
  });

  testWidgets('works out tolls plus diesel at a live price', (tester) async {
    final api = FakeApi({
      'Nagpur': {'source': 'indian_api', 'diesel': 90, 'petrol': 104},
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          toolsRepositoryProvider.overrideWithValue(ToolsRepository(api)),
        ],
        child: MaterialApp(
          theme: buildAppTheme(Brightness.dark),
          home: const ToolsScreen(),
        ),
      ),
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'From'),
      'Nagpur, Maharashtra',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'To'),
      'Raipur, Chhattisgarh',
    );
    await tester.tap(find.text('4–6 axles'));
    await tester.pump();
    await tester.tap(find.text('Work out tolls and diesel'));
    await tester.pumpAndSettle();

    expect(api.asked.first?['vehicleType'], '4-axle');
    expect(find.text('₹2,840'), findsOneWidget);
    // Mileage moved to the class default (4), price filled from Nagpur.
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('tool-mileage')))
          .controller!
          .text,
      '4',
    );
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('tool-price')))
          .controller!
          .text,
      '90',
    );
    expect(find.text('₹6,525'), findsOneWidget);
    expect(find.text('₹9,365'), findsOneWidget);
  });

  testWidgets('a place with no live price says so, with no number', (
    tester,
  ) async {
    final api = FakeApi({});
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          toolsRepositoryProvider.overrideWithValue(ToolsRepository(api)),
        ],
        child: MaterialApp(
          theme: buildAppTheme(Brightness.dark),
          home: const ToolsScreen(),
        ),
      ),
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'City'),
      'Wardha, Maharashtra',
    );
    await tester.tap(find.text('Check the price'));
    await tester.pumpAndSettle();
    expect(find.textContaining("isn't available right now"), findsOneWidget);
    expect(find.textContaining('91.2'), findsNothing);
  });
}
