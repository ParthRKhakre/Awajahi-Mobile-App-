/// F-136 — making a customer invoice from the phone.
///
/// The web's two steps (`InvoiceSelectionModal`, then `InvoiceGenerationPage`):
/// pick a customer, pick one of the routes their uninvoiced trips ran on,
/// tick the trips, choose pro forma or tax invoice, GST and a due date.
library;

import '../../../core/money/money.dart';
import '../../auth/session.dart';
import '../../trips/models/trip.dart';

/// A trip `GET /trips/invoiceable` offers: unloaded or later, ACTIVE, and not
/// on a tax invoice yet. (A trip on a pro forma is still offered — making the
/// invoice again supersedes the pro forma, which the server voids.)
class InvoiceableTrip {
  const InvoiceableTrip({
    required this.trip,
    required this.freight,
    required this.charges,
    required this.advances,
  });

  final Trip trip;

  /// The server's own figures (`_invoiceablePreview`), the same three it adds
  /// up when the invoice is saved: `amount`; loading-slip charges plus
  /// halting; loading-slip advance. Not the trip's charges ledger.
  final Money freight;
  final Money charges;
  final Money advances;

  String get id => trip.id;

  /// The web groups by the route strings as stored, compared case-blind, so
  /// "Nagpur, Maharashtra" and "nagpur, maharashtra" are one route.
  String get routeKey =>
      '${trip.origin.trim().toLowerCase()}___'
      '${trip.destination.trim().toLowerCase()}';

  static InvoiceableTrip? fromJson(Object? j) {
    if (j is! Map) return null;
    final trip = Trip.fromJson(j);
    if (trip.id.isEmpty) return null;
    final p = j['_invoiceablePreview'];
    final preview = p is Map ? p : const {};
    return InvoiceableTrip(
      trip: trip,
      freight: Money.from(preview['freight'] ?? j['amount']),
      charges: Money.from(preview['charges_total']),
      advances: Money.from(preview['advances_total']),
    );
  }

  static List<InvoiceableTrip> decodeAll(Object? data) => data is List
      ? data.map(fromJson).whereType<InvoiceableTrip>().toList()
      : const [];
}

/// One route a customer's uninvoiced trips ran on.
class InvoiceRoute {
  const InvoiceRoute({
    required this.key,
    required this.origin,
    required this.destination,
    required this.trips,
  });

  final String key;
  final String origin;
  final String destination;
  final List<InvoiceableTrip> trips;

  /// In the order the server sent them, so the picker lists routes the same
  /// way every time.
  static List<InvoiceRoute> group(List<InvoiceableTrip> trips) {
    final byKey = <String, List<InvoiceableTrip>>{};
    for (final t in trips) {
      (byKey[t.routeKey] ??= []).add(t);
    }
    return [
      for (final e in byKey.entries)
        InvoiceRoute(
          key: e.key,
          origin: e.value.first.trip.origin.trim(),
          destination: e.value.first.trip.destination.trim(),
          trips: e.value,
        ),
    ];
  }
}

/// The GST rates the web offers.
const invoiceGstRates = [0, 5, 12, 18, 28];

/// The sums the web shows before saving, worked the way
/// `InvoiceService.createInvoice` works them: subtotal is freight plus
/// charges, GST is on the subtotal, and the advance comes off the total.
///
/// Held in paise. The server keeps GST at full precision; this rounds it to
/// the paisa for display, so a figure here can differ from the saved invoice
/// by under a rupee on odd amounts. The saved invoice is the one that counts.
class InvoiceTotals {
  const InvoiceTotals({
    required this.freight,
    required this.charges,
    required this.gstRate,
    required this.advances,
  });

  factory InvoiceTotals.of(Iterable<InvoiceableTrip> trips, int gstRate) =>
      InvoiceTotals(
        freight: Money.sum(trips.map((t) => t.freight)),
        charges: Money.sum(trips.map((t) => t.charges)),
        advances: Money.sum(trips.map((t) => t.advances)),
        gstRate: gstRate,
      );

  final Money freight;
  final Money charges;
  final Money advances;
  final int gstRate;

  Money get subtotal => freight + charges;
  Money get gst => Money.fromPaise((subtotal.paise * gstRate / 100).round());
  Money get total => subtotal + gst;
  Money get balance => total - advances;
}

/// `yyyy-MM-dd` of a date as picked. A date picker hands back local
/// midnight; shifting that to IST first could move it a day.
String pickedDate(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

/// `POST /invoices`. Matches the body `InvoiceGenerationPage` sends.
Map<String, Object?> newInvoiceBody({
  required String partyId,
  required InvoiceRoute route,
  required List<String> tripIds,
  required DateTime dueDate,
  required int gstRate,
  required bool proForma,
  String notes = '',
}) => {
  'party_id': partyId,
  'route': {'origin': route.origin, 'destination': route.destination},
  'trip_ids': tripIds,
  'due_date': pickedDate(dueDate),
  'gst_rate': gstRate,
  'notes': notes.trim(),
  'is_proforma': proForma,
};

/// Whether this session may make an invoice from the phone.
///
/// `invoices:create` and the trips it is made from, and the money rule —
/// an invoice is freight. And, until BE-26 is fixed, only in the owner's own
/// company: `InvoiceService.createInvoice` saves the invoice under
/// `req.user.user_id` rather than the company, and locks the trips with that
/// same id. Made by anyone else, the invoice is missing from the company's
/// list and its trips stay open to be invoiced a second time.
bool canCreateInvoice(SessionUser? user, SessionAccess access) =>
    user != null &&
    user.activeTenantId == user.userId &&
    access.canSeeMoney &&
    access.can(Res.invoices, Act.create) &&
    access.canRead(Res.trips) &&
    access.canRead(Res.parties);
