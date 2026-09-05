import 'package:awajahi/features/challan/models/challan.dart';
import 'package:flutter_test/flutter_test.dart';

/// Ordering for the two challan lists. Both are grouped or flattened views of
/// the same cached truck payload, so the sort has to reach into the challan
/// rows without losing the grouping the unpaid list depends on.

Map<String, dynamic> _challan({
  required String number,
  required Object amount,
  String status = 'Unpaid',
  String? date,
}) => {
  'challan_number': number,
  'amount': amount,
  'status': status,
  'offense': 'Overspeeding',
  'date': ?date,
};

TruckChallans _truck(
  String truckNo,
  List<Map<String, dynamic>> challans, {
  Object? pendingAmount,
}) => TruckChallans.fromTruckJson({
  'truck_no': truckNo,
  'data': {
    'chassis': 'X',
    'engine': 'Y',
    'challan_last_checked': DateTime.now().toUtc().toIso8601String(),
    'challan_pending_count': challans
        .where((c) => c['status'] == 'Unpaid')
        .length,
    'challan_total_pending_amount': pendingAmount ?? 0,
    'challans': challans,
  },
});

void main() {
  group('unpaid ordering', () {
    final big = _truck('MH 12 AB 1234', [
      _challan(number: 'A1', amount: 10000, date: '01/08/2026'),
    ], pendingAmount: 10000);
    final small = _truck('AA 01 ZZ 0001', [
      _challan(number: 'B1', amount: 500, date: '02/01/2026'),
    ], pendingAmount: 500);
    final undated = _truck('ZZ 99 ZZ 9999', [
      _challan(number: 'C1', amount: 700),
    ], pendingAmount: 700);

    final summary = FleetChallanSummary.from([small, big, undated]);

    test('amount is the default and puts the most owed first', () {
      expect(
        summary.withPendingSorted(ChallanSort.amount).first.truckNo,
        'MH 12 AB 1234',
      );
      expect(
        summary.withPendingSorted(ChallanSort.amount).map((t) => t.truckNo),
        summary.withPending.map((t) => t.truckNo),
      );
    });

    test('oldest reaches into the challans, not the lorry total', () {
      // The smallest debt carries the oldest offence, so this must not agree
      // with the amount ordering.
      expect(
        summary.withPendingSorted(ChallanSort.oldest).first.truckNo,
        'AA 01 ZZ 0001',
      );
    });

    test('a lorry with no dated challan sorts last, never first', () {
      expect(
        summary.withPendingSorted(ChallanSort.oldest).last.truckNo,
        'ZZ 99 ZZ 9999',
      );
      expect(
        summary.withPendingSorted(ChallanSort.newest).last.truckNo,
        'ZZ 99 ZZ 9999',
      );
    });

    test('lorry orders by plate', () {
      expect(
        summary
            .withPendingSorted(ChallanSort.lorry)
            .map((t) => t.truckNo)
            .toList(),
        ['AA 01 ZZ 0001', 'MH 12 AB 1234', 'ZZ 99 ZZ 9999'],
      );
    });

    test('sorting never changes which lorries are in the list', () {
      for (final s in ChallanSort.values) {
        expect(summary.withPendingSorted(s), hasLength(3), reason: s.name);
      }
    });
  });

  group('paid ordering', () {
    final t1 = _truck('MH 12 AB 1234', [
      _challan(
        number: 'P1',
        amount: 300,
        status: 'Disposed',
        date: '01/03/2026',
      ),
    ]);
    final t2 = _truck('AA 01 ZZ 0001', [
      _challan(
        number: 'P2',
        amount: 9000,
        status: 'Disposed',
        date: '15/07/2026',
      ),
    ]);
    final summary = FleetChallanSummary.from([t1, t2]);

    test('newest is the default and matches allPaid', () {
      expect(
        summary.allPaidSorted(ChallanSort.newest).map((r) => r.$2.number),
        summary.allPaid.map((r) => r.$2.number),
      );
      expect(summary.allPaidSorted(ChallanSort.newest).first.$2.number, 'P2');
    });

    test('oldest reverses it', () {
      expect(summary.allPaidSorted(ChallanSort.oldest).first.$2.number, 'P1');
    });

    test('amount orders by the challan, highest first', () {
      expect(summary.allPaidSorted(ChallanSort.amount).first.$2.number, 'P2');
    });

    test('lorry orders by plate', () {
      expect(
        summary.allPaidSorted(ChallanSort.lorry).first.$1.truckNo,
        'AA 01 ZZ 0001',
      );
    });
  });
}
