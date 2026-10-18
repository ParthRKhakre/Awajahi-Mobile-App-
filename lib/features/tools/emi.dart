import 'dart:math' as math;

import '../../core/money/money.dart';

/// F-156 — the web's EMI calculator maths (emi-calculator/lib/calculations.js),
/// line for line, so a quote worked out on the phone and on the web gives
/// the same EMI to the paisa.

double round2(double n) => (n * 100).roundToDouble() / 100;

double reducingEmi(double principal, double annualRate, int months) {
  if (principal <= 0 || annualRate < 0 || months <= 0) return 0;
  if (annualRate == 0) return principal / months;
  final r = annualRate / 12 / 100;
  final f = math.pow(1 + r, months);
  return principal * r * f / (f - 1);
}

/// Interest on the whole amount for the whole term, split evenly.
double flatEmi(double principal, double annualRate, int months) {
  if (principal <= 0 || annualRate < 0 || months <= 0) return 0;
  final interest = principal * (annualRate / 100) * (months / 12);
  return (principal + interest) / months;
}

/// The reducing rate that gives the same EMI as a flat one — what a "9%
/// flat" quote really costs. Bisection between 0% and 60%, as the web.
double flatToReducing(double flatRate, int months) {
  if (flatRate <= 0 || months <= 0) return 0;
  const p = 100000.0;
  final target = flatEmi(p, flatRate, months);
  var low = 0.0, high = 60.0, best = flatRate;
  for (var i = 0; i < 100; i++) {
    final mid = (low + high) / 2;
    final e = reducingEmi(p, mid, months);
    if ((e - target).abs() < 0.001) {
      best = mid;
      break;
    }
    if (e > target) {
      high = mid;
    } else {
      low = mid;
    }
    best = mid;
  }
  return round2(best);
}

enum RateType {
  reducing('reducing', 'Reducing'),
  flat('flat', 'Flat');

  const RateType(this.wire, this.label);
  final String wire;
  final String label;

  static RateType from(Object? v) =>
      v?.toString() == 'flat' ? RateType.flat : RateType.reducing;
}

/// The model's asset types, as the web's picker lists them.
const loanAssets = <(String, String)>[
  ('truck', 'Truck'),
  ('trailer', 'Trailer'),
  ('tipper', 'Tipper'),
  ('tanker', 'Tanker'),
  ('pickup', 'Pickup'),
  ('lcv', 'LCV'),
  ('bus', 'Bus'),
  ('crane', 'Crane'),
  ('excavator', 'Excavator'),
  ('loader', 'Loader'),
  ('jcb', 'JCB'),
  ('forklift', 'Forklift'),
];

class LoanResult {
  const LoanResult({
    required this.emi,
    required this.totalInterest,
    required this.totalPayable,
    this.reducingEquivalent,
  });

  final Money emi;
  final Money totalInterest;
  final Money totalPayable;

  /// For a flat quote, the reducing rate it equals.
  final double? reducingEquivalent;
}

/// One year of the schedule: what was paid, and what is still owed.
typedef ScheduleYear = ({
  int year,
  Money principal,
  Money interest,
  Money balance,
});

class LoanQuote {
  const LoanQuote({
    this.lender = '',
    this.asset = 'truck',
    this.amount = 0,
    this.rateType = RateType.reducing,
    this.rate = 0,
    this.months = 0,
  });

  final String lender;
  final String asset;

  /// Rupees.
  final double amount;
  final RateType rateType;
  final double rate;
  final int months;

  bool get valid => amount > 0 && rate >= 0 && months > 0;

  LoanQuote copyWith({
    String? lender,
    String? asset,
    double? amount,
    RateType? rateType,
    double? rate,
    int? months,
  }) => LoanQuote(
    lender: lender ?? this.lender,
    asset: asset ?? this.asset,
    amount: amount ?? this.amount,
    rateType: rateType ?? this.rateType,
    rate: rate ?? this.rate,
    months: months ?? this.months,
  );

  /// The web's calculateSummary: EMI and total rounded to the paisa, the
  /// interest never below zero.
  LoanResult? get result {
    if (!valid) return null;
    final emi = rateType == RateType.flat
        ? flatEmi(amount, rate, months)
        : reducingEmi(amount, rate, months);
    final total = emi * months;
    return LoanResult(
      emi: _rs(round2(emi)),
      totalInterest: _rs(math.max(0, round2(total - amount))),
      totalPayable: _rs(round2(total)),
      reducingEquivalent: rateType == RateType.flat
          ? flatToReducing(rate, months)
          : null,
    );
  }

