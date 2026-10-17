import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

/// An e-way bill paper from the camera or a file, ready to send: a photo
/// shrunk to a size the AI reads well, a PDF or picture as it is.
typedef EwbFile = ({File file, String mime});

/// The server's ceiling for both `/trips/:id/ewb` and `/tools/ocr/ewb`
/// (multer, 10 MB).
const ewbMaxBytes = 10 * 1024 * 1024;

/// Asks camera or file, and returns the paper — or null if the person backed
/// out, or (after saying so) the file was too big.
///
/// Shared by the trip's e-way bill card and the new-trip form, which used to
/// differ only in where the file went next.
Future<EwbFile?> pickEwbFile(BuildContext context) async {
  final source = await showModalBottomSheet<String>(
    context: context,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Icons.photo_camera_outlined),
            title: const Text('Take a photo'),
            onTap: () => Navigator.of(ctx).pop('camera'),
          ),
          ListTile(
            leading: const Icon(Icons.picture_as_pdf_outlined),
            title: const Text('Choose the PDF or a picture'),
            subtitle: const Text('A PDF reads best'),
            onTap: () => Navigator.of(ctx).pop('file'),
          ),
        ],
      ),
    ),
  );
  if (source == null || !context.mounted) return null;

  late File file;
  var mime = 'image/jpeg';
  if (source == 'camera') {
    final shot = await ImagePicker().pickImage(
      source: ImageSource.camera,
      imageQuality: 85,
      maxWidth: 2000,
    );
    if (shot == null) return null;
    file = File(shot.path);
    try {
      final dir = await getTemporaryDirectory();
      final result = await FlutterImageCompress.compressAndGetFile(
        file.absolute.path,
        '${dir.path}/ewb_${DateTime.now().millisecondsSinceEpoch}.jpg',
        quality: 78,
        minWidth: 1600,
        minHeight: 1600,
      );
      if (result != null) file = File(result.path);
    } catch (_) {
      // Compression is an optimisation; the original still uploads.
    }
  } else {
    final picked = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: const ['pdf', 'jpg', 'jpeg', 'png'],
    );
    final path = picked?.path;
    if (path == null) return null;
    file = File(path);
    mime = ewbMimeOf(path);
  }

  if (await file.length() > ewbMaxBytes) {
    if (context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('That file is over 10 MB.')));
    }
    return null;
  }
  return (file: file, mime: mime);
}

String ewbMimeOf(String path) {
  final lower = path.toLowerCase();
  return lower.endsWith('.pdf')
      ? 'application/pdf'
      : lower.endsWith('.png')
      ? 'image/png'
      : 'image/jpeg';
}
