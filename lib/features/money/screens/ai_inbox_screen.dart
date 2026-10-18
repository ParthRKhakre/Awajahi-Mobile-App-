import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/error/api_error.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/time/ist.dart';
import '../../../ui/widgets/states.dart';
import '../books_repository.dart';
import '../models/books.dart';
import 'ai_history_screen.dart';
import '../widgets/sheet_frame.dart';

final _inboxProvider = FutureProvider.autoDispose<List<AiQueueItem>>(
  (ref) => ref.watch(booksRepositoryProvider).aiInbox(),
);

/// Files the AI has read and is waiting on a person for: the web's AI
/// inbox. A tap shows what it read; Approve files it as read, Reject drops
/// it. Anything that needs correcting first, or that would start a trip, is
/// a web job, where the full edit form is.
class AiInboxScreen extends ConsumerWidget {
  const AiInboxScreen({super.key});

  Future<void> _open(
    BuildContext context,
    WidgetRef ref,
    AiQueueItem item,
  ) async {
    final changed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _ItemSheet(item: item),
    );
    if (changed == true) ref.invalidate(_inboxProvider);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = context.text;
    final inbox = ref.watch(_inboxProvider);

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.pop(),
        ),
        title: const Text('AI inbox'),
        actions: [
          // F-154.
          IconButton(
            tooltip: 'Decided',
            icon: const Icon(Icons.history),
            onPressed: () async {
              await Navigator.of(context).push<void>(
                MaterialPageRoute(builder: (_) => const AiHistoryScreen()),
              );
              // An undo puts items back in the inbox.
              ref.invalidate(_inboxProvider);
            },
          ),
        ],
      ),
      body: RefreshIndicator(
        color: c.primary,
        backgroundColor: c.surface2,
        onRefresh: () => ref.refresh(_inboxProvider.future),
        child: inbox.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => ListView(
            children: [
              SizedBox(
                height: MediaQuery.sizeOf(context).height * 0.5,
                child: ErrorState(
                  message: "Couldn't load the inbox",
                  onRetry: () => ref.invalidate(_inboxProvider),
                ),
              ),
            ],
          ),
          data: (items) => items.isEmpty
              ? ListView(
                  children: [
                    SizedBox(
                      height: MediaQuery.sizeOf(context).height * 0.5,
                      child: const EmptyState(
                        icon: Icons.inbox_outlined,
                        title: 'Nothing waiting',
                        body:
                            'Files sent to the AI on the web land here '
                            'for a yes or no.',
                      ),
                    ),
                  ],
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(
                    Space.gutter,
                    Space.s2,
                    Space.gutter,
                    Space.s8,
                  ),
                  itemCount: items.length,
                  separatorBuilder: (_, _) =>
                      Divider(height: 1, color: c.border),
                  itemBuilder: (_, i) {
                    final it = items[i];
                    final pct = (it.confidence * 100).round();
                    return InkWell(
                      onTap: it.processing
                          ? null
                          : () => _open(context, ref, it),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: Space.s3),
                        child: Row(
                          children: [
                            Icon(
                              it.isImage
                                  ? Icons.image_outlined
                                  : Icons.description_outlined,
                              color: c.textMuted,
                            ),
                            const SizedBox(width: Space.s3),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    it.fileName,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: t.body.copyWith(color: c.text),
                                  ),
                                  Text(
                                    it.processing
                                        ? 'Still reading…'
                                        : [
                                            ?it.docType,
                                            it.actionLabel,
                                            if (it.at != null)
                                              shortDate(it.at!),
                                          ].join('  ·  '),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: t.caption.copyWith(color: c.textDim),
                                  ),
                                ],
                              ),
                            ),
                            if (!it.processing)
                              StatusPill(
                                '$pct%',
                                colour: pct >= 80
                                    ? c.success
                                    : pct >= 60
                                    ? c.warning
                                    : c.danger,
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ),
    );
  }
}

class _ItemSheet extends ConsumerStatefulWidget {
  const _ItemSheet({required this.item});

  final AiQueueItem item;

  @override
  ConsumerState<_ItemSheet> createState() => _ItemSheetState();
}

class _ItemSheetState extends ConsumerState<_ItemSheet> {
  bool _busy = false;

  Future<void> _run(Future<void> Function() call, String done) async {
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await call();
      if (!mounted) return;
      messenger.showSnackBar(SnackBar(content: Text(done)));
      Navigator.of(context).pop(true);
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            e.isTransport ? 'No signal. Nothing changed.' : e.message,
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final it = widget.item;
    final repo = ref.read(booksRepositoryProvider);

    return SheetFrame(
      children: [
        Text(it.fileName, style: t.titleM),
        Text(
          [?it.docType, '${(it.confidence * 100).round()}% sure'].join('  ·  '),
          style: t.body.copyWith(color: c.textMuted),
        ),
        if (it.isImage && it.fileUrl != null) ...[
          const SizedBox(height: Space.s3),
          ClipRRect(
            borderRadius: Radii.cardBorder,
            child: Image.network(
              it.fileUrl!,
              height: 220,
              width: double.infinity,
              fit: BoxFit.cover,
              // The link is signed for five minutes; past that it simply
              // does not draw.
              errorBuilder: (_, _, _) => const SizedBox.shrink(),
            ),
          ),
        ],
        const SizedBox(height: Space.s4),
        for (final (k, v) in it.summary) KeyValueLine(k, v),
        if (it.reasoning != null) ...[
          const SizedBox(height: Space.s2),
          Text(
            it.reasoning!,
            style: t.caption.copyWith(color: c.textDim, height: 1.4),
          ),
        ],
        const SizedBox(height: Space.s5),
        if (it.needsWeb)
          Text(
            'This one starts a trip from what it read. Open it on the web, '
            'where the trip form fills in from it.',
            style: t.body.copyWith(color: c.textMuted),
          )
        else
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _busy
                  ? null
                  : () => _run(
                      () => repo.approveAi(it.id),
                      'Filed. ${it.actionLabel}.',
                    ),
              child: Text(
                'Approve: ${it.actionLabel.toLowerCase()}',
                style: t.bodyStrong.copyWith(color: c.onPrimary),
              ),
            ),
          ),
        const SizedBox(height: Space.s2),
        SizedBox(
          width: double.infinity,
          child: TextButton(
            onPressed: _busy
                ? null
                : () => _run(() => repo.rejectAi(it.id), 'Rejected.'),
            child: Text('Reject', style: TextStyle(color: c.danger)),
          ),
        ),
        Text(
          'Something read wrong? Fix it on the web before approving.',
          style: t.caption.copyWith(color: c.textDim),
        ),
      ],
    );
  }
}
