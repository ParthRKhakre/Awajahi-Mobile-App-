/// The company's own record — `GET /api/company`, `backend/models/Company.js`.
///
/// What an invoice and a bilty print at the top and the bottom: the name,
/// GSTIN and address, the bank details a customer pays into, and the logo,
/// signature and stamp.
library;

/// The three images the server stores under `branding`.
///
/// The limits are the server's (`UploadController.requestUploadUrl`) and the
/// web's (`BrandingUploadZone`): a logo may be any of three formats, but a
/// signature and a stamp must be PNG, because they are printed over the page
/// and a JPEG has no transparency to print with.
enum BrandingAsset {
  logo('logo_url', 'company_logo', 'Logo', maxBytes: 2 * 1024 * 1024),
  signature(
    'signature_url',
    'company_signature',
    'Signature',
    maxBytes: 500 * 1024,
    pngOnly: true,
  ),
  stamp(
    'stamp_url',
    'company_stamp',
    'Stamp',
    maxBytes: 500 * 1024,
    pngOnly: true,
  );

  const BrandingAsset(
    this.field,
    this.purpose,
    this.label, {
    required this.maxBytes,
    this.pngOnly = false,
  });

  /// The key under `branding` on the company record.
  final String field;

  /// What `POST /storage/uploads/request-url` calls it.
  final String purpose;

  final String label;
  final int maxBytes;
  final bool pngOnly;

  /// The dotted path `POST /company` is sent, so the `$set` touches this one
  /// image and leaves the other two alone.
  String get path => 'branding.$field';
}

/// The free-text fields the settings form edits, by the dotted path each one
/// is saved under.
///
/// Dotted, not nested, for the reason 0.9.19 learnt the hard way:
/// `upsertCompany` does `$set: req.body`, and a nested `address` object
/// replaces the whole subdocument — so saving a new city would blank line 1.
abstract final class CompanyFields {
  static const name = 'name';
  static const legalName = 'legal_name';
  static const gst = 'gst_number';
  static const pan = 'pan_number';
  static const phone = 'contact_number';
  static const email = 'email';
  static const line1 = 'address.line1';
  static const line2 = 'address.line2';
  static const city = 'address.city';
  static const state = 'address.state';
  static const pincode = 'address.pincode';
  static const holder = 'bank_details.account_holder_name';
  static const bank = 'bank_details.bank_name';
  static const account = 'bank_details.account_number';
  static const ifsc = 'bank_details.ifsc';

  static const all = [
    name,
    legalName,
    gst,
    pan,
    phone,
    email,
    line1,
    line2,
    city,
    state,
    pincode,
    holder,
    bank,
    account,
    ifsc,
  ];

  /// How a typed value is stored: trimmed, empty as null, and the codes the
  /// server upper-cases (GSTIN, PAN, IFSC) upper-cased and stripped of the
  /// spaces people type them with, so an unchanged value never reads as a
  /// change.
  static String? normalise(String key, String? value) {
    var v = value?.trim() ?? '';
    switch (key) {
      case gst || pan || ifsc:
        v = v.replaceAll(RegExp(r'[\s-]'), '').toUpperCase();
      case phone || account || pincode:
        v = v.replaceAll(RegExp(r'[\s-]'), '');
      case email:
        v = v.toLowerCase();
    }
    return v.isEmpty ? null : v;
  }
}

/// The server's own patterns (`models/_common.js`), so a typo is caught under
/// the field rather than as a 400 after Save.
abstract final class CompanyRules {
  static final phone = RegExp(r'^\+?[1-9]\d{7,14}$');
  static final email = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$');
  static final pincode = RegExp(r'^[1-9][0-9]{5}$');
  static final ifsc = RegExp(r'^[A-Z]{4}0[A-Z0-9]{6}$');
  static final gstin = RegExp(
    r'^[0-9]{2}[A-Z]{5}[0-9]{4}[A-Z]{1}[1-9A-Z]{1}Z[0-9A-Z]{1}$',
  );
  static final pan = RegExp(r'^[A-Z]{5}[0-9]{4}[A-Z]{1}$');

  /// Null when [value] is blank or matches; otherwise the message to show.
  static String? check(String key, String value) {
    final v = CompanyFields.normalise(key, value);
    if (v == null) return null;
    final (rule, what) = switch (key) {
      CompanyFields.phone => (phone, 'phone number'),
      CompanyFields.email => (email, 'email address'),
      CompanyFields.pincode => (pincode, 'PIN code'),
      CompanyFields.ifsc => (ifsc, 'IFSC'),
      CompanyFields.gst => (gstin, 'GSTIN'),
      CompanyFields.pan => (pan, 'PAN'),
      _ => (null, ''),
    };
    if (rule == null) return null;
    return rule.hasMatch(v) ? null : 'Not a valid $what';
  }
}

