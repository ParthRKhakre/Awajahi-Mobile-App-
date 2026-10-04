import '../../../core/money/money.dart';
import '../../../core/time/ist.dart';
import '../../capture/models/expense_draft.dart';

/// Phase 13 — Munshi, the book-keeper you can talk to.
///
/// `/api/munshi` has three endpoints: `counts`, `ask` (a question, answered
/// against the tenant's own data) and `upload` (a receipt photo or PDF, read
/// and turned into a proposed expense).
///
/// ## Munshi never writes anything
///
/// This is the single most important fact about the feature and the thing the
/// screen is built around. `askMunshi` and `uploadReceipt` both end in
/// `res.json({ type, text, action })` — they **propose**. No expense exists
/// until this app posts one to `/api/expenses` itself. So every action arrives
/// as a card with an explicit button, never as a done deal, and the button is
/// the ordinary capture path through the outbox.
///
/// ## The reply envelope is its own shape
///
/// Flat `{type, text, action}` on success and flat `{error}` on failure — no
/// `success` key either way, unlike every other controller. [ApiError] copes
/// because it decides by inspecting the value rather than trusting the key,
/// and munshi's `error` is always prose.
library;

/// What Munshi wants to do next.
enum MunshiIntent {
  /// A proposed expense, ready to confirm.
  addExpense('add_expense'),

  /// A bank statement was recognised. There is no importer on the phone —
  /// `bulkUpload` and `quickUpload` are desktop flows — so this is reported
  /// honestly rather than rendered as a card that cannot do anything.
  importBankStatement('import_bank_statement'),

  /// Something the server grew after this build shipped.
  unknown('');

  const MunshiIntent(this.wire);

  final String wire;

  static MunshiIntent parse(Object? raw) {
    final s = raw?.toString();
    for (final i in MunshiIntent.values) {
      if (i.wire == s && i != MunshiIntent.unknown) return i;
    }
    return MunshiIntent.unknown;
  }
}

String? _strOrNull(Object? v) {
  final s = v?.toString().trim();
  return (s == null || s.isEmpty) ? null : s;
}

/// A receipt the server has already stored.
///
/// `uploadReceipt` PUTs the bytes to S3 before it answers, and hands back the
/// key. So confirming the expense must pass this through rather than uploading
/// anything: the photo is already there, and re-sending it would both waste a
/// fuel stop's data and orphan the first copy.
class ProposedAttachment {
  const ProposedAttachment({required this.s3Key, required this.fileType});

  final String s3Key;
  final String fileType;

  factory ProposedAttachment.fromJson(Map<dynamic, dynamic> j) =>
      ProposedAttachment(
        s3Key: j['s3_key']?.toString() ?? '',
        fileType: j['file_type']?.toString() ?? 'image/jpeg',
      );

  bool get isUsable => s3Key.isNotEmpty;

  Map<String, dynamic> toJson() => {'s3_key': s3Key, 'file_type': fileType};
}

/// An expense Munshi is offering to record.
///
/// Field names are the `Expense` model's, because that is what the confirm
/// posts. The underscore-prefixed ones are display labels the server attaches
/// for exactly this screen — `_truck_no`, `_trip_label`, `_driver_name`,
/// `_party_name` — and they are never sent back.
class ProposedExpense {
  const ProposedExpense({
    required this.amount,
    required this.category,
    required this.subCategory,
    required this.mode,
    this.transactionType = 'debit',
    this.date,
    this.truckId,
    this.tripId,
    this.driverId,
    this.partyId,
    this.notes,
    this.vendorName,
    this.truckNo,
    this.tripLabel,
    this.driverName,
    this.partyName,
    this.attachment,
  });

  final Money amount;
  final ExpenseCategory category;
  final String subCategory;
  final PaymentMode mode;

  /// `debit` for money out, `credit` for money in. Munshi can propose either —
  /// which is why this does not go through [ExpenseDraft], whose `toJson`
  /// hardcodes `debit`.
  final String transactionType;

  final DateTime? date;
  final String? truckId;
  final String? tripId;
  final String? driverId;
  final String? partyId;
  final String? notes;
  final String? vendorName;

