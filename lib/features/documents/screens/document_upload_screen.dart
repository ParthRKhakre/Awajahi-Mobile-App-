import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

import '../../../core/providers.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/time/ist.dart';
import '../../compliance/compliance_controller.dart';
import '../document_controller.dart';
import '../models/document.dart';
import '../../share/share_intake.dart';

/// Board 36 — F2-12, F2-13, F2-14, F2-15.
///
/// The server caps at 5 MB and accepts only JPEG, PNG and PDF
/// (`uploadMiddleware`). Images are compressed here rather than after a 413:
/// finding out an upload was too big *after* waiting through it on 2G is the
/// worst possible order.
const _maxBytes = 5 * 1024 * 1024;

/// Suggestions, not an enum. `doc_type` is free text on the model, because a
/// fixed list would be wrong for a trade with regional paperwork.
const _docTypes = [
  'RC',
  'Insurance',
  'Permit',
  'PUC',
  'Road Tax',
  'Fitness',
  'Driving licence',
  'POD',
  'E-way bill',
  'Invoice',
  'Agreement',
];

class DocumentUploadScreen extends ConsumerStatefulWidget {
  const DocumentUploadScreen({super.key, this.initialFile});

  /// A photo or PDF shared from another app (mobile sheet #28), attached as
  /// the screen opens.
  final SharedFile? initialFile;

  @override
  ConsumerState<DocumentUploadScreen> createState() =>
      _DocumentUploadScreenState();
}

class _DocumentUploadScreenState extends ConsumerState<DocumentUploadScreen> {
  File? _file;
  String? _mime;
  int? _bytes;

