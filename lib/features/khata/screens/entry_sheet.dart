import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/error/api_error.dart';
import '../../../core/refresh.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/time/ist.dart';
import '../../auth/auth_controller.dart';
import '../../auth/session.dart';
import '../khata_controller.dart';
import '../models/shop.dart';

/// One ledger line in full, and the one thing a phone can do to it: delete it.
///
/// Pops `true` when the line was deleted.
Future<bool> showShopEntrySheet(BuildContext context, ShopEntry entry) async {
  final deleted = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _EntrySheet(entry: entry),
  );
  return deleted == true;
}

/// What deleting [entry] will do besides removing the line, in the order an
/// owner would be surprised by it.
String deleteConsequences(ShopEntry entry) {
  if (entry.isCredit) {
    return '${entry.amount.format()} comes off what you owe this shop. This '
        'cannot be undone.';
  }
  return [
    '${entry.amount.format()} goes back onto what you owe this shop.',
    if (entry.relatedSettlementId != null)
      'The credit it paid off is marked unpaid again.',
    if (entry.bookedAsExpense)
      'The matching expense in your books is voided too.'
    else if (entry.mayHaveBookedExpense)
      'If it was also booked as a truck expense, that expense is voided too.',
    'This cannot be undone.',
  ].join(' ');
}

class _EntrySheet extends ConsumerStatefulWidget {
  const _EntrySheet({required this.entry});

  final ShopEntry entry;

  @override
  ConsumerState<_EntrySheet> createState() => _EntrySheetState();
}

class _EntrySheetState extends ConsumerState<_EntrySheet> {
  bool _deleting = false;

  Future<void> _delete() async {
    final e = widget.entry;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: ctx.colors.surface3,
        title: Text(
          e.isCredit ? 'Delete this credit?' : 'Delete this payment?',
        ),
        content: Text(
          deleteConsequences(e),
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
    final bool expenseLeft;
    try {
      expenseLeft = await ref
          .read(khataRepositoryProvider)
          .deleteEntry(e.shopId, e.accountId);
    } on ApiError catch (err) {
      if (!mounted) return;
      setState(() => _deleting = false);
      messenger.showSnackBar(SnackBar(content: Text(err.message)));
      return;
    }
    HapticFeedback.mediumImpact();
    // A deleted payment voids an expense and moves two balances, so every
    // cached read is now known-stale — the same signal a drained outbox sends.
    ref.read(revalidateProvider.notifier).pingAfterWrite();
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          expenseLeft
              ? 'Deleted. More than one expense matched this payment, so '
                    'none was voided. Void the right one in Transactions.'
              : 'Deleted.',
        ),
        duration: Duration(seconds: expenseLeft ? 8 : 4),
      ),
    );
    navigator.pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final e = widget.entry;
    final canDelete = ref.watch(accessProvider).can(Res.shopKhata, Act.delete);
    final blocked = e.deleteBlockedReason;

    final rows = <(String, String)>[
      ('Type', e.kind.label),
      if (e.date != null) ('Date', longDate(e.date!)),
      if (e.isPayment && e.paymentMode != null)
        ('Paid by', e.paymentMode!.label),
      if (e.referenceNo != null) ('Reference', e.referenceNo!),
      if (e.lorryNumber != null) ('Lorry', e.lorryNumber!),
      if (e.isCredit) ('Settled', e.settlement.label),
      if (e.isCredit && e.settledAmount.paise > 0)
        ('Paid so far', e.settledAmount.format()),
      if (e.bookedAsExpense) ('In books', 'Also recorded as an expense'),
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
                    e.reason ?? e.kind.label,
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
              e.amount.format(),
              style: t.display
                  .copyWith(
                    fontSize: 32,
                    color: e.isPayment ? c.success : c.text,
                  )
                  .tnum,
            ),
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
              if (blocked != null) ...[
                Text(blocked, style: t.caption.copyWith(color: c.textMuted)),
                const SizedBox(height: Space.s2),
              ],
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: c.danger,
                    side: BorderSide(color: c.danger.withValues(alpha: 0.45)),
                  ),
                  onPressed: _deleting || blocked != null ? null : _delete,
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
                  label: const Text('Delete'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