  final String? truckNo;
  final String? tripLabel;
  final String? driverName;
  final String? partyName;
  final ProposedAttachment? attachment;

  bool get isIncome => transactionType == 'credit';

  /// The id the category's `.refine` requires, or null when it has none.
  String? get linkId => switch (category) {
    ExpenseCategory.trip => tripId,
    ExpenseCategory.truck => truckId,
    ExpenseCategory.driverAdvance => driverId,
    ExpenseCategory.office => null,
  };

  /// What the link is called on screen, resolved to a name where the server
  /// gave one.
  String? get linkLabel => switch (category) {
    ExpenseCategory.trip => tripLabel ?? tripId,
    ExpenseCategory.truck => truckNo ?? truckId,
    ExpenseCategory.driverAdvance => driverName ?? driverId,
    ExpenseCategory.office => null,
  };

  /// Whether `POST /api/expenses` would accept this.
  ///
  /// The Zod schema `.refine`s that a trip expense names a trip, a truck
  /// expense a truck and a driver advance a driver. Munshi's server-side
  /// enrichment tries to fill those in — resolving a plate to a `truck_id`,
  /// adopting the only active trip — and it can legitimately come up empty:
  /// a diesel bill for a lorry with no running trip has nothing to attach to.
  ///
  /// Checked here so the card can say what is missing, rather than queueing a
  /// write that is a guaranteed 400 an hour later.
  bool get isPostable =>
      amount.paise > 0 &&
      subCategory.trim().isNotEmpty &&
      (!category.needsLink || (linkId?.isNotEmpty ?? false));

  /// What to tell the user when it is not.
  String? get blocker {
    if (amount.paise <= 0) return 'No amount was read from this.';
    if (subCategory.trim().isEmpty) return 'No category was worked out.';
    if (category.needsLink && (linkId?.isNotEmpty ?? false) == false) {
      return switch (category) {
        ExpenseCategory.trip =>
          'A trip expense has to name a trip, and no running trip matched.',
        ExpenseCategory.truck =>
          'A lorry expense has to name a lorry, and none matched.',
        ExpenseCategory.driverAdvance =>
          'A driver advance has to name a driver, and none matched.',
        ExpenseCategory.office => null,
      };
    }
    return null;
  }

  /// The `POST /api/expenses` body.
  ///
  /// `attachments` is set here rather than left to the outbox: the outbox
  /// fills that field after it has presigned and uploaded a **local** file,
  /// and this receipt is already on S3.
  Map<String, dynamic> toJson() => {
    'amount': amount.toJson(),
    'date': apiDate(date),
    'category': category.wire,
    'sub_category': subCategory.trim(),
    'payment_mode': mode.wire,
    'transaction_type': transactionType,
    if (category.linkField != null) category.linkField!: linkId,
    if (partyId != null && partyId!.isNotEmpty) 'party_id': partyId,
    if (vendorName != null) 'vendor_name': vendorName,
    if (notes != null && notes!.trim().isNotEmpty) 'notes': notes!.trim(),
    'has_bill': attachment?.isUsable ?? false,
    if (attachment?.isUsable ?? false) 'attachments': [attachment!.toJson()],
  };

  String get outboxLabel => '$subCategory ${amount.format()}';

  ProposedExpense copyWith({Money? amount, DateTime? date, String? subCategory}) =>
      ProposedExpense(
        amount: amount ?? this.amount,
        category: category,
        subCategory: subCategory ?? this.subCategory,
        mode: mode,
        transactionType: transactionType,
        date: date ?? this.date,
        truckId: truckId,
        tripId: tripId,
        driverId: driverId,
        partyId: partyId,
        notes: notes,
        vendorName: vendorName,
        truckNo: truckNo,
        tripLabel: tripLabel,
        driverName: driverName,
        partyName: partyName,
        attachment: attachment,
      );

  static ExpenseCategory _category(Object? raw) {
    final s = raw?.toString();
    for (final c in ExpenseCategory.values) {
      if (c.wire == s) return c;
    }
    return ExpenseCategory.office;
  }

  static PaymentMode _mode(Object? raw) {
    final s = raw?.toString();
    for (final m in PaymentMode.values) {
      if (m.wire == s) return m;
    }
    return PaymentMode.cash;
  }

