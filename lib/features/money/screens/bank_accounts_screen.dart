import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/error/api_error.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../ui/widgets/states.dart';
import '../../auth/auth_controller.dart';
import '../money_controller.dart';
import '../models/bank_account.dart';

/// Every bank account, switched-off ones too. Fetched each time the screen
/// opens and never cached, for the reason MoneyRepository.bankAccounts gives.
final bankAccountListProvider = FutureProvider.autoDispose<List<BankAccount>>(
  (ref) => ref.watch(moneyRepositoryProvider).allBankAccounts(),
);

/// F-146 — the web's Money → Bank accounts.
///
/// Anyone who may see bank details may open it; adding, editing, switching
/// off and choosing the default need [SessionAccess.canManageBankAccounts].
class BankAccountsScreen extends ConsumerWidget {
  const BankAccountsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final manage = ref.watch(accessProvider).canManageBankAccounts;
    final list = ref.watch(bankAccountListProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Bank accounts')),
      floatingActionButton: manage
          ? FloatingActionButton.extended(
              onPressed: () => _openForm(context, ref, null),
              icon: const Icon(Icons.add),
              label: const Text('Add account'),
            )
          : null,
      body: list.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => ErrorState(
          message: e is ApiError && e.isTransport
              ? 'No signal'
              : "Couldn't load the accounts",
          detail: e is ApiError && !e.isTransport ? e.message : null,
          onRetry: () => ref.invalidate(bankAccountListProvider),
        ),
        data: (accounts) => accounts.isEmpty
            ? EmptyState(
                icon: Icons.account_balance_outlined,
                title: 'No bank accounts yet',
                body: manage
                    ? 'Add the accounts money moves through, so payments and '
                          'transfers can say which one.'
                    : 'Nobody has added one. The owner or the accountant can.',
              )
            : RefreshIndicator(
                onRefresh: () => ref.refresh(bankAccountListProvider.future),
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(
                    Space.s4,
                    Space.s4,
                    Space.s4,
                    96,
                  ),
                  children: [
                    for (final a in accounts)
                      _AccountCard(
                        account: a,
                        manage: manage,
                        onEdit: () => _openForm(context, ref, a),
                      ),
                  ],
                ),
              ),
      ),
    );
  }
}

Future<void> _openForm(
  BuildContext context,
  WidgetRef ref,
  BankAccount? original,
) async {
  final saved = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    builder: (_) => BankAccountForm(original: original),
  );
  if (saved == true) {
    ref.invalidate(bankAccountListProvider);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(original == null ? 'Account added.' : 'Saved.')),
      );
    }
  }
}

class _AccountCard extends ConsumerStatefulWidget {
  const _AccountCard({
    required this.account,
    required this.manage,
    required this.onEdit,
  });

  final BankAccount account;
  final bool manage;
  final VoidCallback onEdit;

  @override
  ConsumerState<_AccountCard> createState() => _AccountCardState();
}

class _AccountCardState extends ConsumerState<_AccountCard> {
  bool _busy = false;