class CompanyProfile {
  const CompanyProfile({
    required this.values,
    required this.branding,
    this.slug,
  });

  /// Every [CompanyFields] path to its stored value, null when unset.
  final Map<String, String?> values;

  /// Object paths in the bucket (`companies/<tenant>/branding/...`), not URLs.
  /// A viewable link is minted on demand by `GET /storage/objects/url`.
  final Map<BrandingAsset, String?> branding;

  final String? slug;

  String? operator [](String key) => values[key];

  String get displayName =>
      values[CompanyFields.legalName] ??
      values[CompanyFields.name] ??
      'Your company';

  /// The web's `invoiceReadiness`: it will not generate an invoice until all
  /// three images are on file, so the app says which are missing up front.
  List<BrandingAsset> get missingForInvoices => [
    for (final a in BrandingAsset.values)
      if (branding[a] == null) a,
  ];

  bool get readyForInvoices => missingForInvoices.isEmpty;

  CompanyProfile withBranding(BrandingAsset asset, String? objectPath) =>
      CompanyProfile(
        values: values,
        slug: slug,
        branding: {...branding, asset: objectPath},
      );

  factory CompanyProfile.fromJson(Map<dynamic, dynamic> j) {
    String? at(String dotted) {
      Object? cur = j;
      for (final part in dotted.split('.')) {
        if (cur is! Map) return null;
        cur = cur[part];
      }
      final s = cur?.toString().trim();
      return (s == null || s.isEmpty || s == 'null') ? null : s;
    }

    return CompanyProfile(
      values: {for (final k in CompanyFields.all) k: at(k)},
      branding: {for (final a in BrandingAsset.values) a: at(a.path)},
      slug: at('slug'),
    );
  }

  /// Raw form of what [fromJson] reads, so the cache stores the same shape the
  /// server sent and a cached profile decodes exactly like a fresh one.
  Map<String, dynamic> toJson() {
    final out = <String, dynamic>{};
    void put(String dotted, String? v) {
      final parts = dotted.split('.');
      var cur = out;
      for (final p in parts.take(parts.length - 1)) {
        cur = (cur[p] ??= <String, dynamic>{}) as Map<String, dynamic>;
      }
      cur[parts.last] = v;
    }

    values.forEach(put);
    branding.forEach((a, v) => put(a.path, v));
    if (slug != null) out['slug'] = slug;
    return out;
  }
}

/// What `POST /company` is sent for an edit: only the paths that changed,
/// dotted. Clearing a field sends it as null, which `$set` stores as null.
///
/// Empty when nothing changed, so the caller can say so instead of writing.
Map<String, Object?> companyPatch(
  CompanyProfile? before,
  Map<String, String> typed,
) {
  final out = <String, Object?>{};
  typed.forEach((key, raw) {
    final now = CompanyFields.normalise(key, raw);
    final was = CompanyFields.normalise(key, before?[key]);
    if (now != was) out[key] = now;
  });
  // The web sets a slug on the first save of a company that has none, and
  // never again (it is fixed after creation). Same rule here, so a company
  // set up from the phone is not missing one.
  if (out.isNotEmpty && before?.slug == null) {
    final source =
        CompanyFields.normalise(
          CompanyFields.legalName,
          typed[CompanyFields.legalName],
        ) ??
        CompanyFields.normalise(CompanyFields.name, typed[CompanyFields.name]);
    final slug = source == null ? '' : slugify(source);
    if (slug.isNotEmpty) out['slug'] = slug;
  }
  return out;
}

/// The web's `slugify`, character for character.
String slugify(String text) => text
    .toLowerCase()
    .trim()
    .replaceAll(RegExp(r'[^a-z0-9]'), '-')
    .replaceAll(RegExp(r'-+'), '-')
    .replaceAll(RegExp(r'^-+|-+$'), '');

/// The body for a company that does not exist yet.
///
/// Nested rather than dotted: `upsertCompany` builds a new document from the
/// body when the user has no company, and there is nothing yet for a nested
/// object to overwrite. Blank fields are left out.
Map<String, Object?> companyCreateBody(Map<String, Object?> patch) {
  final out = <String, Object?>{};
  patch.forEach((dotted, v) {
    if (v == null) return;
    final parts = dotted.split('.');
    var cur = out;
    for (final p in parts.take(parts.length - 1)) {
      cur = (cur[p] ??= <String, Object?>{}) as Map<String, Object?>;
    }
    cur[parts.last] = v;
  });
  return out;
}
