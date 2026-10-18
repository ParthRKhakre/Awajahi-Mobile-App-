import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/error/api_error.dart';
import '../../../core/money/money.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/time/ist.dart';
import '../../../ui/widgets/states.dart';
import '../../auth/auth_controller.dart';
import '../../auth/session.dart';
import '../models/money_overview.dart';
import '../money_controller.dart';

final draftsProvider = FutureProvider.autoDispose<List<Transaction>>(
  (ref) => ref.watch(moneyRepositoryProvider).drafts(),
);

/// What a selection adds up to: money out and money in kept apart, since
/// "₹40,000 to approve" means nothing when half of it is coming in.
({Money out, Money inc}) selectionTotals(Iterable<Transaction> rows) => (
  out: Money.sum(rows.where((t) => !t.incoming).map((t) => t.amount)),
  inc: Money.sum(rows.where((t) => t.incoming).map((t) => t.amount)),
);

/// F-147 — the web's Approve all / Reject all, with a choice of which.
///
/// Drafts are mostly bank-statement lines waiting to go on the books. Tick
/// any number, then approve them (each is posted as entered) or reject them
/// (each is deleted — the server keeps no copy of a rejected draft).
class ApprovalsScreen extends ConsumerStatefulWidget {
  const ApprovalsScreen({super.key});

  @override
  ConsumerState<ApprovalsScreen> createState() => _ApprovalsScreenState();
}

class _ApprovalsScreenState extends ConsumerState<ApprovalsScreen> {
  final _picked = <String>{};
  bool _busy = false;

  Future<void> _decide(List<Transaction> rows, {required bool approve}) async {
    final chosen = rows.where((t) => _picked.contains(t.id)).toList();
    if (chosen.isEmpty) return;
    final n = chosen.length;
    final what = n == 1 ? 'this entry' : 'these $n entries';

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(approve ? 'Approve $what?' : 'Reject $what?'),
        content: Text(
          approve
              ? 'Each goes on the books as it is — with its category, '
                    'lorry and trip. Edit any that are wrong on the web first.'
              : 'Rejected drafts are deleted, not kept. A statement line '
                    'comes back only if the statement is imported again.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: approve
                ? null
                : FilledButton.styleFrom(
                    backgroundColor: context.colors.danger,
                  ),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(approve ? 'Approve $n' : 'Reject $n'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      await ref.read(moneyRepositoryProvider).decideDrafts([
        for (final t in chosen) t.id,
      ], approve: approve);
      _picked.removeAll(chosen.map((t) => t.id));
      ref.invalidate(draftsProvider);
      ref.invalidate(moneyControllerProvider);
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            approve
                ? '$n approved — on the books now.'
                : '$n rejected and removed.',
          ),
        ),
      );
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

