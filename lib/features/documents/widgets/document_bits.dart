import 'dart:io';

import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/time/ist.dart';
import '../document_controller.dart';
import '../models/document.dart';

/// The pieces both the library root and a folder draw.
///
/// Kept together so a folder tile and a file tile can never drift apart in
/// height, radius or icon size — the two sit in the same grid.

/// An owner's papers, as a folder.
///
/// The badge is the point of the tile: a folder with an expired paper inside
/// has to say so before it is opened, or the redesign has buried the one thing
/// the old flat list did well.
class FolderTile extends StatelessWidget {
  const FolderTile({
    super.key,
    required this.group,
    required this.grid,
    required this.onTap,
  });

  final DocumentGroup group;
  final bool grid;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;

    final expired = group.expiredCount;
    final expiring = group.expiringCount;
    final colour = expired > 0
        ? c.danger
        : (expiring > 0 ? c.warning : c.textMuted);

    final title = group.ownerId.isEmpty ? group.ownerType.label : group.ownerId;
    final n = group.documents.length;
    final unit = n == 1 ? 'file' : 'files';
    final subtitle = '${group.ownerType.label}  ·  $n $unit';

    final badge = expired > 0
        ? '$expired expired'
        : (expiring > 0 ? '$expiring expiring' : null);

    if (grid) {
      return _Tile(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.folder_rounded, size: 26, color: colour),
                const Spacer(),
                if (badge != null) _Dot(colour: colour),
              ],
            ),
            const Spacer(),
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: t.bodyStrong.copyWith(color: c.text),
            ),
            const SizedBox(height: 2),
            Text(
              badge ?? subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: t.caption.copyWith(
                color: badge == null ? c.textDim : colour,
              ),
            ),
          ],
        ),
      );
    }

    return _Row(
      onTap: onTap,
      leading: Icon(Icons.folder_rounded, size: 24, color: colour),
      title: title,
      subtitle: subtitle,
      trailingText: badge,
      trailingColour: colour,
    );
  }
}

/// One document.
class FileTile extends StatelessWidget {
  const FileTile({
    super.key,
    required this.doc,
    required this.grid,
    required this.onTap,
    this.onMenu,
    this.showOwner = false,
  });

  final DocumentFile doc;
  final bool grid;
  final VoidCallback onTap;

  /// The ⋮ affordance. Null hides it — a place that offers no actions should
  /// not draw a control that does nothing.
  final VoidCallback? onMenu;

  /// Search results are flat, so a row there has to say which lorry or driver
  /// it belongs to — without it the list is a pile of files all called
  /// Insurance.
  final bool showOwner;

  IconData get _icon => doc.isPdf
      ? Icons.picture_as_pdf_rounded
      : (doc.isImage ? Icons.image_rounded : Icons.insert_drive_file_rounded);

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;

    final colour = doc.isExpired
        ? c.danger
        : (doc.isExpiringSoon ? c.warning : c.textMuted);

    final validity = doc.validityDate == null
        ? null
        : expiryLabel(doc.validityDate!);

    final second = showOwner && doc.ownerId.isNotEmpty
        ? '${doc.ownerId}  ·  ${doc.subtitle}'
        : doc.subtitle;

    if (grid) {
      return _Tile(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                _Thumb(doc: doc, fallbackIcon: _icon, colour: colour),
                const Spacer(),
                if (doc.isExpired || doc.isExpiringSoon)
                  Padding(
                    padding: const EdgeInsets.only(right: 2),
                    child: _Dot(colour: colour),
                  ),
                if (onMenu != null) _MenuButton(onTap: onMenu!, compact: true),
              ],
            ),
            const Spacer(),
            Text(
              doc.name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: t.label.copyWith(color: c.text, height: 1.3),
            ),
            const SizedBox(height: 3),
            Text(
              validity ?? doc.sizeLabel,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: t.caption.copyWith(
                color: validity == null ? c.textDim : colour,
                fontSize: 11,
              ),
            ),
          ],
        ),
      );
    }

    return _Row(
      onTap: onTap,
      leading: Icon(_icon, size: 22, color: colour),
      title: doc.name,
      subtitle: second,
      trailingText: validity,
      trailingColour: doc.isExpired || doc.isExpiringSoon ? colour : c.textDim,
      onMenu: onMenu,
    );
  }
}

