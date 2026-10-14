import '../../../core/money/money.dart';
import 'trip.dart';

/// One row of `GET /trips/bilties`: a lorry receipt, either the LR number on
/// a trip, a bilty paper filed against one, or a bilty paper filed on its own.
///
/// The server builds these rather than storing them. A trip with an LR or an
/// attached bilty gives a linked row; a bilty document with no trip gives a
/// standalone one, with dashes where the trip's details would be.
class Bilty {
  const Bilty({
    required this.id,
    required this.lr,
    required this.linked,
    this.date,
    this.partyName,
    this.truckNo,
    this.origin,
    this.destination,
    this.tripId,
    this.tripNumber,
    this.ewbNumber,
    this.freight = Money.zero,
    this.documentId,
    this.status,
  });

  /// `bilty_id`: the document id, or `TRIP-BILTY-<trip_id>` for an LR typed
  /// on a trip with no paper behind it. Either is what DELETE takes.
  final String id;
  final String lr;

  /// On a trip, as opposed to a paper filed on its own.
  final bool linked;
  final DateTime? date;
  final String? partyName;
  final String? truckNo;
  final String? origin;
  final String? destination;
  final String? tripId;
  final String? tripNumber;
  final String? ewbNumber;
  final Money freight;

  /// The bilty paper itself, when one was filed.
  final String? documentId;
  final TripStatus? status;

  String get route => [origin, destination].whereType<String>().join('  →  ');

  /// What a search box matches against: the LR, the customer, the lorry,
  /// the trip number and the e-way bill, in any case.
  bool matches(String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return true;
    return [
      lr,
      partyName,
      truckNo,
      tripNumber,
      ewbNumber,
      origin,
      destination,
    ].whereType<String>().any((s) => s.toLowerCase().contains(q));
  }

  /// The server fills gaps with an em dash; to the app that is no value.
  static String? _str(Object? v) {
    final s = v?.toString().trim();
    return (s == null || s.isEmpty || s == '—' || s == 'null') ? null : s;
  }

  /// A route end arrives as a string or as `{city}` depending on how the trip
  /// was saved.
  static String? _place(Object? v) => _str(v is Map ? v['city'] : v);

  static Bilty? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = _str(j['bilty_id']);
    if (id == null) return null;
    final route = j['route'];
    final r = route is Map ? route : const {};
    final date = _str(j['date']);
    final status = j['status'];
    return Bilty(
      id: id,
      lr: _str(j['lr']) ?? 'LR',
      linked: j['is_linked'] == true,
      date: date == null ? null : DateTime.tryParse(date),
      partyName: j['is_linked'] == true ? _str(j['party_name']) : null,
      truckNo: _str(j['truck_no']),
      origin: _place(r['origin']),
      destination: _place(r['destination']),
      tripId: _str(j['trip_id']),
      tripNumber: _str(j['trip_number']),
      ewbNumber: _str(j['eway_bill_number']),
      freight: Money.from(j['freight_amount']),
      documentId: _str(j['document_id']),
      status: status == null ? null : TripStatus.from(status),
    );
  }

  static List<Bilty> decodeAll(Object? data) => [
    if (data is List)
      for (final row in data) ?Bilty.fromJson(row),
  ];
}
