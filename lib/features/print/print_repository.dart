import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/money/money.dart';
import '../../core/net/api_client.dart';
import '../../core/providers.dart';

String? _s(Object? v) {
  final s = v?.toString().trim();
  return (s == null || s.isEmpty || s == 'null') ? null : s;
}

/// The company block `GET /trips/:id/invoice-preview` sends.
///
/// That endpoint looks the company up by the **active tenant**, unlike
/// `GET /company`, which reads the signed-in user's own (BE-24). So a
/// document printed from a staff login still carries the owner's name,
/// GSTIN and bank details — which is why printing reads it from here.
class PrintCompany {
  const PrintCompany({
    required this.name,
    this.gstin,
    this.pan,
    this.address,
    this.phone,
    this.email,
    this.bankName,
    this.accountHolder,
    this.accountNumber,
    this.ifsc,
    this.logoUrl,
    this.signatureUrl,
    this.stampUrl,
  });

  final String name;
  final String? gstin;
  final String? pan;

  /// One line, already joined by the server.
  final String? address;
  final String? phone;
  final String? email;
  final String? bankName;
  final String? accountHolder;
  final String? accountNumber;
  final String? ifsc;

  /// Signed links, valid an hour.
  final String? logoUrl;
  final String? signatureUrl;
  final String? stampUrl;

  /// The city for "SUBJECT TO … JURISDICTION": the part of the address before
  /// the state and PIN code, when the address has that shape.
  String? get city {
    final parts = (address ?? '')
        .split(',')
        .map((p) => p.trim())
        .where((p) => p.isNotEmpty && !RegExp(r'^\d{6}$').hasMatch(p))
        .toList();
    return parts.length >= 2 ? parts[parts.length - 2] : null;
  }

  static PrintCompany? fromJson(Object? j) {
    if (j is! Map) return null;
    final name = _s(j['name']);
    if (name == null) return null;
    final bank = j['bank_details'] is Map ? j['bank_details'] as Map : const {};
    final brand = j['branding'] is Map ? j['branding'] as Map : const {};
    return PrintCompany(
      name: name,
      gstin: _s(j['gst_number']),
      pan: _s(j['pan_number']),
      address: _s(j['address']),
      phone: _s(j['contact_number']),
      email: _s(j['email']),
      bankName: _s(bank['bank_name']),
      accountHolder: _s(bank['account_holder_name']),
      accountNumber: _s(bank['account_number']),
      ifsc: _s(bank['ifsc']),
      logoUrl: _s(brand['logo_url']),
      signatureUrl: _s(brand['signature_url']),
      stampUrl: _s(brand['stamp_url']),
    );
  }
}

/// The customer, as the raw Party document.
class PrintParty {
  const PrintParty({required this.name, this.gstin, this.address, this.phone});

  final String name;
  final String? gstin;
  final String? address;
  final String? phone;

  static PrintParty? fromJson(Object? j) {
    if (j is! Map) return null;
    final name = _s(j['name']);
    if (name == null) return null;
    final a = j['address'];
    final address = a is Map
        ? [
            a['line1'],
            a['line2'],
            a['city'],
            a['state'],
            a['pincode'],
          ].map(_s).whereType<String>().join(', ')
        : _s(a);
    return PrintParty(
      name: name,
      gstin: _s(j['gst_number']),
      address: (address == null || address.isEmpty) ? null : address,
      phone: _s(j['contact_number']) ?? _s(j['phone']),
    );
  }
}

/// One freight line, from the preview's `line_items` and its trip.
class PrintTripLine {
  const PrintTripLine({
    required this.tripId,
    this.lr,
    this.truckNo,
    this.description,
    this.billingType,
    this.units,
    this.rate,
    required this.amount,
    required this.advance,
    this.date,
  });

  final String tripId;
  final String? lr;
  final String? truckNo;
  final String? description;
  final String? billingType;
  final String? units;
  final String? rate;
  final Money amount;
  final Money advance;
  final DateTime? date;
}

/// Everything `GET /trips/:id/invoice-preview` knows that a printed page
/// needs.
class TripPrintContext {
  const TripPrintContext({
    required this.company,
    required this.party,
    required this.interstate,
    required this.line,
    required this.raw,
  });

  final PrintCompany? company;
  final PrintParty? party;

  /// The server's own rule: origin and destination in different states
  /// (the last comma-part of each), so IGST rather than CGST + SGST.
  final bool interstate;
  final PrintTripLine line;

  /// The trip document as sent, for the bilty's goods and weight fields.
  final Map<dynamic, dynamic> raw;

  static TripPrintContext fromJson(Map<dynamic, dynamic> j) {
    final trip = j['trip'] is Map ? j['trip'] as Map : const {};
    final items = j['line_items'] is List ? j['line_items'] as List : const [];
    final item = items.isNotEmpty && items.first is Map
        ? items.first as Map
        : const {};
    final slip = trip['loading_slip'] is Map
        ? trip['loading_slip'] as Map
        : const {};
    final gst = j['gst'] is Map ? j['gst'] as Map : const {};
    return TripPrintContext(
      company: PrintCompany.fromJson(j['company']),
      party: PrintParty.fromJson(j['party']),
      interstate: gst['type']?.toString() == 'IGST',
      raw: trip,
      line: PrintTripLine(
        tripId: _s(trip['trip_id']) ?? '',
        lr: _s(item['lr']) ?? _s(trip['lr']),
        truckNo: _s(trip['truck_no']),
        description: _s(item['description']),
        billingType: _s(item['billing_type']),
        units: _s(item['units']),
        rate: _s(item['rate']),
        amount: Money.from(item['amount'] ?? trip['amount']),
        advance: Money.from(item['advance'] ?? slip['advance']),
        date: DateTime.tryParse(_s(trip['start_date']) ?? '')?.toLocal(),
      ),
    );
  }
}

class PrintRepository {
  PrintRepository(this._api);

  final ApiClient _api;

  /// `GET /trips/:id/invoice-preview`, gated on `trips:read`.
  Future<TripPrintContext> tripContext(String tripId) async {
    final res = await _api.get<Map<dynamic, dynamic>>(
      '/trips/${Uri.encodeComponent(tripId)}/invoice-preview',
    );
    final data = res['data'];
    return TripPrintContext.fromJson(data is Map ? data : const {});
  }
}

final printRepositoryProvider = Provider<PrintRepository>((ref) {
  return PrintRepository(ref.watch(apiClientProvider));
});
