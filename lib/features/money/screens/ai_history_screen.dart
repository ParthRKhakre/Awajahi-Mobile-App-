import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/error/api_error.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/time/ist.dart';
import '../../../ui/widgets/states.dart';
import '../../auth/auth_controller.dart';
import '../../auth/session.dart';
import '../books_repository.dart';
import '../models/books.dart';

final aiHistoryProvider = FutureProvider.autoDispose<List<AiQueueItem>>(
  (ref) => ref.watch(booksRepositoryProvider).aiHistory(),
);

/// Whether this role may undo [item], and if not, why not. Undoing an
/// approved item deletes what it made, so it needs the delete grant for
/// that too.
({bool ok, String? why}) canUndoAi(AiQueueItem item, SessionAccess a) {
  if (!a.can(Res.expenses, Act.update)) {
    return (ok: false, why: 'Your role cannot decide AI items.');
  }
  final ref = item.resultRef;
  if (!item.approved || ref == null) return (ok: true, why: null);
  if (ref.startsWith('DOC-')) {
    return a.can(Res.documents, Act.delete)
        ? (ok: true, why: null)
        : (
            ok: false,
            why:
                'Undoing removes the document it filed, which your role cannot do.',
          );
  }
  return a.can(Res.expenses, Act.delete)
      ? (ok: true, why: null)
      : (
          ok: false,
          why:
              'Undoing removes the expense it booked, which your role cannot do.',
        );
}

/// F-154 — what has been approved or rejected in the AI inbox, and undo.
class AiHistoryScreen extends ConsumerWidget {
  const AiHistoryScreen({super.key});

  Future<void> _undo(
    BuildContext context,
    WidgetRef ref,
    AiQueueItem item,
  ) async {
    final made = item.resultRef;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Undo this decision?'),
        content: Text(
          item.approved
              ? made == null
                    ? 'It goes back to the inbox to decide again.'
                    : made.startsWith('DOC-')
                    ? 'The document it filed is removed, and it goes back to '
                          'the inbox to decide again.'
                    : 'The expense it booked is deleted, and it goes back to '
                          'the inbox to decide again.'
              : 'It goes back to the inbox to decide again.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Undo'),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(booksRepositoryProvider).undoAi(item);
      ref.invalidate(aiHistoryProvider);
      messenger.showSnackBar(
        const SnackBar(content: Text('Back in the inbox.')),
      );
    } on ApiError catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            e.isTransport
                ? 'No signal. Try again — it carries on from where it stopped.'
                : e.message,
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = context.text;
    final list = ref.watch(aiHistoryProvider);
    final access = ref.watch(accessProvider);

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(title: const Text('AI decisions')),
      body: list.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => ErrorState(
          message: e is ApiError && e.isTransport
              ? 'No signal'
              : "Couldn't load the history",
          onRetry: () => ref.invalidate(aiHistoryProvider),
        ),
        data: (items) => items.isEmpty
            ? const EmptyState(
                icon: Icons.history,
                title: 'Nothing decided yet',
                body: 'Approved and rejected AI items are kept here.',
              )
            : RefreshIndicator(
                onRefresh: () => ref.refresh(aiHistoryProvider.future),
                child: ListView.separated(
                  padding: const EdgeInsets.fromLTRB(
                    Space.gutter,
                    Space.s3,
                    Space.gutter,
                    Space.s8,
                  ),
                  itemCount: items.length,
                  separatorBuilder: (_, _) => const SizedBox(height: Space.s3),
                  itemBuilder: (context, i) {
                    final item = items[i];
                    final undo = canUndoAi(item, access);
                    final colour = item.approved ? c.success : c.danger;
                    return Container(
                      key: ValueKey('ai-${item.id}'),
                      padding: const EdgeInsets.all(Space.s4),
                      decoration: BoxDecoration(
                        color: c.card,
                        borderRadius: Radii.cardBorder,
                        border: Border.all(color: c.border),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(
                                item.approved
                                    ? Icons.check_circle_outline
                                    : Icons.cancel_outlined,
                                size: 18,
                                color: colour,
                              ),
                              const SizedBox(width: Space.s2),
                              Expanded(
                                child: Text(
                                  item.fileName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: t.bodyStrong.copyWith(color: c.text),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            [
                              item.approved ? 'Approved' : 'Rejected',
                              if (item.decidedAt case final d?) relative(d),
                              if (item.approved) item.actionLabel,
                            ].join(' · '),
                            style: t.caption.copyWith(color: colour),
                          ),
                          if (item.rejectReason case final why?)
                            Text(
                              '“$why”',
                              style: t.caption.copyWith(color: c.textMuted),
                            ),
                          for (final (k, v) in item.summary)
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Row(
                                children: [
                                  Text(
                                    k,
                                    style: t.caption.copyWith(
                                      color: c.textMuted,
                                    ),
                                  ),
                                  const Spacer(),
                                  Text(
                                    v,
                                    style: t.label.copyWith(color: c.text),
                                  ),
                                ],
                              ),
                            ),
                          const SizedBox(height: Space.s2),
                          if (undo.ok)
                            Align(
                              alignment: Alignment.centerRight,
                              child: TextButton.icon(
                                onPressed: () => _undo(context, ref, item),
                                icon: const Icon(Icons.undo, size: 18),
                                label: const Text('Undo'),
                              ),
                            )
                          else if (undo.why case final why?)
                            Text(
                              why,
                              style: t.caption.copyWith(color: c.textDim),
                            ),
                        ],
                      ),
                    );
                  },
                ),
              ),
      ),
    );
  }
}
