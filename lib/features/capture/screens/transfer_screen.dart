import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/error/api_error.dart';
import '../../../core/money/money.dart';
import '../../../core/net/retry_token.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../money/models/money_overview.dart';
import '../../money/money_controller.dart';
import '../capture_controller.dart';
import '../models/expense_draft.dart';

/// Money moved between two of the company's own accounts — a contra entry.
///
/// `POST /expenses/contra` books it as a pair: out of one account, into the
/// other, linked by a `CONTRA-` split group so deleting either removes both.
/// Neither leg is income or spend, which is the whole reason it is not just
/// two ordinary entries.
///
/// Online only. The account list is not cached (it carries full numbers) and
/// the entry is never queued. A second tap after a timeout reuses the first
/// tap's idempotency key and date ([RetryToken]), so a backend that honours
/// the key does not book the move twice.
class TransferScreen extends ConsumerStatefulWidget {
  const TransferScreen({super.key});

  @override
  ConsumerState<TransferScreen> createState() => _TransferScreenState();
}

final _accountsProvider = FutureProvider.autoDispose<List<BankAccountSummary>>(
  (ref) => ref.watch(moneyRepositoryProvider).bankAccounts(),
);

/// A transfer between accounts goes by bank rail; cash between two bank
/// accounts is a withdrawal and a deposit, not one of these.
const _modes = [PaymentMode.bank, PaymentMode.upi, PaymentMode.cheque];

class _TransferScreenState extends ConsumerState<TransferScreen> {
  BankAccountSummary? _from;
  BankAccountSummary? _to;
  Money _amount = Money.zero;
  PaymentMode _mode = PaymentMode.bank;
  bool _saving = false;
  final _retry = RetryToken();

  final _notes = TextEditingController();

  @override
  void dispose() {
    _notes.dispose();
    super.dispose();
  }

  bool get _canSave =>
      _from != null && _to != null && _from!.id != _to!.id && _amount.paise > 0;

  String get _missing {
    if (_from == null) return 'Choose where it came from';
    if (_to == null) return 'Choose where it went';
    if (_from!.id == _to!.id) return 'Pick two different accounts';
    return 'Enter an amount';
  }