  @override
  Widget build(BuildContext context) {
    final list = ref.watch(draftsProvider);
    final rows = list.value ?? const <Transaction>[];
    // A row decided elsewhere drops out of the list; drop it from the
    // selection too, so the count on the buttons stays honest.
    _picked.retainAll(rows.map((t) => t.id));
    final all = rows.isNotEmpty && _picked.length == rows.length;

    return Scaffold(
      appBar: AppBar(
        title: const Text('To approve'),
        actions: [
          // F-157. A statement's lines arrive here as drafts.
          if (ref.watch(accessProvider).can(Res.expenses, Act.create) &&
              ref.watch(accessProvider).canSeeBankDetails)
            IconButton(
              tooltip: 'Import a bank statement',
              icon: const Icon(Icons.upload_file_outlined),
              onPressed: _busy
                  ? null
                  : () async {
                      await context.push('/money/import');
                      ref.invalidate(draftsProvider);
                    },
            ),
          if (rows.isNotEmpty)
            TextButton(
              onPressed: _busy
                  ? null
                  : () => setState(() {
                      all
                          ? _picked.clear()
                          : _picked.addAll(rows.map((t) => t.id));
                    }),
              child: Text(all ? 'Clear' : 'Select all'),
            ),
        ],
      ),
      bottomNavigationBar: _picked.isEmpty
          ? null
          : _DecideBar(
              picked: rows.where((t) => _picked.contains(t.id)).toList(),
              busy: _busy,
              onApprove: () => _decide(rows, approve: true),
              onReject: () => _decide(rows, approve: false),
            ),
      body: list.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => ErrorState(
          message: e is ApiError && e.isTransport
              ? 'No signal'
              : "Couldn't load the drafts",
          detail: e is ApiError && !e.isTransport ? e.message : null,
          onRetry: () => ref.invalidate(draftsProvider),
        ),
        data: (rows) {
          if (rows.isEmpty) {
            return const EmptyState(
              icon: Icons.task_alt,
              title: 'Nothing waiting',
              body:
                  'Bank-statement lines and other drafts land here until '
                  'someone approves them.',
            );
          }
          final statement = rows.where((t) => t.fromStatement).toList();
          final other = rows.where((t) => !t.fromStatement).toList();
          return RefreshIndicator(
            onRefresh: () => ref.refresh(draftsProvider.future),
            child: ListView(
              padding: const EdgeInsets.only(bottom: Space.s6),
              children: [
                if (statement.isNotEmpty) ...[
                  _Header('From bank statements', statement.length),
                  for (final t in statement) _row(t),
                ],
                if (other.isNotEmpty) ...[
                  _Header('Other drafts', other.length),
                  for (final t in other) _row(t),
                ],
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _row(Transaction t) {
    final c = context.colors;
    final t2 = context.text;
    final picked = _picked.contains(t.id);
    final sub = [
      if (t.date case final d?) shortDate(d),
      ?t.attachedTo,
      ?t.notes,
    ].join(' · ');
    return CheckboxListTile(
      key: ValueKey('draft-${t.id}'),
      value: picked,
      onChanged: _busy
          ? null
          : (v) => setState(() {
              v == true ? _picked.add(t.id) : _picked.remove(t.id);
            }),
      controlAffinity: ListTileControlAffinity.leading,
      title: Text(t.title, style: t2.bodyStrong.copyWith(color: c.text)),
      subtitle: sub.isEmpty
          ? null
          : Text(
              sub,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: t2.caption.copyWith(color: c.textMuted),
            ),
      secondary: Text(
        t.incoming ? t.amount.format(signed: true) : t.amount.format(),
        style: t2.bodyStrong.copyWith(color: t.incoming ? c.success : c.text),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header(this.label, this.count);

  final String label;
  final int count;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        Space.s4,
        Space.s4,
        Space.s4,
        Space.s1,
      ),
      child: Text(
        '$label · $count',
        style: context.text.eyebrow.copyWith(color: c.textMuted),
      ),
    );
  }
}

class _DecideBar extends StatelessWidget {
  const _DecideBar({
    required this.picked,
    required this.busy,
    required this.onApprove,
    required this.onReject,
  });

  final List<Transaction> picked;
  final bool busy;
  final VoidCallback onApprove;
  final VoidCallback onReject;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final sums = selectionTotals(picked);
    final summary = [
      '${picked.length} picked',
      if (!sums.out.isZero) '${sums.out.format()} out',
      if (!sums.inc.isZero) '${sums.inc.format()} in',
    ].join(' · ');

    return SafeArea(
      child: Material(
        color: c.surface1,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            Space.s4,
            Space.s3,
            Space.s4,
            Space.s3,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(summary, style: t.caption.copyWith(color: c.textMuted)),
              const SizedBox(height: Space.s2),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: busy ? null : onReject,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: c.danger,
                      ),
                      child: Text('Reject ${picked.length}'),
                    ),
                  ),
                  const SizedBox(width: Space.s3),
                  Expanded(
                    child: FilledButton(
                      onPressed: busy ? null : onApprove,
                      child: busy
                          ? const SizedBox.square(
                              dimension: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Text('Approve ${picked.length}'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
