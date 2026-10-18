import 'package:awajahi/core/theme/app_theme.dart';
import 'package:awajahi/features/contacts/models/contact.dart';
import 'package:awajahi/features/contacts/widgets/licence_photo_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// F-149 — the licence photo on a driver's profile, as driverService sends it.

Contact driver([Map<String, dynamic> extra = const {}]) => Contact.fromJson({
  'driver_id': 'DRV-1',
  'name': 'Ramesh Yadav',
  ...extra,
}, ContactKind.drivers);

Future<void> pump(WidgetTester tester, Contact d, {bool canEdit = true}) =>
    tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: buildAppTheme(Brightness.dark),
          home: Scaffold(
            body: LicencePhotoCard(
              driver: d,
              canEdit: canEdit,
              onUploaded: () async {},
            ),
          ),
        ),
      ),
    );

void main() {
  test('only the signed URL is viewable; the key alone says one exists', () {
    expect(licencePhotoOf(driver()), (has: false, url: null));
    expect(
      licencePhotoOf(
        driver({
          'license_photo_url': 'tenants/u1/drivers/DRV-1/license-photo.jpg',
          'license_photo_key': 'tenants/u1/drivers/DRV-1/license-photo.jpg',
        }),
      ),
      (has: true, url: null),
    );
    expect(
      licencePhotoOf(
        driver({'license_photo_signed_url': 'https://s3/x?sig=1'}),
      ),
      (has: true, url: 'https://s3/x?sig=1'),
    );
  });

  testWidgets('no photo yet: says so and offers Add', (tester) async {
    await pump(tester, driver());
    expect(find.text('Not added yet'), findsOneWidget);
    expect(find.text('Add'), findsOneWidget);
  });

  testWidgets('a saved photo with no link yet offers Replace', (tester) async {
    await pump(tester, driver({'license_photo_key': 'k'}));
    expect(find.text('Saved — opens when there is signal'), findsOneWidget);
    expect(find.text('Replace'), findsOneWidget);
  });

  testWidgets('a role that may not edit drivers gets no button', (
    tester,
  ) async {
    await pump(tester, driver(), canEdit: false);
    expect(find.text('Add'), findsNothing);
  });
}
