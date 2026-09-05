import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:open_filex/open_filex.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/theme/app_theme.dart';
import '../../core/theme/tokens.dart';
import '../auth/auth_controller.dart';
import '../auth/session.dart';
import 'document_controller.dart';
import 'models/document.dart';

/// Everything you can do to a document, in one place.
///
/// These lived as private methods on the detail screen, which meant the only
/// way to rename or share a paper was to open it first. Google Drive puts the
/// same actions behind a menu on every row, and that is the right shape here
/// too — an owner clearing out expired insurance certificates should not have
/// to open each one.

Future<void> openDocument(
  BuildContext context,
  WidgetRef ref,
  DocumentFile doc,
) async {
  final messenger = ScaffoldMessenger.of(context);
  messenger.showSnackBar(const SnackBar(content: Text('Fetching the file…')));

  final result = await ref.read(documentControllerProvider.notifier).open(doc);
  if (!context.mounted) return;
  messenger.hideCurrentSnackBar();

  if (result.error != null) {
    messenger.showSnackBar(SnackBar(content: Text(result.error!.message)));
    return;
  }

  final opened = await OpenFilex.open(result.path!);
  if (!context.mounted) return;
  if (opened.type != ResultType.done) {
    // Almost always "no app installed that handles this type" — say which
    // type, so the fix is obvious.
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          opened.type == ResultType.noAppToOpen
              ? 'No app on this phone can open a ${doc.isPdf ? 'PDF' : 'file of this type'}.'
              : "Couldn't open the file.",
        ),
      ),
    );
  }
}

Future<void> renameDocument(
  BuildContext context,
  WidgetRef ref,
  DocumentFile doc,
) async {
  final controller = TextEditingController(text: doc.name);
  final messenger = ScaffoldMessenger.of(context);

  final name = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: ctx.colors.surface3,
      title: const Text('Rename'),
      content: TextField(
        controller: controller,
        autofocus: true,
        decoration: const InputDecoration(labelText: 'Name'),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
          child: const Text('Save'),
        ),
      ],
    ),
  );

  if (name == null || name.isEmpty || name == doc.name) return;
  final err = await ref
      .read(documentControllerProvider.notifier)
      .rename(doc.id, name);
  if (!context.mounted) return;
  messenger.showSnackBar(
    SnackBar(content: Text(err == null ? 'Renamed.' : err.message)),
  );
}

/// F2-19 — the three ways a paper actually leaves this app.
///
/// Sharing used to be one action that silently put a link on the clipboard,
/// which is neither of the two things people asked for: sending the document
/// itself into WhatsApp, and getting a link they can see going somewhere.
///
/// The server's two signing windows map cleanly onto the split — `link` is
/// valid for 24 hours and is what travels to someone else, `copy` for 10
/// minutes and is what gets pasted straight away.
Future<void> shareDocument(
  BuildContext context,
  WidgetRef ref,
  DocumentFile doc,
) async {
  final c = context.colors;

  final choice = await showModalBottomSheet<String>(
    context: context,
    backgroundColor: c.surface3,
    shape: const RoundedRectangleBorder(borderRadius: Radii.sheetBorder),
    builder: (ctx) => SafeArea(
      top: false,
      child: Padding(
        // _Action carries no horizontal padding of its own — the card it
        // normally sits in supplies it — so the sheet has to.
        padding: const EdgeInsets.fromLTRB(
          Space.gutter,
          0,
          Space.gutter,
          Space.s3,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: Space.s2),
              child: Text(
                doc.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: ctx.text.titleM.copyWith(color: ctx.colors.text),
              ),
            ),
            DocumentActionRow(
              icon: Icons.attach_file,
              label: 'Send a copy',
              onTap: () => Navigator.of(ctx).pop('file'),
            ),
            Divider(height: 1, color: ctx.colors.border),
            DocumentActionRow(
              icon: Icons.link,
              label: 'Share a link',
              onTap: () => Navigator.of(ctx).pop('link'),
            ),
            Divider(height: 1, color: ctx.colors.border),
            DocumentActionRow(
              icon: Icons.content_copy_outlined,
              label: 'Copy link',
              onTap: () => Navigator.of(ctx).pop('copy'),
            ),
          ],
        ),
      ),
    ),
  );

  if (choice == null || !context.mounted) return;
  switch (choice) {
    case 'file':
      await _shareFile(context, ref, doc);
    case 'link':
      await _shareLink(context, ref, doc);
    case 'copy':
      await _copyLink(context, ref, doc);
  }
}

