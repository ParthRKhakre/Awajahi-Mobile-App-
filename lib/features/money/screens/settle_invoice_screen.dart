import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/error/api_error.dart';
import '../../../core/money/money.dart';
import '../../../core/net/retry_token.dart';
import '../../../core/refresh.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/time/ist.dart';
import '../../auth/auth_controller.dart';
import '../../auth/session.dart';
import '../../capture/capture_controller.dart';
import '../../capture/models/expense_draft.dart';
import '../books_repository.dart';
import '../models/books.dart';

final _openPaymentsProvider = FutureProvider.autoDispose
    .family<List<OpenPayment>, String>(
      (ref, partyId) =>
          ref.watch(booksRepositoryProvider).openPayments(partyId),
    );

/// What a settlement of [invoice] would do, worked out the same way the
/// server checks it. Kept apart from the widget so the arithmetic is tested.
class SettlementPlan {
  SettlementPlan({
    required this.invoice,
    required this.amount,
    this.from,
    this.close = false,
  });

  final Invoice invoice;

  /// What the person typed: the payment's size for a new one, the part to
  /// apply for one already on account.
  final Money amount;

  /// The on-account payment to apply; null records a new one.
  final OpenPayment? from;
  final bool close;

  Money get owed => invoice.outstanding;

  /// Applied to the invoice. A new payment larger than what is owed applies
  /// only what is owed and leaves the rest on account.
  Money get applied {
    final cap = from == null
        ? owed.paise
        : (from!.unapplied.paise < owed.paise
              ? from!.unapplied.paise
              : owed.paise);
    return Money.fromPaise(amount.paise < cap ? amount.paise : cap);
  }

  /// Left on the customer's account after this.
  Money get leftOnAccount {
    final base = from == null ? amount.paise : from!.unapplied.paise;
    final p = base - applied.paise;
    return Money.fromPaise(p < 0 ? 0 : p);
  }

  /// Still owed after this if the invoice is not closed.
  Money get stillDue => Money.fromPaise(owed.paise - applied.paise);

  bool get canClose => invoice.canCloseShort && stillDue.paise > 0;

  /// Written off when the invoice is closed short.
  Money get writeOff => close && canClose ? stillDue : Money.zero;

  /// Why it cannot be sent yet, or null.
  String? get problem {
    if (amount.paise <= 0) return 'Enter an amount';
    final f = from;
    if (f != null && amount.paise > f.unapplied.paise) {
      return 'Only ${f.unapplied.format()} of this payment is left to apply';
    }
    if (f != null && amount.paise > owed.paise) {
      return 'Only ${owed.format()} is owed on this invoice';
    }
    return null;
  }
}

/// Apply customer money to one invoice: either a payment already held on
/// their account, or a new one recorded here and applied straight away.
///
/// Online only, like the rest of the books. A new payment is two calls —
/// the receipt, then the settlement — and if the second fails the receipt
/// stays on account, so the screen remembers it and the next tap only
/// retries the settlement.
///
/// Pops `true` once something was applied.
class SettleInvoiceScreen extends ConsumerStatefulWidget {
  const SettleInvoiceScreen({super.key, required this.invoice});

  final Invoice invoice;

  @override
  ConsumerState<SettleInvoiceScreen> createState() =>
      _SettleInvoiceScreenState();
}

class _SettleInvoiceScreenState extends ConsumerState<SettleInvoiceScreen> {
  /// The on-account payment chosen; null is "a new payment".
  OpenPayment? _from;

  /// Whether the person has picked a source yet. Until the list loads the
  /// screen does not guess for them.
  bool _sourceChosen = false;

  Money _amount = Money.zero;
  PaymentMode _mode = PaymentMode.cash;
  bool _close = false;
  ShortPaymentReason? _reason;
  bool _saving = false;

  /// Set while the receipt booked by this tap is not yet applied, so a
  /// failure can say the money is safe on account.
  bool _justBooked = false;

  final _receipt = RetryToken();
  final _settle = RetryToken();
  final _amountCtrl = TextEditingController();
  final _refCtrl = TextEditingController();
  final _noteCtrl = TextEditingController();

  Invoice get _invoice => widget.invoice;

  @override
  void initState() {
    super.initState();
    _setAmount(_invoice.outstanding);
  }