  DocOwner _owner = DocOwner.lorry;
  final _ownerId = TextEditingController();
  final _name = TextEditingController();
  String? _docType;
  DateTime? _validity;

  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final shared = widget.initialFile;
    if (shared != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _adopt(
            File(shared.path),
            shared.mime,
            suggested: _cleanName(shared.name),
          );
        }
      });
    }
  }

  @override
  void dispose() {
    _ownerId.dispose();
    _name.dispose();
    super.dispose();
  }

  /// Bytes as a person reads them. Anything under a megabyte was rendering
  /// as "0.0 MB", which looks like the file failed to attach.
  static String _sizeLabel(int b) {
    if (b < 1024) return '$b B';
    if (b < 1024 * 1024) return '${(b / 1024).round()} KB';
    return '${(b / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  /// A filename worth showing. image_picker hands back its own temp name --
  /// "scaled_dc8514e8-384d-4519-96b3-5a09e5c4.jpg" -- which is not a document
  /// name anyone would choose, so a camera or gallery pick passes its own
  /// suggestion instead and this only ever cleans up a real file's name.
  static String _cleanName(String path) {
    final base = path.split(Platform.pathSeparator).last;
    final dot = base.lastIndexOf('.');
    final stem = dot > 0 ? base.substring(0, dot) : base;
    return stem.trim().isEmpty ? '' : stem;
  }

  Future<void> _adopt(File file, String mime, {String? suggested}) async {
    var chosen = file;
    var length = await file.length();

    // Only images can be compressed; a PDF over the cap has to be refused.
    if (mime.startsWith('image/') && length > _maxBytes) {
      final dir = await getTemporaryDirectory();
      final out =
          '${dir.path}/doc_${DateTime.now().millisecondsSinceEpoch}.jpg';
      final result = await FlutterImageCompress.compressAndGetFile(
        file.absolute.path,
        out,
        quality: 78,
        minWidth: 1600,
        minHeight: 1600,
      );
      if (result != null) {
        chosen = File(result.path);
        length = await chosen.length();
        mime = 'image/jpeg';
      }
    }

    if (length > _maxBytes) {
      setState(
        () => _error = 'That file is ${_sizeLabel(length)}. The limit is 5 MB.',
      );
      return;
    }

    setState(() {
      _file = chosen;
      _mime = mime;
      _bytes = length;
      _error = null;
      if (_name.text.trim().isEmpty) {
        _name.text = suggested ?? _cleanName(chosen.path);
      }
    });
  }

  Future<void> _fromCamera() async {
    final shot = await ImagePicker().pickImage(
      source: ImageSource.camera,
      imageQuality: 85,
      maxWidth: 2000,
    );
    if (shot != null) {
      await _adopt(
        File(shot.path),
        'image/jpeg',
        suggested: 'Photo ${shortDate(nowIst())}',
      );
    }
  }

  Future<void> _fromGallery() async {
    final shot = await ImagePicker().pickImage(source: ImageSource.gallery);
    if (shot != null) {
      await _adopt(
        File(shot.path),
        shot.path.toLowerCase().endsWith('.png') ? 'image/png' : 'image/jpeg',
        suggested: 'Photo ${shortDate(nowIst())}',
      );
    }
  }

  /// F2-13 — the file picker, restricted to what the server actually accepts.
  Future<void> _fromFiles() async {
    // file_picker 12: a static single-file API. pickFiles + allowMultiple is
    // deprecated.
    final picked = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: const ['pdf', 'jpg', 'jpeg', 'png'],
    );
    final path = picked?.path;
    if (path == null) return;
    final lower = path.toLowerCase();
    final mime = lower.endsWith('.pdf')
        ? 'application/pdf'
        : lower.endsWith('.png')
        ? 'image/png'
        : 'image/jpeg';
    await _adopt(File(path), mime);
  }

  bool get _valid =>
      _file != null &&
      _ownerId.text.trim().isNotEmpty &&
      _name.text.trim().isNotEmpty;

  Future<void> _submit() async {
    if (!_valid || _busy) return;
    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    final online = ref.read(isOnlineProvider);

    final err = await ref
        .read(documentControllerProvider.notifier)
        .upload(
          file: _file!,
          ownerType: _owner,
          ownerId: _ownerId.text.trim(),
          displayName: _name.text.trim(),
          docType: _docType,
          validityDate: _validity,
          mimeType: _mime ?? 'application/octet-stream',
        );

    if (!mounted) return;
    setState(() => _busy = false);
    if (err != null) {
      setState(() => _error = err.message);
      return;
    }
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          online
              ? 'Uploading ${_name.text.trim()}.'
              : "Saved. It'll upload when you have signal.",
        ),
      ),
    );
    context.pop();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;

    // Lorry plates come free from the fleet cache the challan and compliance
    // screens already keep, so the picker works offline.
    final plates = _owner == DocOwner.lorry
        ? (ref.watch(complianceControllerProvider).fleet?.trucks ?? [])
              .map((x) => x.truckNo)
              .toList()
        : const <String>[];

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Close',
          icon: const Icon(Icons.close),
          onPressed: () => context.pop(),
        ),
        title: const Text('New document'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          Space.gutter,
          0,
          Space.gutter,
          Space.s8,
        ),
        children: [
          if (_file == null) _picker(c, t) else _chosen(c, t),
          if (_error != null) ...[
            const SizedBox(height: Space.s3),
            Text(_error!, style: t.label.copyWith(color: c.danger)),
          ],
          const SizedBox(height: Space.s5),

          Text('Belongs to', style: t.label.copyWith(color: c.textMuted)),
          const SizedBox(height: 9),
          Wrap(
            spacing: Space.s2,
            runSpacing: Space.s2,
            children: [
              for (final o in DocOwner.values)
                _Chip(
                  label: o.label,
                  on: _owner == o,
                  onTap: () => setState(() {
                    _owner = o;
                    _ownerId.clear();
                  }),
                ),
            ],
          ),
          const SizedBox(height: Space.s4),
          if (plates.isNotEmpty) ...[
            Wrap(
              spacing: Space.s2,
              runSpacing: Space.s2,
              children: [
                for (final p in plates)
                  _Chip(
                    label: p,
                    on: _ownerId.text.trim() == p,
                    onTap: () => setState(() => _ownerId.text = p),
                  ),
              ],
            ),
            const SizedBox(height: Space.s3),
          ],
          TextField(
            controller: _ownerId,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              labelText: '${_owner.label} reference',
              hintText: _owner == DocOwner.lorry
                  ? 'MH 12 AB 1234'
                  : _owner == DocOwner.trip
                  ? 'AWJ-2026-0184'
                  : 'Name or id',
            ),
          ),

          const SizedBox(height: Space.s4),
          Text('Document type', style: t.label.copyWith(color: c.textMuted)),
          const SizedBox(height: 9),
          Wrap(
            spacing: Space.s2,
            runSpacing: Space.s2,
            children: [
              for (final d in _docTypes)
                _Chip(
                  label: d,
                  on: _docType == d,
                  onTap: () =>
                      setState(() => _docType = _docType == d ? null : d),
                ),
            ],
          ),

          const SizedBox(height: Space.s4),
          TextField(
            controller: _name,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(labelText: 'Name'),
          ),

          const SizedBox(height: Space.s4),
          _DateField(
            value: _validity,
            onPick: (d) => setState(() => _validity = d),
            onClear: () => setState(() => _validity = null),
          ),

          if (_validity != null) ...[
            const SizedBox(height: Space.s3),
            Container(
              padding: const EdgeInsets.all(Space.s3),
              decoration: BoxDecoration(
                color: c.surface1,
                borderRadius: Radii.controlBorder,
                border: Border.all(color: c.border),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.notifications_none, size: 18, color: c.textDim),
                  const SizedBox(width: 9),
                  Expanded(
                    // The create endpoint does not accept reminder_offsets_days —
                    // the model applies its default. Saying so beats offering a
                    // control that silently does nothing.
                    child: Text(
                      'Reminders go out 30, 7, 3 and 1 days before, at 8am IST. '
                      'Those offsets are fixed for now.',
                      style: t.caption.copyWith(
                        color: c.textMuted,
                        height: 1.5,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
      bottomNavigationBar: SafeArea(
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
          child: FilledButton(
            onPressed: _valid && !_busy ? _submit : null,
            child: _busy
                ? SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.2,
                      color: c.onPrimary,
                    ),
                  )
                : const Text('Upload'),
          ),
        ),
      ),
    );
  }

  Widget _picker(AppColors c, AppText t) {
    Widget tile(IconData icon, String label, String sub, VoidCallback onTap) {
      return Expanded(
        child: InkWell(
          onTap: onTap,
          borderRadius: Radii.cardBorder,
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: Space.s5),
            decoration: BoxDecoration(
              color: c.card,
              borderRadius: Radii.cardBorder,
              border: Border.all(color: c.border),
            ),
            child: Column(
              children: [
                Icon(icon, size: 26, color: c.primary),
                const SizedBox(height: Space.s2 + 2),
                Text(label, style: t.bodyStrong.copyWith(color: c.text)),
                const SizedBox(height: 2),
                Text(sub, style: t.caption.copyWith(color: c.textDim)),
              ],
            ),
          ),
        ),
      );
    }

    return Column(
      children: [
        Row(
          children: [
            tile(Icons.photo_camera_outlined, 'Camera', 'Snap it', _fromCamera),
            const SizedBox(width: Space.s3),
            tile(Icons.image_outlined, 'Gallery', 'Pick a photo', _fromGallery),
          ],
        ),
        const SizedBox(height: Space.s3),
        Row(
          children: [
            tile(Icons.attach_file, 'File', 'PDF, JPG or PNG', _fromFiles),
          ],
        ),
        const SizedBox(height: Space.s3),
        Text(
          'Up to 5 MB. Photos are compressed automatically.',
          style: t.caption.copyWith(color: c.textDim),
        ),
      ],
    );
  }

  Widget _chosen(AppColors c, AppText t) {
    final size = _bytes == null ? '' : '${_sizeLabel(_bytes!)} of 5 MB';
    final isPdf = (_mime ?? '').contains('pdf');
    return Container(
      padding: const EdgeInsets.all(Space.s3 - 1),
      decoration: BoxDecoration(
        color: c.surface1,
        borderRadius: Radii.controlBorder,
        border: Border.all(color: c.border),
      ),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: c.tint(isPdf ? c.danger : c.info),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(
              isPdf ? Icons.picture_as_pdf_outlined : Icons.image_outlined,
              size: 22,
              color: isPdf ? c.danger : c.info,
            ),
          ),
          const SizedBox(width: Space.s3 - 1),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  // What the document will be called, not image_picker's temp
                  // filename — "scaled_d4711691-8f5e-4633-…" tells the person
                  // holding the phone nothing about what they just attached.
                  _name.text.trim().isNotEmpty
                      ? _name.text.trim()
                      : (isPdf ? 'PDF' : 'Photo'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.bodyStrong.copyWith(color: c.text),
                ),
                const SizedBox(height: 2),
                Text(size, style: t.caption.copyWith(color: c.textDim).tnum),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Close',
            icon: Icon(Icons.close, size: 18, color: c.textDim),
            onPressed: () => setState(() {
              _file = null;
              _bytes = null;
              _mime = null;
            }),
          ),
        ],
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.label, required this.on, required this.onTap});

  final String label;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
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
        // No `alignment:`. These live in a Wrap, which gives its children a
        // bounded maxWidth, and an aligned Container fills whatever width it
        // is given — every chip would take a line to itself.
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: context.text.label.copyWith(
                color: on ? c.primary : c.textMuted,
                fontWeight: on ? FontWeight.w600 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DateField extends StatelessWidget {
  const _DateField({
    required this.value,
    required this.onPick,
    required this.onClear,
  });

  final DateTime? value;
  final ValueChanged<DateTime> onPick;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final now = DateTime.now();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Valid until (optional)',
          style: t.label.copyWith(color: c.textMuted),
        ),
        const SizedBox(height: 6),
        InkWell(
          onTap: () async {
            final picked = await showDatePicker(
              context: context,
              initialDate: value ?? now.add(const Duration(days: 365)),
              firstDate: DateTime(now.year - 5),
              lastDate: DateTime(now.year + 20),
            );
            if (picked != null) onPick(picked);
          },
          borderRadius: Radii.controlBorder,
          child: Container(
            height: Space.touch,
            padding: const EdgeInsets.symmetric(horizontal: Space.s3),
            decoration: BoxDecoration(
              color: c.isLight ? c.surface2 : c.surface1,
              borderRadius: Radii.controlBorder,
              border: Border.all(color: c.border),
            ),
            child: Row(
              children: [
                Icon(Icons.calendar_today_outlined, size: 18, color: c.textDim),
                const SizedBox(width: Space.s2),
                Expanded(
                  child: Text(
                    value == null ? 'Never expires' : longDate(value!),
                    style: t.body
                        .copyWith(color: value == null ? c.textDim : c.text)
                        .tnum,
                  ),
                ),
                if (value != null)
                  GestureDetector(
                    onTap: onClear,
                    child: Icon(Icons.close, size: 16, color: c.textDim),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
