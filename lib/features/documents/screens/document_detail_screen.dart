import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/time/ist.dart';
import '../../../ui/widgets/states.dart';
import '../../auth/auth_controller.dart';
import '../../auth/session.dart';
import '../document_controller.dart';
import '../document_actions.dart';
import '../models/document.dart';

/// Board 37 — F2-16, F2-17, F2-18, F2-19.
class DocumentDetailScreen extends ConsumerStatefulWidget {
  const DocumentDetailScreen({super.key, required this.id});

  final String id;

  @override
  ConsumerState<DocumentDetailScreen> createState() =>
      _DocumentDetailScreenState();
}

class _DocumentDetailScreenState extends ConsumerState<DocumentDetailScreen> {
  /// The row leaves the library the moment the delete lands, which would flip
  /// this screen to "not found" for the frame before it pops. Hold that.
  bool _deleting = false;

  String get id => widget.id;

  /// Wraps the shared action with the two things only this screen can do:
  /// hold the spinner while it runs, and leave once the document is gone.
  Future<void> _delete(
    BuildContext context,
    WidgetRef ref,
    DocumentFile doc,
  ) async {
    final router = GoRouter.of(context);
    final gone = await deleteDocument(
      context,
      ref,
      doc,
      onStart: () => setState(() => _deleting = true),
      onFailed: () => setState(() => _deleting = false),
    );
    if (gone) router.pop();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final state = ref.watch(documentControllerProvider);
    final doc = ref.watch(documentByIdProvider(id));
    final perms = ref.watch(permissionsProvider);

    if (doc == null) {
      return Scaffold(
        backgroundColor: c.bg,
        appBar: AppBar(
          leading: IconButton(
            tooltip: 'Back',
            icon: const Icon(Icons.arrow_back),
            onPressed: () => context.pop(),
          ),
        ),
        // Three different nulls, and they are not the same thing to a reader:
        // still loading, on the way out, or genuinely not here.
        body: (!state.hasData || _deleting)
            ? const Center(child: CircularProgressIndicator())
            : Center(
                child: Padding(
                  padding: const EdgeInsets.all(Space.s6),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.help_outline, size: 40, color: c.textDim),
                      const SizedBox(height: Space.s4),
                      Text(
                        'This document is no longer here',
                        style: t.bodyStrong.copyWith(color: c.text),
                      ),
                      const SizedBox(height: Space.s2),
                      Text(
                        'It may have been deleted by someone on your team.',
                        textAlign: TextAlign.center,
                        style: t.body.copyWith(color: c.textMuted),
                      ),
                      const SizedBox(height: Space.s5),
                      OutlinedButton(
                        onPressed: () => context.pop(),
                        child: const Text('Back to documents'),
                      ),
                    ],
                  ),
                ),
              ),
      );
    }

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.pop(),
        ),
        title: Text(doc.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          Space.gutter,
          0,
          Space.gutter,
          Space.s8,
        ),
        children: [
          _Preview(doc: doc),
          const SizedBox(height: Space.s3 + 2),
          Wrap(
            spacing: Space.s2,
            runSpacing: Space.s2,
            children: [
              _ValidityBadge(doc: doc),
              if (doc.docType != null)
                _Tag(label: doc.docType!, colour: c.textMuted),
            ],
          ),

          // The model records what the bytes actually are, deliberately not
          // what the upload claimed. When the two disagree the file is not
          // what its extension says, and the viewer says so rather than
          // trying to render it.
          if (doc.typeMismatch) ...[
            const SizedBox(height: Space.s3 + 2),
            _Note(
              icon: Icons.report_gmailerrorred_outlined,
              colour: c.warning,
              text:
                  "This file says it is ${doc.mimeType}, but its contents "
                  'look like ${doc.detectedType}. Download it before relying '
                  'on it.',
            ),
          ],

          const SizedBox(height: Space.s3 + 2),
          Container(
            padding: const EdgeInsets.all(Space.s4),
            decoration: BoxDecoration(
              color: c.card,
              borderRadius: Radii.cardBorder,
              border: Border.all(color: c.border),
            ),
            child: Column(
              children: [
                _kv(
                  context,
                  'Belongs to',
                  doc.ownerId.isEmpty ? doc.ownerType.label : doc.ownerId,
                ),
                _kv(context, 'Filed under', doc.ownerType.label),
                if (doc.uploadedDate != null)
                  _kv(context, 'Uploaded', longDate(doc.uploadedDate!)),
                if (doc.sizeLabel.isNotEmpty)
                  _kv(context, 'Size', doc.sizeLabel),
                if (doc.mimeType != null)
                  _kv(context, 'File type', doc.mimeType!),
              ],
            ),
          ),

          const SizedBox(height: Space.s3),
          Container(
            decoration: BoxDecoration(
              color: c.card,
              borderRadius: Radii.cardBorder,
              border: Border.all(color: c.border),
            ),
            padding: const EdgeInsets.symmetric(horizontal: Space.s3 + 2),
            child: Column(
              children: [
                DocumentActionRow(
                  icon: Icons.open_in_new,
                  label: 'Open',
                  onTap: () => openDocument(context, ref, doc),
                ),
                // Gated, not disabled. A role without the permission does not
                // see a greyed row — it sees no row.
                if (perms.can(Res.documents, Act.update)) ...[
                  Divider(height: 1, color: c.border),
                  DocumentActionRow(
                    icon: Icons.drive_file_rename_outline,
                    label: 'Rename',
                    onTap: () => renameDocument(context, ref, doc),
                  ),
                ],
                if (perms.can(Res.documents, Act.share)) ...[
                  Divider(height: 1, color: c.border),
                  DocumentActionRow(
                    icon: Icons.ios_share,
                    label: 'Share',
                    onTap: () => shareDocument(context, ref, doc),
                  ),
                ],
                if (perms.can(Res.documents, Act.delete)) ...[
                  Divider(height: 1, color: c.border),
                  DocumentActionRow(
                    icon: Icons.delete_outline,
                    label: 'Delete',
                    danger: true,
                    onTap: () => _delete(context, ref, doc),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
      bottomNavigationBar: doc.isExpired
          ? SafeArea(
              child: Container(
                decoration: BoxDecoration(
                  color: c.bg,
                  border: Border(top: BorderSide(color: c.border)),
                ),
                padding: const EdgeInsets.fromLTRB(
                  Space.gutter,
                  Space.s3,
                  Space.gutter,
                  Space.s3,
                ),
                // An expired document has exactly one useful next action.
                child: FilledButton.icon(
                  onPressed: () => context.push('/documents/new'),
                  icon: const Icon(Icons.add, size: 18),
                  label: Text(
                    'Upload the renewal',
                    style: t.bodyStrong.copyWith(color: c.onPrimary),
                  ),
                ),
              ),
            )
          : null,
    );
  }

  static Widget _kv(BuildContext context, String k, String v) {
    final c = context.colors;
    final t = context.text;
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s3 - 1),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(k, style: t.label.copyWith(color: c.textMuted)),
          const SizedBox(width: Space.s4),
          Expanded(
            child: Text(
              v,
              textAlign: TextAlign.right,
              style: t.label.copyWith(color: c.text).tnum,
            ),
          ),
        ],
      ),
    );
  }

  /// F2-16. The bytes come down through the authenticated client and then go
  /// to whatever app the phone uses for that type.
  ///
  /// It cannot be a `launchUrl` to the endpoint: the session is an httpOnly
  /// cookie in this app's jar, so the system browser would get a 401.
}

