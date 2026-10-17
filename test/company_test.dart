import 'package:awajahi/features/auth/session.dart';
import 'package:awajahi/features/company/company_controller.dart';
import 'package:awajahi/features/company/models/company_profile.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, String> typedFrom(
  CompanyProfile? p, [
  Map<String, String>? edits,
]) => {for (final k in CompanyFields.all) k: p?[k] ?? '', ...?edits};

SessionUser user({required String id, required String tenant}) => SessionUser(
  userId: id,
  name: 'A',
  email: 'a@example.com',
  phone: '',
  roleName: 'owner',
  activeTenantId: tenant,
  memberships: const [],
  permissions: Permissions.fromJson({
    '*': ['*'],
  }),
  mustChangePassword: false,
  isPremium: false,
);

void main() {
  final server = CompanyProfile.fromJson({
    'name': 'Sharma Roadways',
    'legal_name': 'Sharma Roadways Pvt Ltd',
    'slug': 'sharma-roadways-pvt-ltd',
    'gst_number': '27ABCDE1234F1Z5',
    'address': {'line1': 'Plot 4, MIDC', 'city': 'Nagpur', 'pincode': '440016'},
    'bank_details': {'ifsc': 'HDFC0001234', 'account_number': '50100012345678'},
    'branding': {'logo_url': 'companies/u1/branding/company_logo-1.png'},
  });

  group('CompanyProfile.fromJson', () {
    test('reads nested address, bank and branding by dotted path', () {
      expect(server[CompanyFields.city], 'Nagpur');
      expect(server[CompanyFields.line2], isNull);
      expect(server[CompanyFields.ifsc], 'HDFC0001234');
      expect(server.branding[BrandingAsset.logo], isNotNull);
      expect(server.displayName, 'Sharma Roadways Pvt Ltd');
    });

    test('names the images still missing before invoices can be made', () {
      expect(server.missingForInvoices, [
        BrandingAsset.signature,
        BrandingAsset.stamp,
      ]);
      expect(server.readyForInvoices, isFalse);
    });

    test('round-trips through the cache shape', () {
      final again = CompanyProfile.fromJson(server.toJson());
      expect(again.values, server.values);
      expect(again.branding, server.branding);
      expect(again.slug, server.slug);
    });
  });

  group('companyPatch', () {
    test('an untouched form changes nothing', () {
      expect(companyPatch(server, typedFrom(server)), isEmpty);
    });

    test('sends only the changed field, as a dotted path', () {
      final patch = companyPatch(
        server,
        typedFrom(server, {CompanyFields.city: 'Wardha'}),
      );
      // Not {'address': {...}} — a nested object would be $set whole and
      // blank line 1 and the PIN code.
      expect(patch, {'address.city': 'Wardha'});
    });

    test('clearing a field sends null', () {
      final patch = companyPatch(
        server,
        typedFrom(server, {CompanyFields.line1: '  '}),
      );
      expect(patch, {'address.line1': null});
    });

    test('GSTIN typed with spaces and in lower case is not a change', () {
      final patch = companyPatch(
        server,
        typedFrom(server, {CompanyFields.gst: '27abcde1234f1z5 '}),
      );
      expect(patch, isEmpty);
    });

    test('a company with no slug gets one on its first save', () {
      final patch = companyPatch(null, {
        CompanyFields.name: 'Sharma Roadways',
        CompanyFields.legalName: 'Sharma & Sons Roadways',
      });
      expect(patch['slug'], 'sharma-sons-roadways');
      expect(patch['name'], 'Sharma Roadways');
    });

    test('an existing slug is never sent again', () {
      final patch = companyPatch(
        server,
        typedFrom(server, {CompanyFields.legalName: 'New Name Ltd'}),
      );
      expect(patch.containsKey('slug'), isFalse);
    });
  });

  test('a new company goes up nested, with blanks left out', () {
    final body = companyCreateBody({
      'name': 'Sharma Roadways',
      'address.city': 'Nagpur',
      'address.line1': null,
      'bank_details.ifsc': 'HDFC0001234',
    });
    expect(body, {
      'name': 'Sharma Roadways',
      'address': {'city': 'Nagpur'},
      'bank_details': {'ifsc': 'HDFC0001234'},
    });
  });

  test('CompanyRules follows the server patterns', () {
    expect(CompanyRules.check(CompanyFields.ifsc, 'hdfc0001234'), isNull);
    expect(CompanyRules.check(CompanyFields.ifsc, 'HDFC1234'), isNotNull);
    expect(CompanyRules.check(CompanyFields.pincode, '440 016'), isNull);
    expect(CompanyRules.check(CompanyFields.pincode, '040016'), isNotNull);
    expect(CompanyRules.check(CompanyFields.phone, '98765 43210'), isNull);
    expect(CompanyRules.check(CompanyFields.email, 'not-an-email'), isNotNull);
    expect(CompanyRules.check(CompanyFields.city, 'anything'), isNull);
    expect(CompanyRules.check(CompanyFields.gst, ''), isNull);
  });

  group('CompanyAccess', () {
    SessionAccess access({bool linked = false}) => SessionAccess(
      permissions: Permissions.fromJson({
        '*': ['*'],
      }),
      isEntityLinked: linked,
    );

    test('the owner in their own company may view and edit', () {
      final a = CompanyAccess.of(user(id: 'u1', tenant: 'u1'), access());
      expect(a.canView, isTrue);
      expect(a.canEdit, isTrue);
    });

    test("full access inside somebody else's company is not enough: the server "
        "would show and save the user's own record", () {
      final a = CompanyAccess.of(user(id: 'u2', tenant: 'u1'), access());
      expect(a.canView, isFalse);
      expect(a.canEdit, isFalse);
    });

    test('an outside party never sees it', () {
      final a = CompanyAccess.of(
        user(id: 'u1', tenant: 'u1'),
        access(linked: true),
      );
      expect(a.canView, isFalse);
    });

    test('read without update opens it read-only', () {
      final a = CompanyAccess.of(
        user(id: 'u1', tenant: 'u1'),
        SessionAccess(
          permissions: Permissions.fromJson({
            'company_settings': ['read'],
          }),
          isEntityLinked: false,
        ),
      );
      expect(a.canView, isTrue);
      expect(a.canEdit, isFalse);
    });
  });

  test('signature and stamp must be PNG; the logo need not be', () {
    expect(BrandingAsset.logo.pngOnly, isFalse);
    expect(BrandingAsset.signature.pngOnly, isTrue);
    expect(BrandingAsset.stamp.maxBytes, 500 * 1024);
    expect(BrandingAsset.stamp.path, 'branding.stamp_url');
  });
}
