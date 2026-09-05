import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../ui/widgets/states.dart';
import '../document_controller.dart';
import '../document_actions.dart';
import '../models/document.dart';
import '../widgets/document_bits.dart';

/// One owner's papers — the inside of a folder.
///
/// The contents are looked up live rather than handed in through the route,
/// so a folder left open across a refresh shows what is actually there now,
/// and a document deleted by someone else disappears from it.
class DocumentFolderScreen extends ConsumerWidget {
  const DocumentFolderScreen({
    super.key,
    required this.ownerType,
    required this.ownerId,
  });

  final DocOwner ownerType;
  final String ownerId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final state = ref.watch(documentControllerProvider);

    // Built off the unfiltered set: a folder reached before someone changed
    // the type filter must not empty itself because of a chip on the screen
    // behind it.
    final all = ref.read(documentControllerProvider.notifier).all;
    final docs =
        all
            .where((d) => d.ownerType == ownerType && d.ownerId == ownerId)
            .toList()
          ..sort(_order(state.sort));

    final title = ownerId.isEmpty ? ownerType.label : ownerId;

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.pop(),
        ),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
            Text(
              ownerType.label,
              style: context.text.caption.copyWith(color: c.textDim),
            ),
          ],
        ),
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
      body: RefreshIndicator(
        color: c.primary,
        backgroundColor: c.surface2,
        onRefresh: () =>
            ref.read(documentControllerProvider.notifier).refresh(),
        child: docs.isEmpty
            ? ListView(
                children: [
                  SizedBox(
                    height: MediaQuery.sizeOf(context).height * 0.6,
                    // Not "no documents" — this folder existed a moment ago,
                    // so the honest reading is that its contents went away.
                    child: const EmptyState(
                      icon: Icons.folder_off_outlined,
                      title: 'Nothing filed here any more',
                      body:
                          'Every paper that was in this folder has been moved '
                          'or deleted.',
                    ),
                  ),
                ],
              )
            : state.view == DocView.grid
            ? _Grid(docs: docs)
            : _List(docs: docs),
      ),
    );
  }

  static int Function(DocumentFile, DocumentFile) _order(DocSort sort) =>
      switch (sort) {
        DocSort.name => (a, b) => a.name.toLowerCase().compareTo(
          b.name.toLowerCase(),
        ),
        DocSort.newest => (a, b) => _dateDesc(a, b),
        DocSort.urgency => (a, b) {
          final av = a.validityDate, bv = b.validityDate;
          if (av != null && bv != null) return av.compareTo(bv);
          if (av != null) return -1;
          if (bv != null) return 1;
          return _dateDesc(a, b);
        },
      };

  static int _dateDesc(DocumentFile a, DocumentFile b) {
    final ad = a.uploadedDate, bd = b.uploadedDate;
    if (ad == null && bd == null) return 0;
    if (ad == null) return 1;
    if (bd == null) return -1;
    return bd.compareTo(ad);
  }
}

class _List extends ConsumerWidget {
  const _List({required this.docs});

  final List<DocumentFile> docs;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(
        Space.gutter,
        Space.s2,
        Space.gutter,
        Space.s8 * 2,
      ),
      itemCount: docs.length,
      separatorBuilder: (_, _) => Divider(height: 1, color: c.border),
      itemBuilder: (context, i) => FileTile(
        doc: docs[i],
        grid: false,
        onTap: () =>
            context.push('/documents/${Uri.encodeComponent(docs[i].id)}'),
        onMenu: () => showDocumentMenu(context, ref, docs[i]),
      ),
    );
  }
}

class _Grid extends ConsumerWidget {
  const _Grid({required this.docs});

  final List<DocumentFile> docs;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(
        Space.gutter,
        Space.s3,
        Space.gutter,
        Space.s8 * 2,
      ),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        crossAxisSpacing: Space.s3,
        mainAxisSpacing: Space.s3,
        // Wider than tall. A file name gets two lines and the expiry gets one,
        // which is the tallest a tile ever needs to be.
        childAspectRatio: 1.45,
      ),
      itemCount: docs.length,
      itemBuilder: (context, i) => FileTile(
        doc: docs[i],
        grid: true,
        onTap: () =>
            context.push('/documents/${Uri.encodeComponent(docs[i].id)}'),
        onMenu: () => showDocumentMenu(context, ref, docs[i]),
      ),
    );
  }
}
