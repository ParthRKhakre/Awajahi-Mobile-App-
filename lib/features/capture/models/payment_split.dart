import '../../../core/money/money.dart';
import '../../trips/models/trip.dart';

/// One customer payment spread across several of their trips —
/// `POST /payments/split`, which books one PartyPayment per trip under a
/// shared `SPLIT-PAY-` group.
///
/// The server's rules, which this mirrors so a bad split never leaves the
/// phone:
///
/// * at least two lines;
/// * every line's trip belongs to the customer named on the payment, or the
///   request fails with "Selected party does not match the trip's party";
/// * the lines add up to the total (it allows 5 paise either way; this
///   allows none, because a person can always make them match exactly).
///
/// It also drops lines of zero silently while still counting them in
/// `split_line_count`, so a zero line is refused here rather than sent.

/// Fills each line up to what its trip still owes, in the order the trips
/// were added, and puts whatever is left on the last line.
///
/// This is how a lump sum is usually meant: clear the trips in order, and any
/// extra is the customer paying ahead on the latest one. A line can come out
/// at zero when the money runs out early; [splitProblem] then says so rather
/// than sending it.
List<Money> autoAllocate(Money total, List<Money> owed) {
  if (owed.isEmpty) return const [];
  var left = total.paise < 0 ? 0 : total.paise;
  final out = <Money>[];
  for (var i = 0; i < owed.length; i++) {
    final last = i == owed.length - 1;
    final cap = owed[i].paise < 0 ? 0 : owed[i].paise;
    final take = last ? left : (cap < left ? cap : left);
    out.add(Money.fromPaise(take));
    left -= take;
  }
  return out;
}

/// What is wrong with a split, worded for the person, or null if it can be
/// sent.
String? splitProblem({
  required Money total,
  required List<Trip> trips,
  required List<Money> shares,
}) {
  if (trips.length < 2) return 'Add at least two trips';
  if (total.paise <= 0) return 'Enter an amount';
  final party = trips.first.party?.id;
  if (party == null || party.isEmpty) {
    return "This trip has no customer, so it can't be split";
  }
  if (trips.any((t) => t.party?.id != party)) {
    return 'Every trip has to be for the same customer';
  }
  if (trips.map((t) => t.id).toSet().length != trips.length) {
    return 'The same trip is in twice';
  }
  if (shares.any((s) => s.paise <= 0)) return 'Every trip needs an amount';

  final sum = shares.fold<int>(0, (a, s) => a + s.paise);
  final gap = total.paise - sum;
  if (gap > 0) return '${Money.fromPaise(gap).format()} still to share out';
  if (gap < 0) return '${Money.fromPaise(-gap).format()} more than received';
  return null;
}

/// The body for `POST /payments/split`. Amounts in rupees, as numbers, like
/// every other payment endpoint.
Map<String, dynamic> splitPaymentBody({
  required String partyId,
  required Money total,
  required List<Trip> trips,
  required List<Money> shares,
  required String paymentType,
  required DateTime date,
  String? refNo,
  String? notes,
}) => {
  'party_id': partyId,
  'total_amount': total.paise / 100,
  'payment_type': paymentType,
  'date': date.toUtc().toIso8601String(),
  if (refNo != null && refNo.trim().isNotEmpty) 'ref_no': refNo.trim(),
  if (notes != null && notes.trim().isNotEmpty) 'notes': notes.trim(),
  'splits': [
    for (var i = 0; i < trips.length; i++)
      {'trip_id': trips[i].id, 'amount': shares[i].paise / 100},
  ],
};
