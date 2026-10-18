import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

import '../../../core/error/api_error.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../contacts_controller.dart';
import '../models/contact.dart';

/// What the driver record says about the licence photo.
///
/// `license_photo_url` holds a private S3 key, not a link; only the signed
/// URL that `GET /drivers/:id` adds is viewable, and it lasts an hour. A
/// list row (or a cached one) has the key and no signed URL, so the card
/// knows a photo exists before it can show it.
({bool has, String? url}) licencePhotoOf(Contact driver) {
  String? s(String k) {
    final v = driver.raw[k]?.toString().trim();
    return v == null || v.isEmpty || v == 'null' ? null : v;
  }

  final url = s('license_photo_signed_url');
  return (
    has:
        url != null ||
        s('license_photo_key') != null ||
        s('license_photo_url') != null,
    url: url,
  );
}

/// F-149 — the driver's licence photo on their profile: see it, take it,
/// replace it.
class LicencePhotoCard extends ConsumerStatefulWidget {
  const LicencePhotoCard({
    super.key,
    required this.driver,
    required this.canEdit,
    required this.onUploaded,
  });

  final Contact driver;
  final bool canEdit;

  /// Called once the server has the photo, to fetch the record with its new
  /// signed URL.
  final Future<void> Function() onUploaded;

  @override
  ConsumerState<LicencePhotoCard> createState() => _LicencePhotoCardState();
}

class _LicencePhotoCardState extends ConsumerState<LicencePhotoCard> {
  bool _uploading = false;

  /// The server takes 5 MB; a phone photo is often more. A licence stays
  /// legible at 1600 px.
  Future<File> _shrink(File file) async {
    try {
      final dir = await getTemporaryDirectory();
      final out = await FlutterImageCompress.compressAndGetFile(
        file.absolute.path,
        '${dir.path}/licence_${DateTime.now().millisecondsSinceEpoch}.jpg',
        quality: 80,
        minWidth: 1600,
        minHeight: 1600,
      );
      return out == null ? file : File(out.path);
    } catch (_) {
      return file;
    }
  }

  Future<void> _take() async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('Take a photo'),
              onTap: () => Navigator.pop(ctx, ImageSource.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Choose from gallery'),
              onTap: () => Navigator.pop(ctx, ImageSource.gallery),
            ),
          ],
        ),
      ),
    );
    if (source == null || !mounted) return;
    final picked = await ImagePicker().pickImage(source: source);
    if (picked == null || !mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    setState(() => _uploading = true);
    try {
      final file = await _shrink(File(picked.path));
      await ref
          .read(contactsRepositoryProvider)
          .uploadLicencePhoto(widget.driver.id, file);
      messenger.showSnackBar(
        const SnackBar(content: Text('Licence photo saved.')),
      );
      await widget.onUploaded();
    } on ApiError catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            e.isTransport ? 'No signal. The photo was not saved.' : e.message,
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  void _view(String url) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => Scaffold(
          backgroundColor: Colors.black,
          appBar: AppBar(
            backgroundColor: Colors.black,
            foregroundColor: Colors.white,
            title: Text('${widget.driver.name} · licence'),
          ),
          body: Center(
            child: InteractiveViewer(
              maxScale: 5,
              child: Image.network(url, fit: BoxFit.contain),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final photo = licencePhotoOf(widget.driver);
    final url = photo.url;

    Widget thumb;
    if (url != null) {
      thumb = GestureDetector(
        onTap: () => _view(url),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Image.network(
            url,
            key: const Key('licence-thumb'),
            width: 72,
            height: 48,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => _placeholder(c),
          ),
        ),
      );
    } else {
      thumb = _placeholder(c);
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(Space.s4),
        child: Row(
          children: [
            thumb,
            const SizedBox(width: Space.s3),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Licence photo',
                    style: t.bodyStrong.copyWith(color: c.text),
                  ),
                  Text(
                    photo.has
                        ? (url == null
                              ? 'Saved — opens when there is signal'
                              : 'Tap to see it full size')
                        : 'Not added yet',
                    style: t.caption.copyWith(color: c.textMuted),
                  ),
                ],
              ),
            ),
            if (widget.canEdit)
              _uploading
                  ? const SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : TextButton(
                      onPressed: _take,
                      child: Text(photo.has ? 'Replace' : 'Add'),
                    ),
          ],
        ),
      ),
    );
  }

  Widget _placeholder(AppColors c) => Container(
    width: 72,
    height: 48,
    decoration: BoxDecoration(
      color: c.surface2,
      borderRadius: BorderRadius.circular(8),
    ),
    child: Icon(Icons.badge_outlined, color: c.textDim),
  );
}
