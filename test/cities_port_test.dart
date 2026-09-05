import 'package:awajahi/features/trips/models/cities.dart';
import 'package:flutter_test/flutter_test.dart';

/// The city list is a port of the web app's indianRoutes.js. These pin the
/// shape of that port, so a partial copy or a dropped state is a failing
/// test rather than a route the app cannot offer.
///
/// If the web list genuinely grows, update these counts in the same commit
/// that re-ports the file.
void main() {
  group('ported from the web', () {
    test('carries every state and union territory', () {
      expect(kIndianRoutes, hasLength(36));
    });

    test('carries every city', () {
      expect(kIndianCities, hasLength(1126));
    });

    test('the first city of each state survived the port', () {
      expect(kIndianRoutes['Andhra Pradesh']!.first, 'Visakhapatnam');
      expect(kIndianRoutes['Arunachal Pradesh']!.first, 'Itanagar');
      expect(kIndianRoutes['Assam']!.first, 'Guwahati');
    });

    test('no state is empty', () {
      for (final entry in kIndianRoutes.entries) {
        expect(entry.value, isNotEmpty, reason: entry.key);
      }
    });

    test('the flattened list agrees with the grouped one', () {
      final grouped = kIndianRoutes.values.fold(0, (a, b) => a + b.length);
      expect(kIndianCities, hasLength(grouped));
    });
  });
}
