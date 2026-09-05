import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/db/database.dart';
import '../../../core/outbox/outbox.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../ui/widgets/states.dart';
import '../../auth/auth_controller.dart';
import '../document_controller.dart';
import '../document_actions.dart';
import '../models/document.dart';
import '../widgets/document_bits.dart';

/// Board 35 — F2-11.
///
/// Grouped by the thing a document belongs to, not by type: you look for
/// "that lorry's insurance", never for "all insurances".
class DocumentListScreen extends ConsumerWidget {
  const DocumentListScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final state = ref.watch(documentControllerProvider);

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.pop(),
        ),
        title: const Text('Documents'),
        actions: [
          IconButton(
            tooltip: state.view == DocView.grid ? 'List' : 'Grid',
            icon: Icon(
              state.view == DocView.grid
                  ? Icons.view_list_outlined
                  : Icons.grid_view_outlined,
            ),
            onPressed: () =>
                ref.read(documentControllerProvider.notifier).toggleView(),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: () => context.push('/documents/new'),
        tooltip: 'Add a document',
        child: const Icon(Icons.add, size: 26),
      ),
      body: RefreshIndicator(
        color: c.primary,
        backgroundColor: c.surface2,
        onRefresh: () =>
            ref.read(documentControllerProvider.notifier).refresh(),
        child: _body(context, ref, state),
      ),
    );
  }

  Widget _body(BuildContext context, WidgetRef ref, DocumentState state) {
    final lib = state.library;

    if (lib == null && state.error != null) {
      return ListView(
        children: [
          SizedBox(
            height: MediaQuery.sizeOf(context).height * 0.7,
            child: ErrorState(
              message: "Couldn't load documents",
              onRetry: () =>
                  ref.read(documentControllerProvider.notifier).refresh(),
            ),
          ),
        ],
      );
    }

    if (lib == null) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(
          Space.gutter,
          0,
          Space.gutter,
          Space.s8,
        ),
        children: const [
          SkeletonBox(width: double.infinity, height: 44, radius: 999),
          SizedBox(height: Space.s5),
          SkeletonBox(width: 140, height: 13),
          SizedBox(height: Space.s2),
          SkeletonBox(width: double.infinity, height: 190, radius: 12),
        ],
      );
    }

    final tenantId = ref.watch(tenantIdProvider);
    final queued = ref.watch(pendingWritesProvider(tenantId)).valueOrNull ?? [];
    final queuedUploads = queued
        .where((r) => r.path == '/documents' && r.status != OutboxStatus.done)
        .toList();

    return ListView(
      padding: const EdgeInsets.fromLTRB(
        Space.gutter,
        0,
        Space.gutter,
        Space.s8 * 2,
      ),
      children: [
        if (state.offline && state.fetchedAt != null) ...[
          Align(
            alignment: Alignment.centerLeft,
            child: StaleChip(fetchedAt: state.fetchedAt!),
          ),
          const SizedBox(height: Space.s3),
        ],
        // A filter row reading "All 0" over a sort note, above an empty
        // state, is three pieces of furniture describing nothing. On a brand
        // new account the empty state should stand alone.
        //
        // A live search counts as a reason to keep it: hiding the box the
        // moment a query matches nothing traps the user with no way to clear
        // what they typed.
        if (!lib.isEmpty || state.filter != null || state.query.isNotEmpty) ...[
          const _SearchField(),
          const SizedBox(height: Space.s3),
          _Filters(state: state),
          const SizedBox(height: Space.s2 + 2),
          _Summary(lib: lib, state: state),
        ],
        if (queuedUploads.isNotEmpty) ...[
          const SizedBox(height: Space.s3),
          _QueuedUploads(rows: queuedUploads),
        ],
        if (lib.isEmpty)
          SizedBox(
            height: 380,
            child: EmptyState(
              icon: state.query.isNotEmpty
                  ? Icons.search_off_outlined
                  : Icons.folder_open_outlined,
              // Names what produced the emptiness. "No documents yet" on an
              // account that has two hundred of them, because a search is
              // running, is a support ticket waiting to happen.
              title: switch (state) {
                _ when state.query.trim().isNotEmpty =>
                  'Nothing matches that search',
                _ when state.filter != null =>
                  'Nothing filed under ${state.filter!.label}',
                _ => 'No documents yet',
              },
              body: switch (state) {
                _ when state.query.trim().isNotEmpty =>
                  'Try a lorry number, a file name, or part of one.',
                _ when state.filter != null =>
                  'Try another filter, or add one.',
                _ =>
                  'Snap an RC, an insurance policy or a POD and it will be filed here.',
              },
              action: (state.query.isEmpty && state.filter == null)
                  ? null
                  : OutlinedButton(
                      onPressed: () {
                        final n = ref.read(documentControllerProvider.notifier);
                        n.setQuery('');
                        n.setFilter(null);
                      },
                      child: const Text('Show all'),
                    ),
            ),
          )
        // Searching goes flat, the way Drive does: you are looking for a
        // file, not for the folder it happens to live in. Browsing shows
        // folders, because a fleet's papers are looked for as "that lorry's
        // insurance" and never as "all insurances".
        else if (state.query.trim().isNotEmpty) ...[
          _SectionHeader(label: 'Results', count: lib.documents.length),
          _Files(docs: lib.documents, grid: state.view == DocView.grid),
        ] else ...[
          _SectionHeader(label: 'Folders', count: lib.groups.length),
          _Folders(groups: lib.groups, grid: state.view == DocView.grid),
        ],
      ],
    );
  }
}

