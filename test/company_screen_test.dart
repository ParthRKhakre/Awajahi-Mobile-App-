import 'dart:io';

import 'package:awajahi/core/theme/app_theme.dart';
import 'package:awajahi/features/company/company_controller.dart';
import 'package:awajahi/features/company/models/company_profile.dart';
import 'package:awajahi/features/company/screens/company_settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// The company screen against a fake repository: what Save sends.

class FakeCompany implements CompanyRepository {
  FakeCompany(this.profile);

  CompanyProfile? profile;
  final saves = <Map<String, Object?>>[];

  @override
  Future<({CompanyProfile? profile, DateTime fetchedAt})?> readCache() async =>
      null;

  @override
  Future<CompanyProfile?> fetch() async => profile;

  @override
  Future<CompanyProfile> save(Map<String, Object?> body) async {
    saves.add(body);
    return profile ??= CompanyProfile.fromJson(body);
  }

  @override
  Future<String?> imageUrl(String objectPath) async => null;

  @override
  Future<CompanyProfile> uploadBranding(BrandingAsset a, File f) =>
      throw UnimplementedError();

  @override
  Future<CompanyProfile> removeBranding(BrandingAsset a) =>
      throw UnimplementedError();
}

Future<void> pump(
  WidgetTester tester,
  FakeCompany repo, {
  CompanyAccess access = const CompanyAccess(canView: true, canEdit: true),
}) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        companyRepositoryProvider.overrideWithValue(repo),
        companyAccessProvider.overrideWithValue(access),
      ],
      child: MaterialApp(
        theme: buildAppTheme(Brightness.dark),
        home: const CompanySettingsScreen(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Finder fieldLabelled(String label) => find.widgetWithText(TextFormField, label);

/// The form is a long list, so a field far down is not built until scrolled to.
Future<void> enter(WidgetTester tester, String label, String text) async {
  await tester.scrollUntilVisible(
    fieldLabelled(label),
    200,
    scrollable: find.byType(Scrollable).first,
  );
  await tester.enterText(fieldLabelled(label), text);
  await tester.pump();
}

void main() {
  final existing = CompanyProfile.fromJson({
    'name': 'Sharma Roadways',
    'slug': 'sharma-roadways',
    'address': {'line1': 'Plot 4, MIDC', 'city': 'Nagpur'},
    'branding': {'logo_url': 'companies/u1/branding/company_logo-1.png'},
  });

  testWidgets('saving one changed field sends only that dotted path', (
    tester,
  ) async {
    final repo = FakeCompany(existing);
    await pump(tester, repo);

    expect(find.text('Add the signature and stamp'), findsOneWidget);

    await enter(tester, 'City (optional)', 'Wardha');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Save changes'));
    await tester.pumpAndSettle();

    expect(repo.saves, [
      {'address.city': 'Wardha'},
    ]);
    expect(find.text('Saved.'), findsOneWidget);
  });

  testWidgets('Save stays off until something is typed', (tester) async {
    final repo = FakeCompany(existing);
    await pump(tester, repo);

    final button = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Save changes'),
    );
    expect(button.onPressed, isNull);
  });

  testWidgets('a first save creates the company, nested, with a slug', (
    tester,
  ) async {
    final repo = FakeCompany(null);
    await pump(tester, repo);

    expect(find.text('No company details yet'), findsOneWidget);
    await enter(tester, 'Company name', 'Sharma Roadways');
    await enter(tester, 'City (optional)', 'Nagpur');
    await tester.tap(find.widgetWithText(FilledButton, 'Save company details'));
    await tester.pumpAndSettle();

    expect(repo.saves.single, {
      'name': 'Sharma Roadways',
      'address': {'city': 'Nagpur'},
      'slug': 'sharma-roadways',
    });
  });

  testWidgets('a bad IFSC is caught under the field, not sent', (tester) async {
    final repo = FakeCompany(existing);
    await pump(tester, repo);

    await enter(tester, 'IFSC (optional)', 'HDFC1234');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Save changes'));
    await tester.pumpAndSettle();

    expect(find.text('Not a valid IFSC'), findsOneWidget);
    expect(repo.saves, isEmpty);
  });

  testWidgets("outside the owner's own company it says so and shows nothing", (
    tester,
  ) async {
    final repo = FakeCompany(existing);
    await pump(tester, repo, access: CompanyAccess.none);

    expect(find.text("Only the owner's login"), findsOneWidget);
    expect(find.byType(TextFormField), findsNothing);
  });
}
