import 'package:awajahi/core/theme/app_theme.dart';
import 'package:awajahi/features/auth/auth_controller.dart';
import 'package:awajahi/features/auth/session.dart';
import 'package:awajahi/features/print/print_repository.dart';
import 'package:awajahi/features/print/screens/bilty_screen.dart';
import 'package:awajahi/features/trips/models/trip.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class FakePrint implements PrintRepository {
  @override
  Future<TripPrintContext> tripContext(String tripId) async =>
      TripPrintContext.fromJson({
        'trip': {'trip_id': tripId, 'lr': 'LR-0042'},
        'party': {'name': 'Shree Cement'},
        'company': {'name': 'Sharma Roadways'},
        'gst': {'type': 'IGST'},
        'line_items': const [],
      });
}

final trip = Trip.fromJson({
  'trip_id': 'T1',
  'lr': 'LR-0042',
  'amount': 50000,
  'route': {
    'origin': 'Nagpur, Maharashtra',
    'destination': 'Raipur, Chhattisgarh',
  },
});

Future<void> pump(WidgetTester tester, Map<String, List<String>> perms) async {
  final p = Permissions.fromJson(perms);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        printRepositoryProvider.overrideWithValue(FakePrint()),
        accessProvider.overrideWithValue(
          SessionAccess(permissions: p, isEntityLinked: false),
        ),
      ],
      child: MaterialApp(
        theme: buildAppTheme(Brightness.dark),
        home: BiltyScreen(trip: trip),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('fills from the trip and offers both actions to the owner', (
    tester,
  ) async {
    await pump(tester, {
      '*': ['*'],
    });
    expect(find.widgetWithText(TextField, 'LR-0042'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Shree Cement'), findsOneWidget);
    expect(find.text('Share PDF'), findsOneWidget);
    expect(find.text('Save to trip'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.textContaining('Print the freight'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Print the freight (₹50,000)'), findsOneWidget);
  });

  testWidgets(
    'a role without money or documents gets TO BE BILLED, share only',
    (tester) async {
      await pump(tester, {
        'trips': ['read'],
      });
      expect(find.text('Save to trip'), findsNothing);
      await tester.scrollUntilVisible(
        find.text('Prints TO BE BILLED.'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.textContaining('Print the freight'), findsNothing);
    },
  );
}