  Future<void> _run(Future<void> Function() call, String done) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      await call();
      ref.invalidate(bankAccountListProvider);
      messenger.showSnackBar(SnackBar(content: Text(done)));
    } on ApiError catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            e.isTransport ? 'No signal. Nothing changed.' : e.message,
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _toggleActive() async {
    final a = widget.account;
    if (a.active) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Switch off ${a.label}?'),
          content: Text(
            [
              'It stops appearing when payments and transfers ask which '
                  'account. Past entries keep it.',
              if (a.isDefault)
                'It is the default account — choose another default '
                    'afterwards.',
            ].join('\n\n'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Switch off'),
            ),
          ],
        ),
      );
      if (ok != true) return;
    }
    final repo = ref.read(moneyRepositoryProvider);
    await _run(
      () => repo.updateBankAccount(a.id, {'is_active': !a.active}),
      a.active ? 'Switched off.' : 'Switched on.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final a = widget.account;
    final muted = !a.active;

    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s3),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(Space.s4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.account_balance_outlined,
                    size: 20,
                    color: muted ? c.textDim : c.primary,
                  ),
                  const SizedBox(width: Space.s3),
                  Expanded(
                    child: Text(
                      a.label,
                      style: t.bodyStrong.copyWith(
                        color: muted ? c.textMuted : c.text,
                      ),
                    ),
                  ),
                  if (a.isDefault && a.active) _Pill('Default', c.primary),
                  if (muted) _Pill('Switched off', c.textDim),
                ],
              ),
              const SizedBox(height: Space.s2),
              Text(
                [
                  a.holderName,
                  a.ifsc,
                  ?a.branch,
                ].where((s) => s.isNotEmpty).join(' · '),
                style: t.caption.copyWith(color: c.textMuted),
              ),
              const SizedBox(height: Space.s3),
              Row(
                children: [
                  _Figure('Opening', a.openingBalance.format()),
                  _Figure('Current', a.currentBalance.format()),
                  _Figure('Closing', a.closingBalance.format()),
                ],
              ),
              if (widget.manage) ...[
                const SizedBox(height: Space.s2),
                Wrap(
                  spacing: Space.s2,
                  children: [
                    TextButton.icon(
                      onPressed: _busy ? null : widget.onEdit,
                      icon: const Icon(Icons.edit_outlined, size: 18),
                      label: const Text('Edit'),
                    ),
                    if (a.active && !a.isDefault)
                      TextButton.icon(
                        onPressed: _busy
                            ? null
                            : () => _run(
                                () => ref
                                    .read(moneyRepositoryProvider)
                                    .setDefaultBankAccount(a.id),
                                '${a.label} is now the default.',
                              ),
                        icon: const Icon(Icons.star_outline, size: 18),
                        label: const Text('Make default'),
                      ),
                    TextButton.icon(
                      onPressed: _busy ? null : _toggleActive,
                      icon: Icon(
                        a.active
                            ? Icons.block_outlined
                            : Icons.check_circle_outline,
                        size: 18,
                      ),
                      label: Text(a.active ? 'Switch off' : 'Switch on'),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill(this.text, this.color);

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      margin: const EdgeInsets.only(left: Space.s2),
      padding: const EdgeInsets.symmetric(horizontal: Space.s2, vertical: 2),
      decoration: BoxDecoration(
        color: c.tint(color),
        borderRadius: BorderRadius.circular(99),
      ),
      child: Text(text, style: context.text.caption.copyWith(color: color)),
    );
  }
}

class _Figure extends StatelessWidget {
  const _Figure(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: t.caption.copyWith(color: c.textDim)),
          Text(value, style: t.body.copyWith(color: c.text)),
        ],
      ),
    );
  }
}

/// Add or edit, in a sheet. Returns true once the server has it.
class BankAccountForm extends ConsumerStatefulWidget {
  const BankAccountForm({super.key, this.original});

  final BankAccount? original;

  @override
  ConsumerState<BankAccountForm> createState() => _BankAccountFormState();
}

class _BankAccountFormState extends ConsumerState<BankAccountForm> {
  final _form = GlobalKey<FormState>();
  late final _holder = TextEditingController(text: widget.original?.holderName);
  late final _bank = TextEditingController(text: widget.original?.bankName);
  final _number = TextEditingController();
  late final _ifsc = TextEditingController(text: widget.original?.ifsc);
  late final _branch = TextEditingController(text: widget.original?.branch);
  late final _opening = TextEditingController(
    text: _amount(widget.original?.openingBalance.toJson()),
  );
  late final _current = TextEditingController(
    text: _amount(widget.original?.currentBalance.toJson()),
  );
  late final _closing = TextEditingController(
    text: _amount(widget.original?.closingBalance.toJson()),
  );
  bool _saving = false;
  String? _error;

  static String _amount(String? wire) {
    if (wire == null || wire == '0.00') return '';
    return wire.endsWith('.00') ? wire.substring(0, wire.length - 3) : wire;
  }

