import 'package:flutter/services.dart';

/// The ten digits of an Indian mobile number, from however it was typed or
/// pasted.
///
/// A number copied from WhatsApp or a contact card arrives as
/// `+91 98765 43210`, `091-98765-43210` or `09876543210`. Keeping only digits
/// and the first ten turned the first of those into `9198765432` — a wrong
/// number, accepted without complaint, and an OTP sent to a stranger. The
/// country code and trunk zero are dropped first, and only when what is left
/// is longer than ten digits, so a real number that happens to start with 91
/// is untouched.
String indianMobileDigits(String raw) {
  var d = raw.replaceAll(RegExp(r'\D'), '');
  if (d.length > 10 && d.startsWith('0')) d = d.substring(1);
  if (d.length > 10 && d.startsWith('91')) d = d.substring(2);
  if (d.length > 10 && d.startsWith('0')) d = d.substring(1);
  return d.length > 10 ? d.substring(0, 10) : d;
}

/// Applies [indianMobileDigits] as the field changes, so a paste lands as the
/// number it was.
class IndianMobileFormatter extends TextInputFormatter {
  const IndianMobileFormatter();

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final digits = indianMobileDigits(newValue.text);
    if (digits == newValue.text) return newValue;
    return TextEditingValue(
      text: digits,
      selection: TextSelection.collapsed(offset: digits.length),
    );
  }
}