  Future<void> _save() async {
    if (!_canSave || _saving) return;
    setState(() => _saving = true);

    final messenger = ScaffoldMessenger.of(context);
    final attempt = _retry.attempt(
      [
        _from!.id,
        _to!.id,
        _amount.paise,
        _mode.wire,
        _notes.text.trim(),
      ].join('|'),
    );
    final err = await ref
        .read(captureControllerProvider)
        .recordContra(
          fromAccountId: _from!.id,
          toAccountId: _to!.id,
          amountRupees: _amount.paise / 100,
          mode: _mode,
          date: attempt.at,
          notes: _notes.text,
          idempotencyKey: attempt.key,
        );

    if (!mounted) return;
    if (err != null) {
      setState(() => _saving = false);
      messenger.showSnackBar(SnackBar(content: Text(err.message)));
      return;
    }
    HapticFeedback.mediumImpact();
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          'Moved ${_amount.format()} from ${_from!.label} to ${_to!.label}.',
        ),
      ),
    );
    context.pop();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final accounts = ref.watch(_accountsProvider);

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Close',
          icon: const Icon(Icons.close),
          onPressed: () => context.pop(),
        ),
        title: const Text('Move money'),
      ),
      body: accounts.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        // A 403 is the server's role check, not the network: retrying will
        // not help, so it gets no button.
        error: (e, _) => e is ApiError && e.status == 403
            ? const _Message(
                text:
                    "Your role can't use the company's bank accounts. "
                    'Ask the owner if you need to move money.',
              )
            : _Message(
                text: "Couldn't load your bank accounts. This needs signal.",
                onRetry: () => ref.invalidate(_accountsProvider),
              ),
        data: (list) => list.length < 2
            ? _Message(
                text: list.isEmpty
                    ? 'No bank accounts set up yet. Add them on the web, '
                          'then come back.'
                    : 'Moving money needs two accounts, and only one is '
                          'set up. Add another on the web.',
              )
            : _form(context, list, c, t),
      ),
      bottomNavigationBar:
          accounts.valueOrNull == null || accounts.valueOrNull!.length < 2
          ? null
          : SafeArea(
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
                    if (!_canSave) ...[
                      Text(
                        _missing,
                        style: t.caption.copyWith(color: c.textDim),
                      ),
                      const SizedBox(height: 8),
                    ],
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        onPressed: _canSave && !_saving ? _save : null,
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
                                'Move money',
                                style: t.bodyStrong.copyWith(
                                  color: c.onPrimary,
                                ),
                              ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
    );
  }

  Widget _form(
    BuildContext context,
    List<BankAccountSummary> list,
    AppColors c,
    AppText t,
  ) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(
        Space.gutter,
        Space.s3,
        Space.gutter,
        Space.s8,
      ),
      children: [
        TextField(
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          style: t.display.copyWith(fontSize: 40, color: c.text).tnum,
          decoration: InputDecoration(
            prefixText: '₹ ',
            prefixStyle: t.display.copyWith(fontSize: 40, color: c.textDim),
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
        Divider(height: Space.s5, color: c.border),

        Text('From', style: t.label.copyWith(color: c.textMuted)),
        const SizedBox(height: 9),
        _AccountField(
          value: _from,
          hint: 'Where the money left',
          accounts: list,
          onPicked: (a) => setState(() => _from = a),
        ),
        const SizedBox(height: Space.s4),
        Text('To', style: t.label.copyWith(color: c.textMuted)),
        const SizedBox(height: 9),
        _AccountField(
          value: _to,
          hint: 'Where it arrived',
          accounts: list,
          // The other side is offered but marked, rather than hidden: hiding
          // it makes the list jump under the thumb after the first pick.
          disabledId: _from?.id,
          onPicked: (a) => setState(() => _to = a),
        ),

        const SizedBox(height: Space.s5),
        Text('How', style: t.label.copyWith(color: c.textMuted)),
        const SizedBox(height: 9),
        Wrap(
          spacing: Space.s2,
          runSpacing: Space.s2,
          children: [
            for (final m in _modes)
              ChoiceChip(
                label: Text(m.label),
                selected: m == _mode,
                onSelected: (_) => setState(() => _mode = m),
              ),
          ],
        ),

        const SizedBox(height: Space.s5),
        Row(
          children: [
            Text('Note', style: t.label.copyWith(color: c.textMuted)),
            const SizedBox(width: 6),
            Text('optional', style: t.caption.copyWith(color: c.textDim)),
          ],
        ),
        const SizedBox(height: 9),
        TextField(
          controller: _notes,
          decoration: const InputDecoration(
            hintText: 'Left blank, it says which account it went to',
          ),
        ),
      ],
    );
  }
}

class _AccountField extends StatelessWidget {
  const _AccountField({
    required this.value,
    required this.hint,
    required this.accounts,
    required this.onPicked,
    this.disabledId,
  });

  final BankAccountSummary? value;
  final String hint;
  final List<BankAccountSummary> accounts;
  final ValueChanged<BankAccountSummary> onPicked;
  final String? disabledId;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () async {
        final picked = await showModalBottomSheet<BankAccountSummary>(
          context: context,
          backgroundColor: c.surface3,
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
          ),
          builder: (ctx) => SafeArea(
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.symmetric(vertical: Space.s3),
              children: [
                for (final a in accounts)
                  ListTile(
                    enabled: a.id != disabledId,
                    title: Text(a.label),
                    subtitle: a.holderName == null ? null : Text(a.holderName!),
                    trailing: a.id == disabledId
                        ? Text(
                            'Moving from',
                            style: t.caption.copyWith(color: c.textDim),
                          )
                        : null,
                    onTap: () => Navigator.of(ctx).pop(a),
                  ),
              ],
            ),
          ),
        );
        if (picked != null) onPicked(picked);
      },
      child: Container(
        height: 52,
        padding: const EdgeInsets.symmetric(horizontal: Space.s4),
        decoration: BoxDecoration(
          color: c.surface1,
          borderRadius: Radii.controlBorder,
          border: Border.all(color: c.border),
        ),
        child: Row(
          children: [
            Icon(Icons.account_balance_outlined, size: 18, color: c.textDim),
            const SizedBox(width: Space.s3),
            Expanded(
              child: Text(
                value?.label ?? hint,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.body.copyWith(
                  color: value == null ? c.textDim : c.text,
                ),
              ),
            ),
            Icon(Icons.expand_more, size: 20, color: c.textDim),
          ],
        ),
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.text, this.onRetry});

  final String text;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(Space.gutter),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              text,
              textAlign: TextAlign.center,
              style: t.body.copyWith(color: c.textMuted),
            ),
            if (onRetry != null) ...[
              const SizedBox(height: Space.s4),
              OutlinedButton(
                onPressed: onRetry,
                child: const Text('Try again'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