/// F2-16 — the document, drawn rather than described.
///
/// This used to be an icon and the words "Tap Open to view", which is a
/// placeholder wearing a preview's clothes: you had to leave the app to find
/// out whether you had the right paper.
///
/// Images are fetched and rendered here. PDFs are not — no PDF engine is
/// bundled, and adding one is a real dependency decision rather than
/// something to slip in — so they keep an honest placeholder that says the
/// phone will open it.
///
/// The bytes come down through the authenticated client, so this only works
/// online. That is the same trade the rest of the feature makes: the app
/// caches the document *index*, never the files.
class _Preview extends ConsumerStatefulWidget {
  const _Preview({required this.doc});

  final DocumentFile doc;

  @override
  ConsumerState<_Preview> createState() => _PreviewState();
}

class _PreviewState extends ConsumerState<_Preview> {
  String? _path;
  bool _loading = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    if (widget.doc.canPreviewInApp) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _load());
    }
  }

  Future<void> _load() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _failed = false;
    });
    final result = await ref
        .read(documentControllerProvider.notifier)
        // A retry is a retry: if the first attempt left a truncated file, the
        // cached copy is the thing that needs replacing.
        .open(widget.doc, force: _failed);
    if (!mounted) return;
    setState(() {
      _loading = false;
      _path = result.path;
      _failed = result.path == null;
    });
  }

  void _fullScreen() {
    final path = _path;
    if (path == null) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => _FullScreenImage(path: path, title: widget.doc.name),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;

    final path = _path;
    if (path != null) {
      return GestureDetector(
        onTap: _fullScreen,
        child: Container(
          height: 220,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: c.surface2,
            borderRadius: Radii.cardBorder,
            border: Border.all(color: c.border),
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              Image.file(
                File(path),
                fit: BoxFit.cover,
                // A file that decodes to nothing must not throw inside a
                // build — fall back to the same placeholder as a failed fetch.
                errorBuilder: (_, _, _) => _Placeholder(
                  doc: widget.doc,
                  note: 'This file could not be displayed.',
                  onRetry: null,
                ),
              ),
              Positioned(
                right: Space.s2,
                bottom: Space.s2,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0x99000000),
                    borderRadius: Radii.pillBorder,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.zoom_out_map,
                        size: 12,
                        color: Colors.white,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        'Tap to zoom',
                        style: t.caption.copyWith(
                          color: Colors.white,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (_loading) {
      return const SkeletonBox(width: double.infinity, height: 220, radius: 12);
    }

    return _Placeholder(
      doc: widget.doc,
      note: _failed
          ? "Couldn't load a preview. You may be offline."
          : (widget.doc.typeMismatch
                ? 'This file is not the type it claims to be.'
                : 'Open to view this on your phone.'),
      onRetry: _failed ? _load : null,
    );
  }
}

class _Placeholder extends StatelessWidget {
  const _Placeholder({
    required this.doc,
    required this.note,
    required this.onRetry,
  });

  final DocumentFile doc;
  final String note;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return Container(
      height: 220,
      decoration: BoxDecoration(
        color: c.surface2,
        borderRadius: Radii.cardBorder,
        border: Border.all(color: c.border),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            doc.isPdf ? Icons.picture_as_pdf_outlined : Icons.image_outlined,
            size: 44,
            color: c.textDim,
          ),
          const SizedBox(height: Space.s3),
          Text(
            doc.isPdf ? 'PDF' : (doc.mimeType ?? 'File'),
            style: t.label.copyWith(color: c.textMuted),
          ),
          const SizedBox(height: 4),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: Space.s5),
            child: Text(
              note,
              textAlign: TextAlign.center,
              style: t.caption.copyWith(color: c.textDim),
            ),
          ),
          if (onRetry != null) ...[
            const SizedBox(height: Space.s3),
            OutlinedButton(onPressed: onRetry, child: const Text('Try again')),
          ],
        ],
      ),
    );
  }
}