  /// Year by year. A flat loan is shown on its reducing equivalent, as the
  /// web does — the real split of principal and interest, not the flat
  /// fiction that every month pays the same interest.
  List<ScheduleYear> get byYear {
    if (!valid) return const [];
    final rate = rateType == RateType.flat
        ? flatToReducing(this.rate, months)
        : this.rate;
    final emi = reducingEmi(amount, rate, months);
    final r = rate / 12 / 100;
    var balance = amount;
    final out = <ScheduleYear>[];
    var p = 0.0, i = 0.0;
    for (var m = 1; m <= months; m++) {
      final interest = balance * r;
      final principal = m == months ? balance : emi - interest;
      balance = math.max(0, balance - principal);
      p += round2(principal);
      i += round2(interest);
      if (m % 12 == 0 || m == months) {
        out.add((
          year: (m + 11) ~/ 12,
          principal: _rs(round2(p)),
          interest: _rs(round2(i)),
          balance: _rs(round2(balance)),
        ));
        p = 0;
        i = 0;
      }
    }
    return out;
  }

  /// What `POST /calculations` stores, as the web's SaveModal sends it.
  Map<String, Object?> body({String name = '', String notes = ''}) {
    final r = result!;
    return {
      'name': name,
      'lender': lender,
      'asset_type': asset,
      'asset_custom_label': '',
      'loan_amount': amount,
      'rate_type': rateType.wire,
      'rate_pct': rate,
      'tenure_months': months,
      'emi': _wire(r.emi),
      'total_interest': _wire(r.totalInterest),
      'total_payable': _wire(r.totalPayable),
      'reducing_equivalent_pct': r.reducingEquivalent,
      if (notes.isNotEmpty) 'notes': notes,
    };
  }

  static LoanQuote fromJson(Map<dynamic, dynamic> j) => LoanQuote(
    lender: j['lender']?.toString() ?? '',
    asset: j['asset_type']?.toString() ?? 'truck',
    amount: _num(j['loan_amount']),
    rateType: RateType.from(j['rate_type']),
    rate: _num(j['rate_pct']),
    months: _num(j['tenure_months']).round(),
  );
}

Money _rs(double rupees) => Money.fromPaise((rupees * 100).round());

num _wire(Money m) => m.paise % 100 == 0 ? m.paise ~/ 100 : m.paise / 100;

double _num(Object? v) {
  if (v is Map && v[r'$numberDecimal'] != null) v = v[r'$numberDecimal'];
  if (v is num) return v.toDouble();
  return double.tryParse('$v') ?? 0;
}

/// One row of `GET /calculations`: a single saved quote, or a comparison
/// of several saved together.
class SavedLoan {
  const SavedLoan({
    required this.id,
    required this.quotes,
    this.name = '',
    this.comparisonId,
    this.at,
  });

  /// The calculation id; for a comparison, its first quote's.
  final String id;
  final String name;
  final String? comparisonId;
  final List<({String id, LoanQuote quote})> quotes;
  final DateTime? at;

  bool get isComparison => comparisonId != null;

  static List<SavedLoan> decodeAll(Object? data) {
    if (data is! List) return const [];
    final out = <SavedLoan>[];
    for (final row in data) {
      if (row is! Map) continue;
      final at = DateTime.tryParse(row['created_at']?.toString() ?? '');
      if (row['is_comparison'] == true) {
        final qs = [
          if (row['quotes'] case final List list)
            for (final q in list)
              if (q is Map && q['calculation_id'] != null)
                (
                  id: q['calculation_id'].toString(),
                  quote: LoanQuote.fromJson(q),
                ),
        ];
        if (qs.isEmpty) continue;
        out.add(
          SavedLoan(
            id: qs.first.id,
            comparisonId: row['comparison_id']?.toString(),
            quotes: qs,
            at: at,
          ),
        );
      } else if (row['calculation_id'] != null) {
        final id = row['calculation_id'].toString();
        out.add(
          SavedLoan(
            id: id,
            name: row['name']?.toString() ?? '',
            quotes: [(id: id, quote: LoanQuote.fromJson(row))],
            at: at,
          ),
        );
      }
    }
    return out;
  }
}
