import 'package:awajahi/features/trips/models/bilty.dart';
import 'package:awajahi/features/trips/models/trip.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Bilty.fromJson', () {
    test('a linked row: route as {city}, status read', () {
      final b = Bilty.fromJson({
        'bilty_id': 'TRIP-BILTY-TRP-1',
        'lr': '4417',
        'date': '2026-10-01T00:00:00.000Z',
        'party_name': 'Shree Cement',
        'truck_no': 'MH40AB1234',
        'route': {
          'origin': {'city': 'Nagpur'},
          'destination': 'Raipur',
        },
        'trip_id': 'TRP-1',
        'trip_number': 'T-0179',
        'eway_bill_number': null,
        'freight_amount': 52000,
        'document_id': null,
        'is_linked': true,
        'status': 2,
      })!;
      expect(b.lr, '4417');
      expect(b.linked, isTrue);
      expect(b.route, 'Nagpur  →  Raipur');
      expect(b.status, TripStatus.inTransit);
      expect(b.freight.paise, 5200000);
      expect(b.documentId, isNull);
    });

    test('a standalone paper: dashes are no value', () {
      final b = Bilty.fromJson({
        'bilty_id': 'DOC-9',
        'lr': 'scan_0012.pdf',
        'party_name': 'Standalone Consignment',
        'truck_no': '—',
        'route': {'origin': '—', 'destination': '—'},
        'trip_id': null,
        'freight_amount': 0,
        'document_id': 'DOC-9',
        'is_linked': false,
        'status': null,
      })!;
      expect(b.linked, isFalse);
      expect(b.truckNo, isNull);
      expect(b.partyName, isNull);
      expect(b.route, '');
      expect(b.status, isNull);
    });

    test('a row with no id is dropped', () {
      expect(
        Bilty.decodeAll([
          {'lr': '1'},
          null,
          'x',
        ]),
        isEmpty,
      );
    });
  });

  test('search matches LR, customer, lorry and e-way bill', () {
    final b = Bilty.fromJson({
      'bilty_id': 'X',
      'lr': '4417',
      'party_name': 'Shree Cement',
      'truck_no': 'MH40AB1234',
      'eway_bill_number': '331009876543',
      'is_linked': true,
    })!;
    expect(b.matches('441'), isTrue);
    expect(b.matches('shree'), isTrue);
    expect(b.matches('mh40'), isTrue);
    expect(b.matches('9876'), isTrue);
    expect(b.matches('  '), isTrue);
    expect(b.matches('ultratech'), isFalse);
  });
}