/// Pinch and pan, on black. The paper is the whole point of the screen, so
/// nothing else is on it.
class _FullScreenImage extends StatelessWidget {
  const _FullScreenImage({required this.path, required this.title});

  final String path;
  final String title;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: Colors.white, fontSize: 15),
        ),
      ),
      body: Center(
        child: InteractiveViewer(
          minScale: 1,
          maxScale: 5,
          child: Image.file(File(path), fit: BoxFit.contain),
        ),
      ),
    );
  }
}

class _ValidityBadge extends StatelessWidget {
  const _ValidityBadge({required this.doc});

  final DocumentFile doc;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    if (doc.validityDate == null) {
      return _Tag(label: 'No expiry', colour: c.textDim);
    }
    final colour = doc.isExpired
        ? c.danger
        : doc.isExpiringSoon
        ? c.warning
        : c.success;
    return _Tag(label: expiryLabel(doc.validityDate!), colour: colour);
  }
}

class _Tag extends StatelessWidget {
  const _Tag({required this.label, required this.colour});

  final String label;
  final Color colour;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    // No `alignment:` here. Wrap hands its children a *bounded* maxWidth, and
    // a Container with an alignment expands to fill whatever it is given — so
    // an aligned badge stretches to the full row and every tag lands on a line
    // of its own. A min-sized Row shrink-wraps and still centres vertically.
    return Container(
      height: 22,
      padding: const EdgeInsets.symmetric(horizontal: 9),
      decoration: BoxDecoration(
        color: c.tint(colour),
        borderRadius: Radii.pillBorder,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: context.text.caption
                .copyWith(
                  color: colour,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                )
                .tnum,
          ),
        ],
      ),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note({required this.icon, required this.colour, required this.text});

  final IconData icon;
  final Color colour;
  final String text;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      padding: const EdgeInsets.all(Space.s3),
      decoration: BoxDecoration(
        color: c.tint(colour),
        borderRadius: Radii.controlBorder,
        border: Border.all(color: colour.withValues(alpha: 0.30)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: colour),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              text,
              style: context.text.caption.copyWith(color: colour, height: 1.5),
            ),
          ),
        ],
      ),
    );
  }
}
