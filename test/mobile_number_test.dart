import 'package:awajahi/features/auth/mobile_number.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('an Indian mobile number from however it was pasted', () {
    test('a plain ten digits is kept', () {
      expect(indianMobileDigits('9876543210'), '9876543210');
    });

    test('the country code is dropped, not the last digits', () {
      // digitsOnly + first ten used to make this 9198765432.
      expect(indianMobileDigits('+91 98765 43210'), '9876543210');
      expect(indianMobileDigits('919876543210'), '9876543210');
      expect(indianMobileDigits('+91-98765-43210'), '9876543210');
    });

    test('a trunk zero is dropped', () {
      expect(indianMobileDigits('09876543210'), '9876543210');
      expect(indianMobileDigits('091 98765 43210'), '9876543210');
    });

    test('a ten-digit number starting with 91 is untouched', () {
      expect(indianMobileDigits('9198765432'), '9198765432');
    });

    test('partial input stays partial while typing', () {
      expect(indianMobileDigits('98765'), '98765');
      expect(indianMobileDigits(''), '');
    });
  });
}