  @override
  void dispose() {
    _amountCtrl.dispose();
    _refCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  static String _plain(Money m) {
    final s = m.toJson();
    return s.endsWith('.00') ? s.substring(0, s.length - 3) : s;
  }

  void _setAmount(Money m) {
    _amount = m;
    _amountCtrl.text = m.paise > 0 ? _plain(m) : '';
  }

  void _choose(OpenPayment? p) => setState(() {
    _sourceChosen = true;
    _from = p;
    final owed = _invoice.outstanding;
    _setAmount(
      p == null
          ? owed
          : Money.fromPaise(
              p.unapplied.paise < owed.paise ? p.unapplied.paise : owed.paise,
            ),
    );
  });

  SettlementPlan get _plan => SettlementPlan(
    invoice: _invoice,
    amount: _amount,
    from: _from,
    close: _close,
  );

  String? _blocker(bool canNew) {
    if (!_sourceChosen) return 'Choose where the money came from';
    if (_from == null && !canNew) return 'Choose a payment to apply';
    final p = _plan.problem;
    if (p != null) return p;
    if (_plan.writeOff.paise > 0) {
      if (_reason == null) return 'Say why the rest is written off';
      if (_reason == ShortPaymentReason.other &&
          _noteCtrl.text.trim().isEmpty) {
        return 'Add a note for the write-off';
      }
    }
    return null;
  }

  Future<void> _save() async {
    final plan = _plan;
    final repo = ref.read(booksRepositoryProvider);
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    setState(() => _saving = true);

    var paymentId = _from?.id;
    try {
      if (paymentId == null) {
        final reference = _refCtrl.text.trim();
        final attempt = _receipt.attempt(
          [
            _invoice.partyId,
            plan.amount.paise,
            _mode.wire,
            reference,
          ].join('|'),
        );
        paymentId = await repo.recordOnAccount(
          CaptureController.paymentBody(
            partyId: _invoice.partyId,
            amountRupees: num.parse(plan.amount.toJson()),
            mode: _mode,
            date: attempt.at,
            refNo: reference,
            notes: 'Received against ${_invoice.label}',
          ),
          idempotencyKey: attempt.key,
        );
        _receipt.clear();
        // From here it is a payment on account like any other. If the
        // settlement below fails, the next tap applies this one rather than
        // booking the money a second time.
        _justBooked = true;
        _from = OpenPayment(
          id: paymentId,
          amount: plan.amount,
          settledAmount: Money.zero,
          date: attempt.at,
          mode: _mode.label,
          refNo: reference.isEmpty ? null : reference,
        );
        _sourceChosen = true;
      }

      final writeOff = plan.writeOff.paise > 0;
      final note = _noteCtrl.text.trim();
      final attempt = _settle.attempt(
        [
          paymentId,
          plan.applied.paise,
          writeOff,
          if (writeOff) _reason?.wire,
          if (writeOff) note,
        ].join('|'),
      );
      await repo.settleInvoice(
        _invoice.id,
        settlementBody(
          paymentId: paymentId,
          amount: plan.applied,
          idempotencyKey: attempt.key,
          closesInvoice: writeOff,
          writeOffReason: writeOff ? _reason : null,
          note: writeOff ? note : null,
        ),
      );
      _settle.clear();
    } on ApiError catch (e) {
      if (!mounted) return;
      final booked = _justBooked;
      _justBooked = false;
      setState(() => _saving = false);
      messenger.showSnackBar(
        SnackBar(content: Text(_failure(e, receiptBooked: booked))),
      );
      return;
    } on FormatException catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
      return;
    }

    HapticFeedback.mediumImpact();
    // Balances on the customer, the invoice and the payment all moved.
    ref.read(revalidateProvider.notifier).pingAfterWrite();
    final left = plan.leftOnAccount;
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          [
            '${plan.applied.format()} applied to ${_invoice.label}.',
            if (plan.writeOff.paise > 0)
              '${plan.writeOff.format()} written off.',
            if (left.paise > 0) '${left.format()} stays on account.',
          ].join(' '),
        ),
      ),
    );
    navigator.pop(true);
  }

  String _failure(ApiError e, {required bool receiptBooked}) {
    final lead = receiptBooked
        ? 'The payment is saved on account but was not applied. '
        : '';
    if (e.code == ApiErrorCode.timeout) {
      return '${lead}No reply from the server. It may have gone through — '
          'check the invoice before trying again.';
    }
    if (e.isTransport) {
      return '${lead}No signal. Try again when online.';
    }
    return '$lead${e.message}';
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final i = _invoice;
    final access = ref.watch(accessProvider);
    // A new payment is booked on the customer's account, so it needs one.
    final canNew =
        i.partyId != null && access.can(Res.partyPayments, Act.create);
    final canList = i.partyId != null && access.canRead(Res.partyPayments);
    final open = canList
        ? ref.watch(_openPaymentsProvider(i.partyId!))
        : const AsyncValue<List<OpenPayment>>.data([]);
    final plan = _plan;
    final blocker = _blocker(canNew);
    final loaded = open.asData?.value ?? const <OpenPayment>[];
    // A receipt booked here whose settlement failed is not in the list yet.
    final from = _from;
    final unlisted = from != null && !loaded.any((p) => p.id == from.id);

    // With nothing on account the only choice is a new payment; make it.
    final nothingOnAccount = open.hasValue && loaded.isEmpty;
    if (!_sourceChosen && canNew && nothingOnAccount) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_sourceChosen) _choose(null);
      });
    }

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Close',
          icon: const Icon(Icons.close),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text('Settle ${i.label}'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          Space.gutter,
          Space.s3,
          Space.gutter,
          Space.s8,
        ),
        children: [
          Text(
            i.partyName ?? 'Customer',
            style: t.body.copyWith(color: c.textMuted),
          ),
          Text(
            '${i.outstanding.format()} owed',
            style: t.titleM.copyWith(color: c.text).tnum,
          ),
          const SizedBox(height: Space.s5),

          Text(
            'Where did the money come from?',
            style: t.label.copyWith(color: c.textMuted),
          ),
          const SizedBox(height: 9),
          ...open.when(
            loading: () => const [
              Padding(
                padding: EdgeInsets.all(Space.s4),
                child: Center(child: CircularProgressIndicator()),
              ),
            ],
            error: (e, _) => [
              Text(
                e is ApiError && e.status == 403
                    ? "You can't see this customer's payments, so only a new "
                          'one can be applied.'
                    : "Couldn't load this customer's payments.",
                style: t.caption.copyWith(color: c.textDim),
              ),
              if (!(e is ApiError && e.status == 403))
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: () =>
                        ref.invalidate(_openPaymentsProvider(i.partyId!)),
                    child: const Text('Try again'),
                  ),
                ),
              const SizedBox(height: Space.s2),
            ],
            data: (list) => [
              for (final p in list)
                _SourceTile(
                  selected: _sourceChosen && _from?.id == p.id,
                  title: '${p.unapplied.format()} on account',
                  subtitle: [
                    if (p.date != null) shortDate(p.date!),
                    if (p.unapplied != p.amount) 'of ${p.amount.format()}',
                    ?p.mode,
                    ?p.refNo,
                    ?p.txnNo,
                  ].join('  ·  '),
                  onTap: () => _choose(p),
                ),
            ],
          ),
          if (unlisted)
            _SourceTile(
              selected: true,
              title: '${from.unapplied.format()} on account',
              subtitle: 'Just recorded, not yet applied',
              onTap: () {},
            ),
          if (canNew && !unlisted)
            _SourceTile(
              selected: _sourceChosen && _from == null,
              title: 'A new payment',
              subtitle: 'Recorded on their account and applied here',
              onTap: () => _choose(null),
            )
          else if (!canNew && nothingOnAccount)
            Text(
              'Nothing on account to apply, and your role cannot record '
              'payments.',
              style: t.caption.copyWith(color: c.textDim),
            ),

          if (_sourceChosen && (_from != null || canNew)) ...[
            const SizedBox(height: Space.s5),
            Text(
              _from == null ? 'Amount received' : 'Amount to apply',
              style: t.label.copyWith(color: c.textMuted),
            ),
            TextField(
              controller: _amountCtrl,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              style: t.display.copyWith(fontSize: 34, color: c.success).tnum,
              decoration: InputDecoration(
                prefixText: '₹ ',
                prefixStyle: t.display.copyWith(fontSize: 34, color: c.textDim),
                hintText: '0',
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                filled: false,
                contentPadding: EdgeInsets.zero,
              ),
              onChanged: (v) =>
                  setState(() => _amount = Money.tryParse(v) ?? Money.zero),
            ),
            Divider(height: Space.s4, color: c.border),

            if (_from == null) ...[
              Text('Paid by', style: t.label.copyWith(color: c.textMuted)),
              const SizedBox(height: 9),
              Wrap(
                spacing: Space.s2,
                runSpacing: Space.s2,
                children: [
                  for (final m in const [
                    PaymentMode.cash,
                    PaymentMode.upi,
                    PaymentMode.bank,
                    PaymentMode.cheque,
                  ])
                    ChoiceChip(
                      label: Text(m.label),
                      selected: m == _mode,
                      onSelected: (_) => setState(() => _mode = m),
                    ),
                ],
              ),
              const SizedBox(height: Space.s4),
              TextField(
                controller: _refCtrl,
                decoration: const InputDecoration(
                  labelText: 'Reference (optional)',
                  hintText: 'UTR, cheque number, anything',
                ),
              ),
              const SizedBox(height: Space.s4),
            ],

            if (plan.problem == null) ...[
              _Line('Applied to ${i.label}', plan.applied.format()),
              if (plan.leftOnAccount.paise > 0)
                _Line('Stays on account', plan.leftOnAccount.format()),
              if (plan.stillDue.paise > 0 && plan.writeOff.paise == 0)
                _Line('Still owed after this', plan.stillDue.format()),
              if (plan.writeOff.paise > 0)
                _Line('Written off', plan.writeOff.format()),
            ],

            if (plan.problem == null && plan.stillDue.paise > 0) ...[
              const SizedBox(height: Space.s3),
              if (plan.canClose)
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _close,
                  onChanged: (v) => setState(() => _close = v),
                  title: const Text('Close the invoice'),
                  subtitle: Text(
                    'The ${plan.stillDue.format()} not received is written '
                    'off, for TDS, a deduction or rounding.',
                    style: t.caption.copyWith(color: c.textDim),
                  ),
                )
              else
                Text(
                  'This invoice has payments on its trips, so it cannot be '
                  'closed short from the phone. Do that on the web.',
                  style: t.caption.copyWith(color: c.textDim),
                ),
              if (_close && plan.canClose) ...[
                const SizedBox(height: Space.s2),
                Wrap(
                  spacing: Space.s2,
                  runSpacing: Space.s2,
                  children: [
                    for (final r in ShortPaymentReason.values)
                      ChoiceChip(
                        label: Text(r.label),
                        selected: r == _reason,
                        onSelected: (_) => setState(() => _reason = r),
                      ),
                  ],
                ),
                const SizedBox(height: Space.s3),
                TextField(
                  controller: _noteCtrl,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    labelText: _reason == ShortPaymentReason.other
                        ? 'Note'
                        : 'Note (optional)',
                  ),
                ),
              ],
            ],
          ],
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Container(
          decoration: BoxDecoration(
            color: c.bg,
            border: Border(top: BorderSide(color: c.border)),
          ),
          padding: const EdgeInsets.fromLTRB(
            Space.gutter,
            Space.s3,
            Space.gutter,
            Space.s3,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (blocker != null) ...[
                Text(blocker, style: t.caption.copyWith(color: c.textDim)),
                const SizedBox(height: 8),
              ],
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: blocker == null && !_saving ? _save : null,
                  child: _saving
                      ? SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: c.onPrimary,
                          ),
                        )
                      : Text(
                          blocker == null
                              ? 'Apply ${plan.applied.format()}'
                              : 'Apply',
                          style: t.bodyStrong.copyWith(color: c.onPrimary),
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SourceTile extends StatelessWidget {
  const _SourceTile({
    required this.selected,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final bool selected;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s2),
      child: Material(
        color: selected ? c.tint(c.primary) : c.card,
        shape: RoundedRectangleBorder(
          borderRadius: Radii.cardBorder,
          side: BorderSide(
            color: selected ? c.primary.withValues(alpha: 0.45) : c.border,
          ),
        ),
        child: InkWell(
          borderRadius: Radii.cardBorder,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(Space.s3),
            child: Row(
              children: [
                Icon(
                  selected
                      ? Icons.radio_button_checked
                      : Icons.radio_button_unchecked,
                  size: 20,
                  color: selected ? c.primary : c.textDim,
                ),
                const SizedBox(width: Space.s3),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: t.body.copyWith(color: c.text).tnum),
                      if (subtitle.isNotEmpty)
                        Text(
                          subtitle,
                          style: t.caption.copyWith(color: c.textDim).tnum,
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Line extends StatelessWidget {
  const _Line(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(
            child: Text(label, style: t.body.copyWith(color: c.textMuted)),
          ),
          Text(value, style: t.body.copyWith(color: c.text).tnum),
        ],
      ),
    );
  }
}
