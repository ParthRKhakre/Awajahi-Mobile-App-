/// F-143 — one bill shared across lorries, trips or heads.
///
/// `POST /expenses/split` (createSplitExpenseSchema): one payment — date,
/// how it was paid, the total and the bill — and 2 to 20 lines, each an
/// ordinary expense with its own category, head, amount and trip or lorry.
/// The lines may add up to less than the total; the server books the rest
/// as an "Unallocated" office line. They may not add up to more.
library;

import '../../../core/money/money.dart';
import 'expense_draft.dart';

class SplitLine {
  const SplitLine({
    this.category = ExpenseCategory.truck,
    this.customCategory,
    this.subCategory,
    this.amount = Money.zero,
    this.linkId,
    this.linkLabel,
  });

  final ExpenseCategory category;

  /// A company category (F-140), which needs no trip or lorry.
  final String? customCategory;
  final String? subCategory;
  final Money amount;
  final String? linkId;
  final String? linkLabel;

  String get categoryWire => customCategory ?? category.wire;
  String get categoryLabel => customCategory ?? category.label;

  /// Trip and lorry lines must name one (the schema's refine). A line cannot
  /// be a driver advance: settling one is the web's separate flow, and the
  /// split schema does not check a driver on a line.
  bool get needsLink =>
      customCategory == null &&
      (category == ExpenseCategory.trip || category == ExpenseCategory.truck);

  bool get isEmpty =>
      amount.paise == 0 && subCategory == null && linkId == null;

  bool get isComplete =>
      amount.paise > 0 &&
      (subCategory?.trim().isNotEmpty ?? false) &&
      (!needsLink || (linkId?.isNotEmpty ?? false));

  SplitLine copyWith({
    ExpenseCategory? category,
    String? customCategory,
    bool clearCustomCategory = false,
    String? subCategory,
    bool clearSubCategory = false,
    Money? amount,
    String? linkId,
    String? linkLabel,
    bool clearLink = false,
  }) => SplitLine(
    category: category ?? this.category,
    customCategory: clearCustomCategory
        ? null
        : (customCategory ?? this.customCategory),
    subCategory: clearSubCategory ? null : (subCategory ?? this.subCategory),
    amount: amount ?? this.amount,
    linkId: clearLink ? null : (linkId ?? this.linkId),
    linkLabel: clearLink ? null : (linkLabel ?? this.linkLabel),
  );

  Map<String, dynamic> toJson({required bool hasBill}) => {
    'category': categoryWire,
    'sub_category': subCategory!.trim(),
    'amount': amount.toJson(),
    if (needsLink) category.linkField!: linkId,
    'has_bill': hasBill,
  };
}

/// The categories a line may take: everything but driver advance.
const splitLineCategories = [
  ExpenseCategory.trip,
  ExpenseCategory.truck,
  ExpenseCategory.office,
];

class SplitDraft {
  const SplitDraft({
    this.total = Money.zero,
    this.mode = PaymentMode.cash,
    this.date,
    this.lines = const [SplitLine(), SplitLine()],
    this.receiptPath,
    this.receiptMime,
  });

  static const minLines = 2;
  static const maxLines = 20;

  final Money total;
  final PaymentMode mode;
  final DateTime? date;
  final List<SplitLine> lines;
  final String? receiptPath;
  final String? receiptMime;

  bool get hasReceipt => receiptPath != null;

  /// Lines left completely blank are not sent; half-filled ones block.
  List<SplitLine> get _used => [
    for (final l in lines)
      if (!l.isEmpty) l,
  ];

  Money get allocated => Money.sum(_used.map((l) => l.amount));

  /// What the server will book as "Unallocated". Never negative here; an
  /// over-allocation is a [blocker] instead.
  Money get unallocated {
    final left = total - allocated;
    return left.paise > 0 ? left : Money.zero;
  }

  String? get blocker {
    if (total.paise <= 0) return 'Enter the bill total';
    final used = _used;
    if (used.length < minLines) return 'Fill in at least two lines';
    if (used.length > maxLines) return 'At most $maxLines lines';
    for (final (i, l) in used.indexed) {
      if (l.amount.paise <= 0) return 'Line ${i + 1}: enter the amount';
      if (!(l.subCategory?.trim().isNotEmpty ?? false)) {
        return 'Line ${i + 1}: choose the expense head';
      }
      if (l.needsLink && !(l.linkId?.isNotEmpty ?? false)) {
        return 'Line ${i + 1}: choose the ${l.category.linkLabel}';
      }
    }
    if (allocated > total) {
      return 'The lines add up to ${(allocated - total).format()} more than '
          'the bill';
    }
    return null;
  }

  bool get canSubmit => blocker == null;

  SplitDraft copyWith({
    Money? total,
    PaymentMode? mode,
    DateTime? date,
    List<SplitLine>? lines,
    String? receiptPath,
    String? receiptMime,
    bool clearReceipt = false,
  }) => SplitDraft(
    total: total ?? this.total,
    mode: mode ?? this.mode,
    date: date ?? this.date,
    lines: lines ?? this.lines,
    receiptPath: clearReceipt ? null : (receiptPath ?? this.receiptPath),
    receiptMime: clearReceipt ? null : (receiptMime ?? this.receiptMime),
  );

  SplitDraft withLine(int i, SplitLine line) =>
      copyWith(lines: [...lines]..[i] = line);

  SplitDraft addLine() => lines.length >= maxLines
      ? this
      : copyWith(lines: [...lines, const SplitLine()]);

  SplitDraft removeLine(int i) => lines.length <= minLines
      ? this
      : copyWith(lines: [...lines]..removeAt(i));

  /// Shares what is left equally over the lines with no amount yet, to the
  /// paisa, the odd paise going to the first. The common case — one diesel
  /// bill for three lorries — becomes the total and three taps.
  SplitDraft spreadRemainder() {
    final empty = [
      for (final (i, l) in lines.indexed)
        if (l.amount.paise == 0) i,
    ];
    final left = total - allocated;
    if (empty.isEmpty || left.paise <= 0) return this;
    final each = left.paise ~/ empty.length;
    var odd = left.paise - each * empty.length;
    final next = [...lines];
    for (final i in empty) {
      final p = each + (odd > 0 ? 1 : 0);
      if (odd > 0) odd--;
      next[i] = next[i].copyWith(amount: Money.fromPaise(p));
    }
    return copyWith(lines: next);
  }

  /// The body, minus `attachments`, which the outbox adds once the bill is
  /// uploaded — exactly as for a single expense.
  Map<String, dynamic> toJson() => {
    'date': (date ?? DateTime.now()).toUtc().toIso8601String(),
    'payment_mode': mode.wire,
    'mode': 'direct',
    'total_amount': total.toJson(),
    'lines': [for (final l in _used) l.toJson(hasBill: hasReceipt)],
  };

  /// "Split ₹14,200 · 3 lines" in the pending-writes list.
  String get outboxLabel => 'Split ${total.format()} · ${_used.length} lines';
}