class _Folders extends StatelessWidget {
  const _Folders({required this.groups, required this.grid});

  final List<DocumentGroup> groups;
  final bool grid;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;

    void open(DocumentGroup g) => context.push(
      '/documents/folder/${g.ownerType.name}/${Uri.encodeComponent(g.ownerId)}',
    );

    if (grid) {
      return GridView.builder(
        padding: const EdgeInsets.only(top: Space.s3),
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 2,
          crossAxisSpacing: Space.s3,
          mainAxisSpacing: Space.s3,
          childAspectRatio: 1.45,
        ),
        itemCount: groups.length,
        itemBuilder: (context, i) => FolderTile(
          group: groups[i],
          grid: true,
          onTap: () => open(groups[i]),
        ),
      );
    }

    return Column(
      children: [
        for (var i = 0; i < groups.length; i++) ...[
          if (i != 0) Divider(height: 1, color: c.border),
          FolderTile(
            group: groups[i],
            grid: false,
            onTap: () => open(groups[i]),
          ),
        ],
      ],
    );
  }
}

class _Files extends ConsumerWidget {
  const _Files({required this.docs, required this.grid});

  final List<DocumentFile> docs;
  final bool grid;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;

    void open(DocumentFile d) =>
        context.push('/documents/${Uri.encodeComponent(d.id)}');

    if (grid) {
      return GridView.builder(
        padding: const EdgeInsets.only(top: Space.s3),
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 2,
          crossAxisSpacing: Space.s3,
          mainAxisSpacing: Space.s3,
          childAspectRatio: 1.45,
        ),
        itemCount: docs.length,
        itemBuilder: (context, i) => FileTile(
          doc: docs[i],
          grid: true,
          onTap: () => open(docs[i]),
          onMenu: () => showDocumentMenu(context, ref, docs[i]),
        ),
      );
    }

    return Column(
      children: [
        for (var i = 0; i < docs.length; i++) ...[
          if (i != 0) Divider(height: 1, color: c.border),
          // Flat results need to say what each file belongs to.
          FileTile(
            doc: docs[i],
            grid: false,
            showOwner: true,
            onTap: () => open(docs[i]),
            onMenu: () => showDocumentMenu(context, ref, docs[i]),
          ),
        ],
      ],
    );
  }
}

class _Filters extends ConsumerWidget {
  const _Filters({required this.state});

  final DocumentState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = context.text;
    final notifier = ref.read(documentControllerProvider.notifier);

    Widget chip(String label, int n, DocOwner? owner) {
      final on = state.filter == owner;
      return Padding(
        padding: const EdgeInsets.only(right: Space.s2),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => notifier.setFilter(owner),
          child: Container(
            height: 34,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: on ? c.tint(c.primary) : Colors.transparent,
              borderRadius: Radii.pillBorder,
              border: Border.all(
                color: on ? c.primary.withValues(alpha: 0.45) : c.border,
              ),
            ),
            alignment: Alignment.center,
            child: Text(
              '$label  $n',
              style: t.label
                  .copyWith(
                    color: on ? c.primary : c.textMuted,
                    fontWeight: on ? FontWeight.w600 : FontWeight.w500,
                  )
                  .tnum,
            ),
          ),
        ),
      );
    }

    // Counts come from the unfiltered tally, never from state.library — that
    // is the filtered view, so reading it here would make every other chip
    // read zero the moment you pick one, and drop it out of the row.
    //
    // Buckets that are genuinely empty are omitted rather than shown as zero:
    // a chip that can only ever produce an empty list is noise.
    final counts = state.counts;

    return SizedBox(
      height: 34,
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          chip('All', state.totalCount, null),
          for (final o in DocOwner.values)
            if ((counts[o] ?? 0) > 0) chip(o.label, counts[o]!, o),
        ],
      ),
    );
  }
}

class _Summary extends ConsumerWidget {
  const _Summary({required this.lib, required this.state});

