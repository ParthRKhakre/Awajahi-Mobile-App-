import '../../../core/money/money.dart';
import 'money_overview.dart';

/// F-146 — one of the company's bank accounts, as the Bank accounts screen
/// manages it.
///
/// The full account number never leaves this object: it is masked for every
/// label, nothing here is written to the cache, and the edit form does not
/// fill it in — a new number is sent only when one is typed.
class BankAccount {
  const BankAccount({
    required this.id,
    required this.holderName,
    required this.bankName,
    required this.accountNumber,
    required this.ifsc,
    this.branch,
    this.openingBalance = Money.zero,
    this.currentBalance = Money.zero,
    this.closingBalance = Money.zero,
    this.active = true,
    this.isDefault = false,
  });

  final String id;
  final String holderName;
  final String bankName;
  final String accountNumber;
  final String ifsc;
  final String? branch;

  /// Typed in by hand on the web and here. Nothing on the server moves them
  /// when money goes through the account, so the screen calls them what the
  /// owner last entered rather than a live balance.
  final Money openingBalance;
  final Money currentBalance;
  final Money closingBalance;
  final bool active;
  final bool isDefault;

  String get maskedNumber =>
      BankAccountSummary.maskAccountNumber(accountNumber);

  /// "HDFC Bank ••1234".
  String get label {
    final digits = maskedNumber.replaceAll('•', '');
    return digits.isEmpty ? bankName : '$bankName ••$digits';
  }

  static BankAccount? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = _str(j['bank_account_id']);
    if (id == null) return null;
    return BankAccount(
      id: id,
      holderName: _str(j['account_holder_name']) ?? '',
      bankName: _str(j['bank_name']) ?? 'Bank account',
      accountNumber: _str(j['account_number']) ?? '',
      ifsc: _str(j['ifsc_code']) ?? '',
      branch: _str(j['branch']),
      openingBalance: _money(j['opening_balance']),
      currentBalance: _money(j['current_balance']),
      closingBalance: _money(j['closing_balance']),
      active: j['is_active'] != false,
      isDefault: j['is_default'] == true,
    );
  }

  static String? _str(Object? v) {
    final s = v?.toString().trim();
    return s == null || s.isEmpty ? null : s;
  }

  static Money _money(Object? v) {
    try {
      return v == null ? Money.zero : Money.from(v);
    } on FormatException {
      return Money.zero;
    }
  }
}

/// The checks `BankAccountController` makes, run before sending so the form
/// can say which field is wrong.
abstract final class BankAccountRules {
  /// Four letters, a zero, six letters or digits — as the server checks it.
  static final ifscPattern = RegExp(r'^[A-Z]{4}0[A-Z0-9]{6}$');

  static String? required(String? v) =>
      (v ?? '').trim().isEmpty ? 'Required' : null;

  static String? ifsc(String? v) {
    final s = (v ?? '').trim().toUpperCase();
    if (s.isEmpty) return 'Required';
    return ifscPattern.hasMatch(s) ? null : 'Like HDFC0001234';
  }

  /// Digits only, 6 to 18 of them — every Indian bank's numbers fit. The
  /// server takes any text; this catches a pasted IFSC or a stray space.
  static String? accountNumber(String? v, {required bool editing}) {
    final s = (v ?? '').replaceAll(' ', '');
    if (s.isEmpty) return editing ? null : 'Required';
    if (!RegExp(r'^\d{6,18}$').hasMatch(s)) return '6 to 18 digits';
    return null;
  }

  static String? balance(String? v) {
    final s = (v ?? '').trim();
    if (s.isEmpty) return null;
    return Money.tryParse(s) == null ? 'Not an amount' : null;
  }
}

/// What the form holds. Balances are text so a blank stays blank.
class BankAccountDraft {
  const BankAccountDraft({
    required this.holderName,
    required this.bankName,
    required this.accountNumber,
    required this.ifsc,
    this.branch = '',
    this.openingBalance = '',
    this.currentBalance = '',
    this.closingBalance = '',
  });

  final String holderName;
  final String bankName;

  /// Empty on an edit means "keep the number on file".
  final String accountNumber;
  final String ifsc;
  final String branch;
  final String openingBalance;
  final String currentBalance;
  final String closingBalance;
}

num _rupees(String typed) {
  final m = Money.tryParse(typed) ?? Money.zero;
  return m.paise % 100 == 0 ? m.paise ~/ 100 : m.paise / 100;
}

/// The body for `POST /bank-accounts` (when [original] is null) or for
/// `PATCH /bank-accounts/:id` — only what changed, so an edit that touches
/// the branch does not resend the account number.
///
/// Balances go in rupees, as plain numbers: the server stores them that way
/// (`Number(opening_balance) || 0`), unlike the rest of the books.
Map<String, Object?> bankAccountBody(
  BankAccountDraft d, {
  BankAccount? original,
}) {
  final number = d.accountNumber.replaceAll(' ', '');
  final ifsc = d.ifsc.trim().toUpperCase();
  final fields = <String, Object?>{
    'account_holder_name': d.holderName.trim(),
    'bank_name': d.bankName.trim(),
    if (number.isNotEmpty) 'account_number': number,
    'ifsc_code': ifsc,
    'branch': d.branch.trim(),
    'opening_balance': _rupees(d.openingBalance),
    'current_balance': _rupees(d.currentBalance),
    'closing_balance': _rupees(d.closingBalance),
  };
  if (original == null) return fields;

  final was = <String, Object?>{
    'account_holder_name': original.holderName,
    'bank_name': original.bankName,
    'account_number': original.accountNumber,
    'ifsc_code': original.ifsc,
    'branch': original.branch ?? '',
    'opening_balance': _rupees(original.openingBalance.toJson()),
    'current_balance': _rupees(original.currentBalance.toJson()),
    'closing_balance': _rupees(original.closingBalance.toJson()),
  };
  return {
    for (final e in fields.entries)
      if (was[e.key] != e.value) e.key: e.value,
  };
}

/// Default first, then active ones by bank, then the switched-off ones.
List<BankAccount> sortAccounts(Iterable<BankAccount> all) {
  int rank(BankAccount a) => a.isDefault && a.active ? 0 : (a.active ? 1 : 2);
  return [...all]..sort((a, b) {
    final r = rank(a).compareTo(rank(b));
    return r != 0
        ? r
        : a.bankName.toLowerCase().compareTo(b.bankName.toLowerCase());
  });
}