/// A small state dot for a grid tile, where there is no room for words.
class _Dot extends StatelessWidget {
  const _Dot({required this.colour});

  final Color colour;

  @override
  Widget build(BuildContext context) => Container(
    width: 7,
    height: 7,
    decoration: BoxDecoration(color: colour, shape: BoxShape.circle),
  );
}

/// The grid cell. Fixed aspect from the caller, so folders and files line up
/// on the same row.
class _Tile extends StatelessWidget {
  const _Tile({required this.child, required this.onTap});

  final Widget child;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Material(
      color: c.card,
      borderRadius: Radii.cardBorder,
      child: InkWell(
        onTap: onTap,
        borderRadius: Radii.cardBorder,
        child: Container(
          padding: const EdgeInsets.all(Space.s3 + 2),
          decoration: BoxDecoration(
            borderRadius: Radii.cardBorder,
            border: Border.all(color: c.border),
          ),
          child: child,
        ),
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    required this.onTap,
    required this.leading,
    required this.title,
    required this.subtitle,
    this.trailingText,
    this.trailingColour,
    this.onMenu,
  });

  final VoidCallback onTap;
  final Widget leading;
  final String title;
  final String subtitle;
  final String? trailingText;
  final Color? trailingColour;
  final VoidCallback? onMenu;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: Space.s3),
        child: Row(
          children: [
            SizedBox(width: 30, child: Center(child: leading)),
            const SizedBox(width: Space.s3),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.body.copyWith(color: c.text),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.caption.copyWith(color: c.textDim).tnum,
                  ),
                ],
              ),
            ),
            if (trailingText != null) ...[
              const SizedBox(width: Space.s2),
              Text(
                trailingText!,
                style: t.caption.copyWith(color: trailingColour).tnum,
              ),
            ],
            // A file row ends in ⋮, a folder row in a chevron. The two say
            // different things: one opens, the other offers.
            if (onMenu != null)
              _MenuButton(onTap: onMenu!)
            else
              Icon(Icons.chevron_right, size: 18, color: c.textDim),
          ],
        ),
      ),
    );
  }
}

/// The ⋮ affordance.
///
/// Sized to the 48dp minimum in a list, where a thumb has room; trimmed in a
/// grid tile, where it shares the top edge with a state dot and the tile is
/// itself the larger target.
class _MenuButton extends StatelessWidget {
  const _MenuButton({required this.onTap, this.compact = false});

  final VoidCallback onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final side = compact ? 26.0 : Space.touch;
    return Semantics(
      button: true,
      label: 'More actions',
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: SizedBox(
          width: side,
          height: side,
          child: Icon(
            Icons.more_vert,
            size: compact ? 16 : 18,
            color: c.textDim,
          ),
        ),
      ),
    );
  }
}

/// An image tile shows the image, when the phone already has it.
///
/// Drive can do this for everything because it has server-side thumbnails.
/// This backend has none, so fetching one per tile would mean downloading a
/// whole screen of documents to draw a grid. Instead the tile shows what is
/// already cached from a previous open, and the icon otherwise — the library
/// gets more visual the more of it you have actually used.
class _Thumb extends StatelessWidget {
  const _Thumb({
    required this.doc,
    required this.fallbackIcon,
    required this.colour,
  });

  final DocumentFile doc;
  final IconData fallbackIcon;
  final Color colour;

  @override
  Widget build(BuildContext context) {
    final icon = Icon(fallbackIcon, size: 24, color: colour);
    if (!doc.canPreviewInApp) return icon;

    return FutureBuilder<File?>(
      future: cachedDocumentFile(doc),
      builder: (context, snap) {
        final file = snap.data;
        if (file == null) return icon;
        return ClipRRect(
          borderRadius: BorderRadius.circular(7),
          child: Image.file(
            file,
            width: 34,
            height: 34,
            fit: BoxFit.cover,
            // A cached file that will not decode falls back rather than
            // throwing inside a grid builder.
            errorBuilder: (_, _, _) => icon,
          ),
        );
      },
    );
  }
}