/// The document itself, not a link to it. The bytes come down through the
/// authenticated client — the endpoint is cookie-gated, so there is no URL
/// another app could fetch on its own.
Future<void> _shareFile(
  BuildContext context,
  WidgetRef ref,
  DocumentFile doc,
) async {
  final messenger = ScaffoldMessenger.of(context);
  messenger.showSnackBar(
    const SnackBar(content: Text('Getting the file ready…')),
  );

  final result = await ref.read(documentControllerProvider.notifier).open(doc);
  if (!context.mounted) return;
  messenger.hideCurrentSnackBar();

  if (result.error != null) {
    messenger.showSnackBar(SnackBar(content: Text(result.error!.message)));
    return;
  }

  // The cached file is named by document id, which is what the receiving app
  // would show. Override it with the name the user gave the document.
  final ext = doc.fileExtension;
  final base = doc.name.trim().isEmpty ? 'document' : doc.name.trim();
  final filename = base.toLowerCase().endsWith(ext.toLowerCase())
      ? base
      : '$base$ext';

  // A share sheet that cannot open is a snackbar, not a crash report. The
  // reporter treats anything it catches as a defect worth sending, and a
  // phone with nothing to share to is not one.
  try {
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(result.path!, mimeType: doc.mimeType)],
        fileNameOverrides: [filename],
        subject: doc.name,
      ),
    );
  } catch (_) {
    if (!context.mounted) return;
    messenger.showSnackBar(
      const SnackBar(content: Text("Couldn't open the share sheet.")),
    );
  }
}

/// A signed link, handed to the share sheet rather than the clipboard, so
/// the user can see where it is going.
Future<void> _shareLink(
  BuildContext context,
  WidgetRef ref,
  DocumentFile doc,
) async {
  final messenger = ScaffoldMessenger.of(context);
  final result = await ref
      .read(documentControllerProvider.notifier)
      .share(doc.id, mode: 'link');
  if (!context.mounted) return;

  final url = result.url;
  if (url == null) {
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          result.error?.message ?? 'The server did not return a link.',
        ),
      ),
    );
    return;
  }

  try {
    await SharePlus.instance.share(
      ShareParams(
        // The name travels with the link. A bare signed URL in a WhatsApp
        // thread tells the person receiving it nothing about what it opens.
        text: '${doc.name} — $url',
        subject: doc.name,
      ),
    );
  } catch (_) {
    if (!context.mounted) return;
    messenger.showSnackBar(
      const SnackBar(content: Text("Couldn't open the share sheet.")),
    );
  }
}

Future<void> _copyLink(
  BuildContext context,
  WidgetRef ref,
  DocumentFile doc,
) async {
  final messenger = ScaffoldMessenger.of(context);
  final result = await ref
      .read(documentControllerProvider.notifier)
      .share(doc.id, mode: 'copy');
  if (!context.mounted) return;

  final url = result.url;
  if (url == null) {
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          result.error?.message ?? 'The server did not return a link.',
        ),
      ),
    );
    return;
  }

  await Clipboard.setData(ClipboardData(text: url));
  if (!context.mounted) return;
  // Says how long it lasts. A link that has quietly expired looks like the
  // app broke rather than like the link doing its job.
  messenger.showSnackBar(
    const SnackBar(content: Text('Link copied. It works for 10 minutes.')),
  );
}

