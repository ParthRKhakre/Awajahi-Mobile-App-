import 'package:awajahi/core/db/database.dart';
import 'package:awajahi/core/net/api_client.dart';
import 'package:awajahi/core/providers.dart';
import 'package:awajahi/core/theme/app_theme.dart';
import 'package:awajahi/features/auth/auth_controller.dart';
import 'package:awajahi/features/auth/session.dart';
import 'package:awajahi/features/home/home_controller.dart';
import 'package:awajahi/features/home/screens/home_screen.dart';
import 'package:awajahi/features/home/widgets/home_bits.dart';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// Drives the real HomeScreen against the real cache.
///
/// The decode tests in home_test.dart pass on their own; this one exists
/// because they did and the screen still came up with only one of its four
/// cards on a device.

Map<String, Object?> bundle() => {
  'summary': {
    'fleet': {'total': 13, 'on_trip': 7, 'available': 5},
    'trips': {'active': 8, 'in_transit': 3, 'completed_this_month': 14},
    'parties': {'total': 22},
    'revenue': {'current_month_inr': 1842000, 'mom_growth_pct': 16.6},
  },
  'receivables': {
    'pending_receivable': '984000.00',
    'ageing': {
      'b0_30': '708000.00',
      'b31_60': '164000.00',
      'b61_90': '78000.00',
      'b91_plus': '34000.00',
    },
  },
  'money': {'money_in': 2400000, 'cash_in': 1842000, 'money_out': 1196500},
  'activity': [
    {
      'id': 'a1',
      'action': 'PAID',
      'entity': 'INVOICE',
      'summary': 'Rupees 40,000 received from Sharma Transport Co.',
      'actor_name': 'Ravi Kumar',
      'created_at': '2026-08-27T04:00:00.000Z',
    },
  ],
};

void main() {
  late AppDatabase db;
  late ApiClient api;

  // ApiClient.create puts its cookie jar on disk via path_provider, which has
  // no implementation under `flutter test`.
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => Directory.systemTemp.createTempSync('awajahi_test').path,
        );
  });

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    await db.writeCache(HomeRepository.cacheKey, '_anon', bundle());
    // A dead port, exactly as the preview harness uses: every one of the four
    // fetches fails as a real transport error, which is the state the device
    // was in when the cards went missing.
    api = await ApiClient.create(baseUrl: 'http://127.0.0.1:1/api');
  });

  tearDown(() async => db.close());

  Future<void> pump(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          apiClientProvider.overrideWithValue(api),
        ],
        child: MaterialApp(
          theme: buildAppTheme(Brightness.dark),
          home: Consumer(
            builder: (context, ref, _) {
              final state = ref.watch(homeControllerProvider);
              // Renders the decoded state as text rather than the screen, so a
              // failure names the section that went missing instead of pointing
              // at a layout.
              return Directionality(
                textDirection: TextDirection.ltr,
                child: Text(
                  'summary=${state.data.summary != null} '
                  'money=${state.data.money != null} '
                  'receivables=${state.data.receivables != null} '
                  'activity=${state.data.activity?.length}',
                ),
              );
            },
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  testWidgets('all four sections survive a load from cache', (tester) async {
    await pump(tester);
    expect(
      find.text('summary=true money=true receivables=true activity=1'),
      findsOneWidget,
    );
  });

  /// Signed out, a permission map is empty and every gated card hides itself —
  /// correct in the app, useless in a test whose job is to prove the cards
  /// draw. Same override the preview harness uses.
  final owner = Permissions.fromJson({
    '*': ['*'],
  });

  Future<void> pumpScreen(WidgetTester tester, Permissions perms) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          apiClientProvider.overrideWithValue(api),
          permissionsProvider.overrideWithValue(perms),
        ],
        child: MaterialApp(
          theme: buildAppTheme(Brightness.dark),
          home: const HomeScreen(),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  testWidgets('and the screen actually draws all four', (tester) async {
    await pumpScreen(tester, owner);

    expect(find.text('7'), findsOneWidget, reason: 'fleet on trip');
    expect(
      find.textContaining('9,84,000'),
      findsWidgets,
      reason: 'receivables',
    );
    expect(find.text('Owed to you'), findsOneWidget);
    expect(find.text('This month'), findsOneWidget, reason: 'money strip');
    expect(find.text('Recent activity'), findsOneWidget);
  });

  testWidgets('a role without the money cannot read it off Home', (
    tester,
  ) async {
    // `dashboard:read` is what puts Home in the bar. It is not a claim on the
    // company's cash, and the same bundle that fills those two cards is sent
    // to every role that can open this screen — so the payload cannot be the
    // gate here any more than it is on a trip.
    await pumpScreen(
      tester,
      Permissions.fromJson({
        'dashboard': ['read'],
        'trips': ['read'],
        'trucks': ['read'],
      }),
    );

    expect(find.text('Owed to you'), findsNothing);
    expect(find.text('This month'), findsNothing, reason: 'money strip');
    expect(find.textContaining('9,84,000'), findsNothing);

    // The rest of the screen is untouched: gating the money must not leave a
    // dashboard role staring at a page with nothing on it.
    expect(find.text('7'), findsOneWidget, reason: 'fleet on trip');
    expect(find.text('Recent activity'), findsOneWidget);
  });

  testWidgets('the receivables meter actually paints', (tester) async {
    // It rendered as a gap on device: a ColoredBox with no child has no
    // intrinsic height, so every segment collapsed to zero and the bar
    // occupied its row while painting nothing.
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.dark),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 300,
              child: Meter(
                segments: [
                  (value: 0.7, colour: const Color(0xFF12B76A)),
                  (value: 0.3, colour: const Color(0xFFE5476D)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    // Scoped to the Meter: Scaffold paints its own transparent ColoredBox.
    final boxes = find.descendant(
      of: find.byType(Meter),
      matching: find.byType(ColoredBox),
    );
    expect(boxes, findsNWidgets(2));
    for (var i = 0; i < 2; i++) {
      final size = tester.getSize(boxes.at(i));
      expect(size.height, 8, reason: 'segment $i collapsed to nothing');
      expect(size.width, greaterThan(0));
    }
  });

  testWidgets('a meter with nothing in it still draws a track', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.dark),
        home: const Scaffold(
          body: Center(
            child: SizedBox(width: 300, child: Meter(segments: [])),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(
      tester
          .getSize(
            find.descendant(
              of: find.byType(Meter),
              matching: find.byType(ColoredBox),
            ),
          )
          .height,
      8,
    );
  });
}
