import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/error/api_error.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/time/ist.dart';
import '../../auth/auth_controller.dart';
import '../../auth/session.dart';
import '../models/money_overview.dart';
import '../money_controller.dart';

/// Everything a transaction row has no room for, and the one thing that can
/// be done to it from a phone: delete it.
///
/// Pops `true` when the row was deleted, so the list can drop it — and, for a
/// split line, every other line of its group with it.
Future<bool> showTransactionSheet(BuildContext context, Transaction tx) async {
  final deleted = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _TransactionSheet(tx: tx),
  );
  return deleted == true;
}

/// The grant a delete needs. Payments live under party_payments, not
/// expenses — a role can hold one and not the other.
String deleteResourceFor(Transaction tx) =>
    tx.kind == TxKind.payment ? Res.partyPayments : Res.expenses;

class _TransactionSheet extends ConsumerStatefulWidget {
  const _TransactionSheet({required this.tx});

  final Transaction tx;

  @override
  ConsumerState<_TransactionSheet> createState() => _TransactionSheetState();
}

class _TransactionSheetState extends ConsumerState<_TransactionSheet> {
  bool _deleting = false;

  Future<void> _delete() async {
    final tx = widget.tx;
    final split = tx.kind == TxKind.splitLine;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: ctx.colors.surface3,
        title: Text(
          split ? 'Delete the whole split?' : 'Delete this entry?',
        ),
        content: Text(
          split
              ? 'This line is part of a split payment. Every line in the '
                    'split will be deleted together, and balances '
                    'recalculated. This cannot be undone.'
              : '${tx.title} ${tx.amount.format()} will be deleted from all '
                    'records and balances recalculated. This cannot be '
                    'undone.',
          style: ctx.text.body.copyWith(color: ctx.colors.textMuted),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Keep'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: ctx.colors.danger),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _deleting = true);
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    try {
      await ref.read(moneyRepositoryProvider).deleteTransaction(tx);
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() => _deleting = false);
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
      return;
    }
    HapticFeedback.mediumImpact();
    messenger.showSnackBar(
      SnackBar(content: Text(split ? 'Split deleted.' : 'Deleted.')),
    );
    navigator.pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final tx = widget.tx;
    final bank = tx.bankAccount;
    final canDelete = ref
        .watch(accessProvider)
        .can(deleteResourceFor(tx), Act.delete);

    final rows = <(String, String)>[
      if (tx.txnNo != null) ('Ref', tx.txnNo!),
      if (tx.date != null) ('Date', longDate(tx.date!)),
      if (tx.attachedTo != null) ('For', tx.attachedTo!),
      if (tx.onAccount) ('Applied', 'On account, not yet against a trip'),
      if (tx.mode != null) ('Paid by', tx.mode!),
      if (bank != null) ...[
        ('Bank account', bank.label),
        if (bank.holderName != null) ('Holder', bank.holderName!),
        if (bank.ifsc != null) ('IFSC', bank.ifsc!),
        if (!bank.active) ('', 'This account is no longer active'),
      ],
      if (tx.refNo != null) ('Reference', tx.refNo!),
      if (tx.notes != null) ('Notes', tx.notes!),
      if (tx.kind == TxKind.splitLine) ('Split', 'One line of a split payment'),
    ];

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.85,
      ),
      decoration: BoxDecoration(
        color: c.surface3,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      ),
      padding: const EdgeInsets.fromLTRB(
        Space.gutter,
        Space.s4,
        Space.gutter,
        Space.s4,
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    tx.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: t.titleM,
                  ),
                ),
                IconButton(
                  tooltip: 'Close',
                  icon: Icon(Icons.close, size: 20, color: c.textMuted),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            Text(
              tx.incoming
                  ? tx.amount.format(signed: true)
                  : '−${tx.amount.format()}',
              style: t.display
                  .copyWith(
                    fontSize: 32,
                    color: tx.voided
                        ? c.danger
                        : (tx.incoming ? c.success : c.text),
                    decoration: tx.voided ? TextDecoration.lineThrough : null,
                  )
                  .tnum,
            ),
            if (tx.voided) ...[
              const SizedBox(height: 4),
              Text('Voided', style: t.caption.copyWith(color: c.danger)),
            ],
            const SizedBox(height: Space.s4),
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  children: [
                    for (final (label, value) in rows)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 7),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SizedBox(
                              width: 108,
                              child: Text(
                                label,
                                style: t.label.copyWith(color: c.textDim),
                              ),
                            ),
                            Expanded(
                              child: Text(
                                value,
                                style: t.body.copyWith(color: c.text).tnum,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ),
            if (canDelete) ...[
              const SizedBox(height: Space.s4),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: c.danger,
                    side: BorderSide(color: c.danger.withValues(alpha: 0.45)),
                  ),
                  onPressed: _deleting ? null : _delete,
                  icon: _deleting
                      ? SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: c.danger,
                          ),
                        )
                      : const Icon(Icons.delete_outline, size: 18),
                  label: Text(
                    tx.kind == TxKind.splitLine
                        ? 'Delete whole split'
                        : 'Delete',
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
