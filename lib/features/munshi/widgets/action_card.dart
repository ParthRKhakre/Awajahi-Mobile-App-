import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/time/ist.dart';
import '../../auth/auth_controller.dart';
import '../../auth/session.dart';
import '../../capture/models/expense_draft.dart';
import '../models/munshi.dart';

/// What Munshi is offering to do, and the button that does it.
///
/// The card exists because nothing has happened yet. `askMunshi` and
/// `uploadReceipt` both end at `res.json(...)` — they read, they propose, and
/// they write nothing. So this is a form that has been filled in for you, and
/// it is laid out as one: the figures are all visible before the button, and
/// the button says what it will do.
class MunshiActionCard extends ConsumerWidget {
  const MunshiActionCard({
    super.key,
    required this.action,
    required this.recorded,
    required this.onRecord,
  });

  final MunshiAction action;
  final bool recorded;
  final VoidCallback onRecord;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (action.intent == MunshiIntent.importBankStatement) {
      return const _BankStatementNote();
    }

    final expense = action.expense;
    if (expense == null || action.intent == MunshiIntent.unknown) {
      return const SizedBox.shrink();
    }

    final c = context.colors;
    final t = context.text;
    final canRecord = ref.watch(accessProvider).can(Res.expenses, Act.create);
    final blocker = expense.blocker;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(Space.s4),
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: Radii.cardBorder,
        border: Border.all(color: recorded ? c.success : c.primary),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  expense.isIncome ? 'Income' : 'Expense',
                  style: t.eyebrow.copyWith(color: c.textDim),
                ),
              ),
              if (action.confidence != null)
                Text(
                  '${action.confidence}% sure',
                  style: t.caption.copyWith(
                    color: action.isUncertain ? c.warning : c.textMuted,
                  ),
                ),
            ],
          ),
          const SizedBox(height: Space.s2),
          Text(
            expense.amount.format(),
            style: t.titleL.copyWith(
              color: expense.isIncome ? c.success : c.text,
            ).tnum,
          ),
          const SizedBox(height: 2),
          Text(
            expense.subCategory,
            style: t.bodyStrong.copyWith(color: c.text),
          ),
          const SizedBox(height: Space.s3),

          _Row(label: 'Date', value: longDate(expense.date ?? DateTime.now())),
          _Row(label: 'Paid by', value: expense.mode.label),
          if (expense.linkLabel != null)
            _Row(
              label: switch (expense.category) {
                ExpenseCategory.trip => 'Trip',
                ExpenseCategory.truck => 'Lorry',
                ExpenseCategory.driverAdvance => 'Driver',
                ExpenseCategory.office => 'Linked',
              },
              value: expense.linkLabel!,
            ),
          if (expense.vendorName != null)
            _Row(label: 'From', value: expense.vendorName!),
          if (expense.partyName != null)
            _Row(label: 'Customer', value: expense.partyName!),
          if (expense.notes != null)
            _Row(label: 'Notes', value: expense.notes!),

          if (expense.attachment?.isUsable ?? false) ...[
            const SizedBox(height: Space.s2),
            Row(
              children: [
                Icon(Icons.attachment, size: 14, color: c.textDim),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    // Worth saying: the photo is already stored, so confirming
                    // costs no second upload at a fuel stop.
                    'The bill you sent is already saved and will be attached.',
                    style: t.caption.copyWith(color: c.textDim),
                  ),
                ),
              ],
            ),
          ],

          const SizedBox(height: Space.s3),

          // The date is the field most worth a second look. `sanitizeExpenseDate`
          // repairs a misread year where it can and silently falls back to
          // today where it cannot, so a receipt from three months ago can
          // arrive dated this morning with nothing to show for it.
          Text(
            'Check the date and the amount before adding — they are read off '
            'the bill, and a misread date lands the expense in the wrong month.',
            style: t.caption.copyWith(color: c.textMuted, height: 1.4),
          ),

          const SizedBox(height: Space.s3),

          if (recorded)
            Row(
              children: [
                Icon(Icons.check_circle, size: 18, color: c.success),
                const SizedBox(width: Space.s2),
                Text(
                  'Added to the queue',
                  style: t.bodyStrong.copyWith(color: c.success),
                ),
              ],
            )
          else if (blocker != null)
            Text(
              // Said rather than discovered an hour later as a 400 in the
              // pending-writes list.
              '$blocker Record it from the + sheet instead, where you can '
              'pick one.',
              style: t.caption.copyWith(color: c.warning, height: 1.4),
            )
          else if (!canRecord)
            Text(
              'Your role can ask Munshi but not record expenses.',
              style: t.caption.copyWith(color: c.textMuted),
            )
          else
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: onRecord,
                child: Text(
                  expense.isIncome
                      ? 'Record this income'
                      : 'Add this expense',
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 78,
            child: Text(label, style: t.caption.copyWith(color: c.textMuted)),
          ),
          Expanded(
            child: Text(
              value,
              style: t.body.copyWith(color: c.text),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
  }
}

/// A bank statement was recognised, and there is nothing here that can take it.
///
/// `bulkUpload` and `quickUpload` are both desktop flows — template, parse,
/// commit — so the honest answer is where to go, not a card that pretends.
class _BankStatementNote extends StatelessWidget {
  const _BankStatementNote();

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(Space.s3 + 2),
      decoration: BoxDecoration(
        color: c.tint(c.info),
        borderRadius: Radii.cardBorder,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.table_chart_outlined, size: 18, color: c.info),
          const SizedBox(width: Space.s3),
          Expanded(
            child: Text(
              'That is a bank statement, not a single bill. Importing one is '
              'done on the web — the phone cannot review a hundred rows.',
              style: t.caption.copyWith(color: c.text, height: 1.45),
            ),
          ),
        ],
      ),
    );
  }
}