  @override
  void dispose() {
    for (final c in [
      _holder,
      _bank,
      _number,
      _ifsc,
      _branch,
      _opening,
      _current,
      _closing,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    if (!(_form.currentState?.validate() ?? false)) return;
    final original = widget.original;
    final body = bankAccountBody(
      BankAccountDraft(
        holderName: _holder.text,
        bankName: _bank.text,
        accountNumber: _number.text,
        ifsc: _ifsc.text,
        branch: _branch.text,
        openingBalance: _opening.text,
        currentBalance: _current.text,
        closingBalance: _closing.text,
      ),
      original: original,
    );
    if (original != null && body.isEmpty) {
      Navigator.pop(context, false);
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final repo = ref.read(moneyRepositoryProvider);
    try {
      if (original == null) {
        await repo.createBankAccount(body);
      } else {
        await repo.updateBankAccount(original.id, body);
      }
      if (mounted) Navigator.pop(context, true);
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e.isTransport ? 'No signal. Nothing was saved.' : e.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final editing = widget.original != null;
    final money = <TextInputFormatter>[
      FilteringTextInputFormatter.allow(RegExp(r'[0-9.\-]')),
    ];

    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Form(
        key: _form,
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(Space.s4, 0, Space.s4, Space.s4),
          children: [
            Text(
              editing ? 'Edit ${widget.original!.label}' : 'Add a bank account',
              style: t.titleM.copyWith(color: c.text),
            ),
            const SizedBox(height: Space.s4),
            TextFormField(
              controller: _holder,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                labelText: 'Account holder name',
                hintText: 'As the bank has it',
              ),
              validator: BankAccountRules.required,
            ),
            const SizedBox(height: Space.s3),
            TextFormField(
              controller: _bank,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                labelText: 'Bank',
                hintText: 'HDFC Bank',
              ),
              validator: BankAccountRules.required,
            ),
            const SizedBox(height: Space.s3),
            TextFormField(
              key: const Key('bank-number'),
              controller: _number,
              keyboardType: TextInputType.number,
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp(r'[0-9 ]')),
              ],
              decoration: InputDecoration(
                labelText: editing ? 'New account number' : 'Account number',
                helperText: editing
                    ? 'On file: ${widget.original!.maskedNumber}. Leave '
                          'blank to keep it.'
                    : null,
              ),
              validator: (v) =>
                  BankAccountRules.accountNumber(v, editing: editing),
            ),
            const SizedBox(height: Space.s3),
            TextFormField(
              controller: _ifsc,
              textCapitalization: TextCapitalization.characters,
              maxLength: 11,
              inputFormatters: [
                FilteringTextInputFormatter.allow(RegExp('[A-Za-z0-9]')),
                TextInputFormatter.withFunction(
                  (_, v) => v.copyWith(text: v.text.toUpperCase()),
                ),
              ],
              decoration: const InputDecoration(
                labelText: 'IFSC',
                hintText: 'HDFC0001234',
                counterText: '',
              ),
              validator: BankAccountRules.ifsc,
            ),
            const SizedBox(height: Space.s3),
            TextFormField(
              controller: _branch,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Branch (optional)'),
            ),
            const SizedBox(height: Space.s4),
            Text(
              'Balances are what you type here — entries do not move them.',
              style: t.caption.copyWith(color: c.textMuted),
            ),
            const SizedBox(height: Space.s2),
            Row(
              children: [
                for (final (label, ctrl) in [
                  ('Opening ₹', _opening),
                  ('Current ₹', _current),
                  ('Closing ₹', _closing),
                ]) ...[
                  Expanded(
                    child: TextFormField(
                      controller: ctrl,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                        signed: true,
                      ),
                      inputFormatters: money,
                      decoration: InputDecoration(labelText: label),
                      validator: BankAccountRules.balance,
                    ),
                  ),
                  if (label != 'Closing ₹') const SizedBox(width: Space.s2),
                ],
              ],
            ),
            if (_error case final e?) ...[
              const SizedBox(height: Space.s3),
              Text(e, style: t.body.copyWith(color: c.danger)),
            ],
            const SizedBox(height: Space.s4),
            FilledButton(
              onPressed: _saving ? null : _save,
              child: _saving
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text(editing ? 'Save changes' : 'Add account'),
            ),
          ],
        ),
      ),
    );
  }
}
