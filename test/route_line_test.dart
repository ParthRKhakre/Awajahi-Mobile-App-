import 'package:awajahi/core/theme/app_theme.dart';
import 'package:awajahi/features/trips/widgets/trip_bits.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

/// The route line shares one width between both ends.
///
/// Two Flexibles with equal flex each cap at half the row, so a long origin
/// was truncated while the short destination's half sat empty. A widget test
/// is the only kind that catches that — no decode test sees rendered width.

Widget _host(Widget child, {double width = 300}) => MaterialApp(
  theme: buildAppTheme(Brightness.dark),
  home: Scaffold(
    body: Center(
      child: SizedBox(width: width, child: child),
    ),
  ),
);

void main() {
  testWidgets('a long origin is not cut while the destination has room', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        Builder(
          builder: (context) => RouteLine(
            origin: 'Visakhapatnam',
            destination: 'Pune',
            style: context.text.body,
          ),
        ),
      ),
    );

    // Measured off the real render object: a standalone TextPainter cannot
    // lay out a WidgetSpan, and the laid-out paragraph is the honest source
    // for whether anything was elided.
    final paragraph = tester.renderObject<RenderParagraph>(
      // `.first` because the arrow Icon inside the WidgetSpan builds its own
      // RichText; the outer one is the route paragraph.
      find
          .descendant(
            of: find.byType(RouteLine),
            matching: find.byType(RichText),
          )
          .first,
    );

    // The whole route fits inside 300dp, so nothing should be cut. Under the
    // old two-Flexible layout the origin was capped near 140dp and elided
    // while the destination's half sat mostly empty.
    expect(paragraph.didExceedMaxLines, isFalse);
    expect(paragraph.size.width, lessThanOrEqualTo(300));
  });

  testWidgets('both ends survive in one span', (tester) async {
    await tester.pumpWidget(
      _host(
        Builder(
          builder: (context) => RouteLine(
            origin: 'Nagpur',
            destination: 'Raipur',
            style: context.text.body,
          ),
        ),
      ),
    );

    final text = tester.widget<Text>(
      find.descendant(of: find.byType(RouteLine), matching: find.byType(Text)),
    );
    final plain = text.textSpan!.toPlainText(includePlaceholders: false);
    expect(plain, contains('Nagpur'));
    expect(plain, contains('Raipur'));
  });

  testWidgets('a route too long for the row still renders one line', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        Builder(
          builder: (context) => RouteLine(
            origin: 'Thiruvananthapuram, Kerala',
            destination: 'Sri Ganganagar, Rajasthan',
            style: context.text.body,
          ),
        ),
        width: 160,
      ),
    );
    expect(tester.takeException(), isNull);
    final text = tester.widget<Text>(
      find.descendant(of: find.byType(RouteLine), matching: find.byType(Text)),
    );
    expect(text.maxLines, 1);
    expect(text.overflow, TextOverflow.ellipsis);
  });
}
