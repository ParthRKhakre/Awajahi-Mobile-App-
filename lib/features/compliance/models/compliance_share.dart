/// Phase 11 — a lorry's papers, handed to somebody with no login.
///
/// `POST /api/compliance/share` mints a JWT, stores it in `compliance_shares`
/// and returns a URL on the **web** app (`FRONTEND_URL/share/compliance/:token`).
/// The app mints and passes the link on; the page at the other end is the web
/// app's, not this one's.
///
/// ## What the reader gets, and for how long
///
/// The token is signed with `expiresIn: '24h'` and the row carries a matching
/// `expires_at`, so a link is good for a day and then answers 401. There is no
/// revoke: `GET /:token` looks the row up by token and checks neither
/// `expires_at` nor any active flag, so the JWT's own expiry is the entire
/// lifetime control. A link handed to the wrong person cannot be pulled back,
/// which is why the screen says so before it mints one.
library;

/// How much of the lorry the public page shows.
///
/// The two are very far apart, and the labels here are written to make that
/// obvious before somebody taps.
enum ShareVariant {
  /// Plate, driver name, driver phone. Three fields, hand-picked by the
  /// server — `truck_no`, `driver?.name`, `driver?.phone`.
  basic(
    'basic',
    'Plate and driver',
    'The number plate, the driver at the wheel and their phone number. '
        'Nothing else.',
  ),

  /// **The whole truck document and the whole driver document.**
  ///
  /// `GET /:token` answers `data: { truck, driver }` with two `.lean()`
  /// documents and no projection, so everything on those records travels:
  /// every expiry date and its API/MANUAL source, blacklist status and
  /// reasons, and — on the driver — licence number, address, alternate phone,
  /// employment status and the running balance between the driver and the
  /// company.
  ///
  /// Aadhaar is the one thing that does not: `aadhar_encrypted` is
  /// `select: false` on the schema, so a plain `findOne().lean()` leaves it
  /// out.
  full(
    'full',
    'Full papers',
    'Every expiry date, insurance and permit detail, blacklist status — and, '
        'if a driver is named, their licence number, address and running '
        'balance with the company.',
  );

  const ShareVariant(this.wire, this.label, this.exposes);

  final String wire;
  final String label;

  /// What a person opening the link will actually see, in the words the
  /// screen shows. Kept on the enum so the warning cannot drift from the
  /// value that produces it.
  final String exposes;

  /// Whether picking this needs the extra sentence about the driver's record.
  bool get isSensitive => this == ShareVariant.full;

  static ShareVariant parse(Object? raw) {
    final s = raw?.toString();
    for (final v in ShareVariant.values) {
      if (v.wire == s) return v;
    }
    return ShareVariant.basic;
  }
}

/// What the mint call answers.
class ComplianceShareLink {
  const ComplianceShareLink({
    required this.url,
    required this.token,
    required this.variant,
    required this.mintedAt,
  });

  final String url;
  final String token;
  final ShareVariant variant;
  final DateTime mintedAt;

  /// The server signs for 24 hours from the mint and stores the same window.
  /// Computed here rather than read back, because the response carries no
  /// expiry field at all.
  DateTime get expiresAt => mintedAt.add(const Duration(hours: 24));

  bool get isUsable => url.isNotEmpty && token.isNotEmpty;

  factory ComplianceShareLink.fromJson(
    Map<dynamic, dynamic> j, {
    required ShareVariant variant,
  }) => ComplianceShareLink(
    url: j['share_url']?.toString() ?? '',
    token: j['token']?.toString() ?? '',
    variant: variant,
    mintedAt: DateTime.now().toUtc(),
  );
}
