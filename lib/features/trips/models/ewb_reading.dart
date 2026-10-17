/// F-142 — what `POST /tools/ocr/ewb` read off an e-way bill.
///
/// The server sends the photo or PDF to its AI (LLMService
/// `extractEwayBillFromImage` / `FromText`) and answers with whatever it
/// found. Nothing is saved on the server; the reading only fills the form.
library;

import '../../../core/time/ist.dart';
import 'trip_draft.dart';

class EwbReading {
  const EwbReading({
    this.number,
    this.validUntil,
    this.from,
    this.to,
    this.confidence = 0,
  });

  static const nothing = EwbReading();

  /// Twelve digits, or null when the AI found no whole number.
  final String? number;

  /// End of the day the bill is valid until, local time.
  final DateTime? validUntil;
  final String? from;
  final String? to;

  /// 0 to 1, as the AI rated itself.
  final double confidence;

  bool get isEmpty => number == null && validUntil == null;

  /// Below this the form says to check the reading against the paper.
  static const sureEnough = 0.7;

  bool get isSure => confidence >= sureEnough;

  static EwbReading fromJson(Object? j) {
    if (j is! Map) return nothing;
    String? s(String k) {
      final v = j[k]?.toString().trim();
      return (v == null || v.isEmpty || v == 'null') ? null : v;
    }

    // "1234 5678 9012" and "EWB No. 123456789012" both happen; only a whole
    // twelve-digit number is a number.
    final digits = (s('eway_bill_number') ?? '').replaceAll(RegExp(r'\D'), '');
    final d = DateTime.tryParse(s('validity_date') ?? '');
    return EwbReading(
      number: digits.length == 12 ? digits : null,
      validUntil: d == null ? null : DateTime(d.year, d.month, d.day, 23, 59),
      from: s('source'),
      to: s('destination'),
      confidence: (j['confidence'] as num?)?.toDouble() ?? 0,
    );
  }
}

/// Lays [r] over [d]: the number and validity fill only if still empty, so
/// nothing typed is overwritten (the web's rule). Returns the draft and the
/// sentence to show.
(TripDraft, String) fillFromEwb(TripDraft d, EwbReading r) {
  if (r.isEmpty) {
    return (
      d,
      "Couldn't read the number off it. Type it in — the paper will still "
          'be filed on the trip.',
    );
  }
  var next = d;
  final filled = <String>[];
  if (r.number != null && d.ewayBillNumber.isEmpty) {
    next = next.copyWith(ewayBillNumber: r.number);
    filled.add('number');
  }
  if (r.validUntil != null && d.ewbValidityDate == null) {
    next = next.copyWith(ewbValidityDate: r.validUntil);
    filled.add('validity');
  }
  final what = [
    if (r.number != null) 'e-way bill ${groupEwb(r.number!)}',
    if (r.validUntil != null) 'valid until ${longDate(r.validUntil!)}',
  ].join(', ');
  if (filled.isEmpty) return (next, 'Read $what. Kept what you typed.');
  return (next, 'Read $what.${r.isSure ? '' : ' Check it against the paper.'}');
}

/// "1234 5678 9012", as it is printed on the bill.
String groupEwb(String digits) => digits.length == 12
    ? '${digits.substring(0, 4)} ${digits.substring(4, 8)} ${digits.substring(8)}'
    : digits;