  final DocumentLibrary lib;
  final DocumentState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = context.text;
    return Row(
      children: [
        // The order was already stated here rather than left implied, which
        // makes this the obvious thing to tap to change it.
        PopupMenuButton<DocSort>(
          initialValue: state.sort,
          tooltip: 'Sort',
          position: PopupMenuPosition.under,
          color: c.surface3,
          onSelected: (v) =>
              ref.read(documentControllerProvider.notifier).setSort(v),
          itemBuilder: (_) => [
            for (final o in DocSort.values)
              PopupMenuItem(
                value: o,
                child: Text(
                  o.label,
                  style: t.body.copyWith(
                    color: o == state.sort ? c.primary : c.text,
                  ),
                ),
              ),
          ],
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                state.sort.label,
                style: t.caption.copyWith(color: c.textDim),
              ),
              const SizedBox(width: 3),
              Icon(Icons.unfold_more, size: 13, color: c.textDim),
            ],
          ),
        ),
        const Spacer(),
        if (lib.expiredCount > 0)
          Padding(
            padding: const EdgeInsets.only(left: Space.s3),
            child: Row(
              children: [
                Icon(Icons.warning_amber_rounded, size: 12, color: c.danger),
                const SizedBox(width: 5),
                Text(
                  '${lib.expiredCount} expired',
                  style: t.caption.copyWith(color: c.danger).tnum,
                ),
              ],
            ),
          ),
        if (lib.expiringCount > 0)
          Padding(
            padding: const EdgeInsets.only(left: Space.s3),
            child: Text(
              '${lib.expiringCount} expiring',
              style: t.caption.copyWith(color: c.warning).tnum,
            ),
          ),
      ],
    );
  }
}

/// Searches name, free-text doc type and owner id — which for a lorry is the
/// registration number, so one box covers both "by lorry number" and "by file
/// name" without asking the user which they meant.
///
/// Local, over the cached library, so it works with no signal.
class _SearchField extends ConsumerStatefulWidget {
  const _SearchField();

  @override
  ConsumerState<_SearchField> createState() => _SearchFieldState();
}

class _SearchFieldState extends ConsumerState<_SearchField> {
  late final TextEditingController _ctrl = TextEditingController(
    text: ref.read(documentControllerProvider).query,
  );

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final hasText = ref.watch(
      documentControllerProvider.select((s) => s.query.isNotEmpty),
    );

    return TextField(
      controller: _ctrl,
      textInputAction: TextInputAction.search,
      onChanged: (v) =>
          ref.read(documentControllerProvider.notifier).setQuery(v),
      decoration: InputDecoration(
        hintText: 'Lorry number or file name',
        prefixIcon: Icon(Icons.search, size: 19, color: c.textDim),
        suffixIcon: hasText
            ? IconButton(
                tooltip: 'Clear',
                icon: Icon(Icons.close, size: 18, color: c.textDim),
                onPressed: () {
                  _ctrl.clear();
                  ref.read(documentControllerProvider.notifier).setQuery('');
                },
              )
            : null,
      ),
    );
  }
}

/// F2-20 — uploads still in the queue. Amber, never red: they resolve
/// themselves and there is nothing for the user to do.
class _QueuedUploads extends StatelessWidget {
  const _QueuedUploads({required this.rows});

  final List<OutboxEntry> rows;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final failed = rows.where((r) => r.status == OutboxStatus.failed).toList();
    final waiting = rows.length - failed.length;

    return Container(
      padding: const EdgeInsets.all(Space.s3 + 1),
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: Radii.cardBorder,
        border: Border.all(
          color: failed.isNotEmpty
              ? c.danger.withValues(alpha: 0.30)
              : c.warning.withValues(alpha: 0.28),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                failed.isNotEmpty ? Icons.error_outline : Icons.schedule,
                size: 18,
                color: failed.isNotEmpty ? c.danger : c.warning,
              ),
              const SizedBox(width: Space.s2 + 2),
              Expanded(
                child: Text(
                  failed.isNotEmpty
                      ? '${failed.length} upload${failed.length == 1 ? '' : 's'} failed'
                      : '$waiting waiting to upload',
                  style: t.bodyStrong.copyWith(
                    color: failed.isNotEmpty ? c.danger : c.warning,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          for (final r in rows.take(3))
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                '· ${r.label ?? 'Document'}'
                '${r.status == OutboxStatus.failed && r.lastError != null ? ' — ${r.lastError}' : ''}',
                style: t.caption.copyWith(color: c.textMuted, height: 1.5),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
      ),
    );
  }
}

/// Drive's section labels. They earn their place by counting: "Folders 12"
/// answers how much is below before you scroll it.
class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.label, required this.count});

  final String label;
  final int count;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, Space.s4, 2, 0),
      child: Row(
        children: [
          Text(label, style: t.eyebrow.copyWith(color: c.textDim)),
          const SizedBox(width: Space.s2),
          Text('$count', style: t.caption.copyWith(color: c.textDim).tnum),
        ],
      ),
    );
  }
}