/// Returns true when the document was actually removed, so a detail screen
/// knows to leave and a list row knows to do nothing — the row it was on has
/// already gone from the library.
Future<bool> deleteDocument(
  BuildContext context,
  WidgetRef ref,
  DocumentFile doc, {
  VoidCallback? onStart,
  VoidCallback? onFailed,
}) async {
  final messenger = ScaffoldMessenger.of(context);

  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: ctx.colors.surface3,
      title: const Text('Delete this document?'),
      content: Text(
        '${doc.name} will be removed from the app. Your team will no longer '
        'see it.',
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

  if (confirmed != true) return false;
  onStart?.call();
  final err = await ref
      .read(documentControllerProvider.notifier)
      .remove(doc.id);
  if (!context.mounted) return false;
  if (err != null) {
    onFailed?.call();
    messenger.showSnackBar(SnackBar(content: Text(err.message)));
    return false;
  }
  messenger.showSnackBar(const SnackBar(content: Text('Deleted.')));
  return true;
}

/// One row in an action sheet. Shared by the detail screen's action card and
/// by the share sheet, so a row means the same thing wherever it appears.
class DocumentActionRow extends StatelessWidget {
  const DocumentActionRow({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.danger = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final colour = danger ? c.danger : c.textMuted;
    return InkWell(
      onTap: onTap,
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
              child: Icon(icon, size: 18, color: colour),
            ),
            const SizedBox(width: Space.s3),
            Expanded(
              child: Text(
                label,
                style: t.bodyStrong.copyWith(color: danger ? c.danger : c.text),
              ),
            ),
            Icon(Icons.chevron_right, size: 18, color: c.textDim),
          ],
        ),
      ),
    );
  }
}

/// The ⋮ menu Drive puts on every row — act on a paper without opening it.
///
/// Gated the same way the detail screen's action card is: a role without the
/// permission sees no row rather than a greyed one.
Future<void> showDocumentMenu(
  BuildContext context,
  WidgetRef ref,
  DocumentFile doc, {
  VoidCallback? onDeleted,
}) async {
  final perms = ref.read(permissionsProvider);
  final c = context.colors;

  final choice = await showModalBottomSheet<String>(
    context: context,
    backgroundColor: c.surface3,
    shape: const RoundedRectangleBorder(borderRadius: Radii.sheetBorder),
    builder: (ctx) => SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          Space.gutter,
          0,
          Space.gutter,
          Space.s3,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: Space.s2),
              child: Text(
                doc.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: ctx.text.titleM.copyWith(color: ctx.colors.text),
              ),
            ),
            DocumentActionRow(
              icon: Icons.open_in_new,
              label: 'Open',
              onTap: () => Navigator.of(ctx).pop('open'),
            ),
            if (perms.can(Res.documents, Act.share)) ...[
              Divider(height: 1, color: ctx.colors.border),
              DocumentActionRow(
                icon: Icons.ios_share,
                label: 'Share',
                onTap: () => Navigator.of(ctx).pop('share'),
              ),
            ],
            if (perms.can(Res.documents, Act.update)) ...[
              Divider(height: 1, color: ctx.colors.border),
              DocumentActionRow(
                icon: Icons.drive_file_rename_outline,
                label: 'Rename',
                onTap: () => Navigator.of(ctx).pop('rename'),
              ),
            ],
            if (perms.can(Res.documents, Act.delete)) ...[
              Divider(height: 1, color: ctx.colors.border),
              DocumentActionRow(
                icon: Icons.delete_outline,
                label: 'Delete',
                danger: true,
                onTap: () => Navigator.of(ctx).pop('delete'),
              ),
            ],
          ],
        ),
      ),
    ),
  );

  if (choice == null || !context.mounted) return;
  switch (choice) {
    case 'open':
      await openDocument(context, ref, doc);
    case 'share':
      await shareDocument(context, ref, doc);
    case 'rename':
      await renameDocument(context, ref, doc);
    case 'delete':
      if (await deleteDocument(context, ref, doc)) onDeleted?.call();
  }
}