  factory ProposedExpense.fromJson(Map<dynamic, dynamic> j) => ProposedExpense(
    // The LLM is told "no symbols", and the server does not re-check. A string
    // that slipped through still has to decode rather than crash the chat.
    amount: Money.from(j['amount']),
    category: _category(j['category']),
    subCategory: j['sub_category']?.toString() ?? '',
    mode: _mode(j['payment_mode']),
    transactionType: j['transaction_type']?.toString() == 'credit'
        ? 'credit'
        : 'debit',
    date: DateTime.tryParse(j['date']?.toString() ?? '')?.toUtc(),
    truckId: _strOrNull(j['truck_id']),
    tripId: _strOrNull(j['trip_id']),
    driverId: _strOrNull(j['driver_id']),
    partyId: _strOrNull(j['party_id']),
    notes: _strOrNull(j['notes']),
    vendorName: _strOrNull(j['vendor_name']),
    truckNo: _strOrNull(j['_truck_no']),
    tripLabel: _strOrNull(j['_trip_label']),
    driverName: _strOrNull(j['_driver_name']),
    partyName: _strOrNull(j['_party_name']),
    attachment: j['_attachment'] is Map
        ? ProposedAttachment.fromJson(j['_attachment'] as Map)
        : null,
  );
}

class MunshiAction {
  const MunshiAction({
    required this.intent,
    this.expense,
    this.confidence,
  });

  final MunshiIntent intent;
  final ProposedExpense? expense;

  /// 0–100, and **only on an uploaded receipt**. `askMunshi` returns no
  /// confidence at all, so a typed request has none rather than a made-up
  /// hundred.
  final int? confidence;

  bool get isExpense =>
      intent == MunshiIntent.addExpense && expense != null;

  /// Worth flagging to the reader. The server multiplies the model's own
  /// figure by 100 and defaults it to 0.8 when the model gave none, so
  /// anything under about three-quarters means "check this".
  bool get isUncertain => confidence != null && confidence! < 75;

  factory MunshiAction.fromJson(Map<dynamic, dynamic> j) => MunshiAction(
    intent: MunshiIntent.parse(j['intent']),
    confidence: (j['confidence'] as num?)?.toInt(),
    expense: j['expense'] is Map
        ? ProposedExpense.fromJson(j['expense'] as Map)
        : null,
  );
}

/// One reply from `ask` or `upload`.
class MunshiReply {
  const MunshiReply({required this.text, this.action});

  final String text;
  final MunshiAction? action;

  bool get hasAction => action != null;

  factory MunshiReply.fromJson(Map<dynamic, dynamic> j) {
    final action = j['action'] is Map
        ? MunshiAction.fromJson(j['action'] as Map)
        : null;
    return MunshiReply(
      // `text` is promised to be non-empty and defaults to 'Done.' server
      // side, but a 200 with nothing in it should still read as something.
      text: j['text']?.toString().trim().isNotEmpty == true
          ? j['text'].toString().trim()
          // `type` is only ever 'answer' or 'action', so this is the last
          // resort rather than a case anyone should see.
          : 'I had nothing to say to that.',
      // An action block with `type: 'answer'` is not honoured: the server
      // nulls the action itself in that case, and trusting the block over the
      // type would surface a card the server had already decided against.
      action: j['type']?.toString() == 'action' ? action : null,
    );
  }
}

/// Who said what, in order.
enum TurnAuthor { you, munshi }

class MunshiTurn {
  const MunshiTurn({
    required this.author,
    required this.text,
    this.reply,
    this.imagePath,
    this.failed = false,
    this.recorded = false,
  });

  final TurnAuthor author;
  final String text;

  /// Present on a Munshi turn, absent on yours.
  final MunshiReply? reply;

  /// A local path, so a sent receipt stays visible in the thread.
  final String? imagePath;

  final bool failed;

  /// Set once the proposal behind this turn has been queued, so the card
  /// stops offering a button that would post it twice.
  final bool recorded;

  MunshiTurn asRecorded() => MunshiTurn(
    author: author,
    text: text,
    reply: reply,
    imagePath: imagePath,
    failed: failed,
    recorded: true,
  );
}
