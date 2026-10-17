import 'package:awajahi/features/trips/models/ewb_reading.dart';
import 'package:awajahi/features/trips/models/trip_draft.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('EwbReading.fromJson, as /tools/ocr/ewb answers', () {
    test('a clean reading', () {
      final r = EwbReading.fromJson({
        'eway_bill_number': '1234 5678 9012',
        'validity_date': '2026-10-20',
        'source': 'Nagpur, Maharashtra',
        'destination': 'Raipur, Chhattisgarh',
        'confidence': 0.92,
      });
      expect(r.number, '123456789012');
      expect(r.validUntil, DateTime(2026, 10, 20, 23, 59));
      expect(r.from, 'Nagpur, Maharashtra');
      expect(r.isSure, isTrue);
    });

    test('a part number is no number', () {
      final r = EwbReading.fromJson({
        'eway_bill_number': '1234 5678',
        'confidence': 0.3,
      });
      expect(r.number, isNull);
      expect(r.isEmpty, isTrue);
    });

    test("the server's own failure reads as nothing", () {
      expect(
        EwbReading.fromJson({'confidence': 0, 'error': 'vision down'}).isEmpty,
        isTrue,
      );
      expect(EwbReading.fromJson(null).isEmpty, isTrue);
    });
  });

  group('fillFromEwb', () {
    final reading = EwbReading.fromJson({
      'eway_bill_number': '123456789012',
      'validity_date': '2026-10-20',
      'confidence': 0.9,
    });

    test('fills the empty fields and says what it read', () {
      final (d, said) = fillFromEwb(const TripDraft(), reading);
      expect(d.ewayBillNumber, '123456789012');
      expect(d.ewbValidityDate, DateTime(2026, 10, 20, 23, 59));
      expect(said, 'Read e-way bill 1234 5678 9012, valid until 20 Oct 2026.');
    });

    test('never overwrites what was typed', () {
      final typed = TripDraft(
        ewayBillNumber: '999999999999',
        ewbValidityDate: DateTime(2026, 10, 25),
      );
      final (d, said) = fillFromEwb(typed, reading);
      expect(d.ewayBillNumber, '999999999999');
      expect(d.ewbValidityDate, DateTime(2026, 10, 25));
      expect(said, endsWith('Kept what you typed.'));
    });

    test('an unsure reading asks to be checked', () {
      final unsure = EwbReading.fromJson({
        'eway_bill_number': '123456789012',
        'confidence': 0.4,
      });
      final (_, said) = fillFromEwb(const TripDraft(), unsure);
      expect(said, endsWith('Check it against the paper.'));
    });

    test('nothing read leaves the form and says to type it', () {
      final (d, said) = fillFromEwb(const TripDraft(), EwbReading.nothing);
      expect(d.ewayBillNumber, '');
      expect(said, startsWith("Couldn't read the number"));
    });
  });

  test('the attached paper is never part of the create body', () {
    final d = TripDraft(
      partyId: 'P-1',
      startDate: DateTime(2026, 10, 18),
      truckNo: 'MH40AB1234',
      ewbFilePath: '/tmp/ewb.jpg',
      ewbFileMime: 'image/jpeg',
    );
    final body = d.toJson();
    expect(body.keys.where((k) => k.contains('file')), isEmpty);
    expect(d.copyWith(clearEwbFile: true).ewbFilePath, isNull);
  });
}
