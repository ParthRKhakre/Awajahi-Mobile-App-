import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/db/database.dart';
import '../../../core/outbox/outbox.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/time/ist.dart';
import '../../../ui/widgets/states.dart';
import '../../auth/auth_controller.dart';
import '../document_controller.dart';
import '../models/document.dart';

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
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.pop(),
        ),
        title: const Text('Documents'),
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: () => context.push('/documents/new'),
        tooltip: 'Add a document',
        child: const Icon(Icons.add, size: 26),
      ),
      body: RefreshIndicator(
        color: c.primary,
        backgroundColor: c.surface2,
        onRefresh: () => ref.read(documentControllerProvider.notifier).refresh(),
        child: _body(context, ref, state),
      ),
    );
  }

  Widget _body(BuildContext context, WidgetRef ref, DocumentState state) {
    final lib = state.library;

    if (lib == null && state.error != null) {
      return ListView(children: [
        SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.7,
          child: ErrorState(
            message: "Couldn't load documents",
            onRetry: () => ref.read(documentControllerProvider.notifier).refresh(),
          ),
        ),
      ]);
    }

    if (lib == null) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(Space.gutter, 0, Space.gutter, Space.s8),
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
    final queuedUploads =
        queued.where((r) => r.path == '/documents' && r.status != OutboxStatus.done).toList();

    return ListView(
      padding: const EdgeInsets.fromLTRB(Space.gutter, 0, Space.gutter, Space.s8 * 2),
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
        if (!lib.isEmpty || state.filter != null) ...[
          _Filters(state: state),
          const SizedBox(height: Space.s2 + 2),
          _Summary(lib: lib),
        ],
        if (queuedUploads.isNotEmpty) ...[
          const SizedBox(height: Space.s3),
          _QueuedUploads(rows: queuedUploads),
        ],
        if (lib.isEmpty)
          SizedBox(
            height: 380,
            child: EmptyState(
              icon: Icons.folder_open_outlined,
              title: state.filter == null
                  ? 'No documents yet'
                  : 'Nothing filed under ${state.filter!.label}',
              body: state.filter == null
                  ? 'Snap an RC, an insurance policy or a POD and it will be filed here.'
                  : 'Try another filter, or add one.',
              action: state.filter == null
                  ? null
                  : OutlinedButton(
                      onPressed: () =>
                          ref.read(documentControllerProvider.notifier).setFilter(null),
                      child: const Text('Show all'),
                    ),
            ),
          )
        else
          for (final g in lib.groups) _Group(group: g),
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
              style: t.label.copyWith(
                color: on ? c.primary : c.textMuted,
                fontWeight: on ? FontWeight.w600 : FontWeight.w500,
              ).tnum,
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

class _Summary extends StatelessWidget {
  const _Summary({required this.lib});

  final DocumentLibrary lib;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return Row(
      children: [
        // Says what the order actually is. Groups sort worst-first, and only
        // the rows *inside* a group are newest-first — "Newest first" over the
        // whole list would be a lie.
        Text(
          lib.expiredCount > 0 || lib.expiringCount > 0
              ? 'Most urgent first'
              : 'Grouped by owner',
          style: t.caption.copyWith(color: c.textDim),
        ),
        const Spacer(),
        if (lib.expiredCount > 0)
          Padding(
            padding: const EdgeInsets.only(left: Space.s3),
            child: Row(children: [
              Icon(Icons.warning_amber_rounded, size: 12, color: c.danger),
              const SizedBox(width: 5),
              Text('${lib.expiredCount} expired',
                  style: t.caption.copyWith(color: c.danger).tnum),
            ]),
          ),
        if (lib.expiringCount > 0)
          Padding(
            padding: const EdgeInsets.only(left: Space.s3),
            child: Text('${lib.expiringCount} expiring',
                style: t.caption.copyWith(color: c.warning).tnum),
          ),
      ],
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
          Row(children: [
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
          ]),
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

class _Group extends StatelessWidget {
  const _Group({required this.group});

  final DocumentGroup group;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(2, Space.s5, 2, Space.s2),
          child: Row(children: [
            Text(
              group.ownerId.isEmpty ? group.ownerType.label : group.ownerId,
              style: t.eyebrow.copyWith(color: c.textDim),
            ),
            // Only when it adds something. With no owner id the heading has
            // already fallen back to the type, and "Other · Other" reads as a
            // rendering fault.
            if (group.ownerId.isNotEmpty) ...[
              const SizedBox(width: Space.s2),
              Text('· ${group.ownerType.label}',
                  style: t.caption.copyWith(color: c.textDim)),
            ],
          ]),
        ),
        Container(
          decoration: BoxDecoration(
            color: c.card,
            borderRadius: Radii.cardBorder,
            border: Border.all(color: c.border),
          ),
          padding: const EdgeInsets.symmetric(horizontal: Space.s3 + 2),
          child: Column(
            children: [
              for (var i = 0; i < group.documents.length; i++) ...[
                _Row(doc: group.documents[i]),
                if (i != group.documents.length - 1)
                  Divider(height: 1, color: c.border),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.doc});

  final DocumentFile doc;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;

    final colour = doc.isExpired
        ? c.danger
        : doc.isExpiringSoon
            ? c.warning
            : c.textMuted;

    return InkWell(
      onTap: () => context.push('/documents/${Uri.encodeComponent(doc.id)}'),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: Space.s3),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: c.tint(colour),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                doc.isPdf ? Icons.picture_as_pdf_outlined : Icons.image_outlined,
                size: 18,
                color: colour,
              ),
            ),
            const SizedBox(width: Space.s3),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(doc.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: t.bodyStrong.copyWith(color: c.text)),
                  const SizedBox(height: 2),
                  Text(doc.subtitle,
                      style: t.caption.copyWith(color: c.textDim).tnum),
                ],
              ),
            ),
            const SizedBox(width: Space.s2),
            _ValidityTag(doc: doc),
          ],
        ),
      ),
    );
  }
}

class _ValidityTag extends StatelessWidget {
  const _ValidityTag({required this.doc});

  final DocumentFile doc;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;

    // Stated, not blank. validity_date is nullable and plenty of documents
    // genuinely never expire — an empty cell reads as missing data and sends
    // someone looking for it.
    if (doc.validityDate == null) {
      return Text('No expiry', style: t.caption.copyWith(color: c.textDim));
    }

    final expired = doc.isExpired;
    final soon = doc.isExpiringSoon;
    if (!expired && !soon) {
      return Text(shortDate(doc.validityDate!),
          style: t.caption.copyWith(color: c.success).tnum);
    }

    final colour = expired ? c.danger : c.warning;
    return Container(
      height: 22,
      padding: const EdgeInsets.symmetric(horizontal: 9),
      decoration:
          BoxDecoration(color: c.tint(colour), borderRadius: Radii.pillBorder),
      alignment: Alignment.center,
      child: Text(
        expiryLabel(doc.validityDate!),
        style: t.caption
            .copyWith(color: colour, fontSize: 11, fontWeight: FontWeight.w600)
            .tnum,
      ),
    );
  }
}
