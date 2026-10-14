import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../../../core/error/api_error.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/time/ist.dart';
import '../../auth/auth_controller.dart';
import '../../auth/session.dart';
import '../models/trip.dart';
import '../trip_controller.dart';

/// The trip's e-way bill: its number, how long it has left, and the two ways
/// to put one on the trip — file the paper, or type the number.
///
/// A lorry stopped with an expired e-way bill is fined on the spot, so the
/// days left are the point of the card, coloured as they run down.
class EwbCard extends ConsumerStatefulWidget {
  const EwbCard({super.key, required this.trip, required this.onChanged});

  final Trip trip;

  /// After a change, so the screen refetches the trip.
  final Future<void> Function() onChanged;

  @override
  ConsumerState<EwbCard> createState() => _EwbCardState();
}

class _EwbCardState extends ConsumerState<EwbCard> {
  bool _busy = false;

  /// The server's ceiling for this route (multer, 10 MB).
  static const _maxBytes = 10 * 1024 * 1024;

  Future<void> _attach() async {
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
              title: const Text('Choose the PDF'),
              subtitle: const Text('Best: the number is read off it'),
              onTap: () => Navigator.of(ctx).pop('file'),
            ),
          ],
        ),
      ),
    );
    if (source == null || !mounted) return;

    late File file;
    var mime = 'image/jpeg';
    if (source == 'camera') {
      final shot = await ImagePicker().pickImage(
        source: ImageSource.camera,
        imageQuality: 85,
        maxWidth: 2000,
      );
      if (shot == null) return;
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
      if (path == null) return;
      file = File(path);
      final lower = path.toLowerCase();
      mime = lower.endsWith('.pdf')
          ? 'application/pdf'
          : lower.endsWith('.png')
          ? 'image/png'
          : 'image/jpeg';
    }
    if (!mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    if (await file.length() > _maxBytes) {
      messenger.showSnackBar(
        const SnackBar(content: Text('That file is over 10 MB.')),
      );
      return;
    }

    setState(() => _busy = true);
    try {
      final after = await ref
          .read(tripRepositoryProvider)
          .uploadEwb(
            widget.trip.id,
            file,
            mimeType: mime,
            idempotencyKey: const Uuid().v4(),
          );
      if (!mounted) return;
      await widget.onChanged();
      if (!mounted) return;
      final read = after?.ewbNumber;
      if (read != null) {
        messenger.showSnackBar(
          SnackBar(content: Text('E-way bill $read filed.')),
        );
      } else {
        // Filed, but nothing to show for it on the card. Asking now beats a
        // card that still says "none" under a paper that was just uploaded.
        messenger.showSnackBar(
          const SnackBar(
            content: Text("Filed. The number couldn't be read; type it in."),
          ),
        );
        await _type();
      }
    } on ApiError catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            e.isTransport ? 'No signal. Nothing was filed.' : e.message,
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _type() async {
    final result = await showModalBottomSheet<(String, DateTime?)>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _EwbForm(trip: widget.trip),
    );
    if (result == null || !mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      await ref
          .read(tripRepositoryProvider)
          .setEwb(
            widget.trip.id,
            number: result.$1,
            validUntil: result.$2,
            idempotencyKey: const Uuid().v4(),
          );
      if (!mounted) return;
      await widget.onChanged();
      if (!mounted) return;
      messenger.showSnackBar(
        const SnackBar(content: Text('E-way bill saved.')),
      );
    } on ApiError catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            e.isTransport ? 'No signal. Nothing was saved.' : e.message,
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final trip = widget.trip;
    final perms = ref.watch(permissionsProvider);
    final canFile = perms.can(Res.documents, Act.create);
    final canType = perms.can(Res.trips, Act.update);
    final number = trip.ewbNumber;

    // Nothing to show and nothing this role may do: no card at all.
    if (number == null && !canFile && !canType) return const SizedBox.shrink();

    final left = trip.ewbDaysLeft(DateTime.now());
    // Only while the lorry is still moving does an expiry matter.
    final watch = trip.isActive && left != null;
    final days = left ?? 0;
    final colour = !watch
        ? c.textMuted
        : days < 0
        ? c.danger
        : days <= 1
        ? c.warning
        : c.success;
    final validity = trip.ewbValidUntil == null
        ? null
        : !watch
        ? 'Valid until ${longDate(trip.ewbValidUntil!)}'
        : days < 0
        ? 'Expired ${longDate(trip.ewbValidUntil!)}'
        : days == 0
        ? 'Expires today'
        : days == 1
        ? 'Expires tomorrow'
        : 'Valid for $days more days';

    return Container(
      padding: const EdgeInsets.all(Space.s4),
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: Radii.cardBorder,
        border: Border.all(
          color: watch && days < 2 ? colour.withValues(alpha: 0.5) : c.border,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.receipt_long_outlined, size: 18, color: c.textMuted),
              const SizedBox(width: Space.s2),
              Text('E-way bill', style: t.label.copyWith(color: c.textMuted)),
              const Spacer(),
              if (_busy)
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
            ],
          ),
          const SizedBox(height: Space.s2),
          if (number != null) ...[
            GestureDetector(
              onLongPress: () {
                Clipboard.setData(ClipboardData(text: number));
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Number copied.')),
                );
              },
              child: Text(number, style: t.titleM.copyWith(color: c.text).tnum),
            ),
            if (validity != null) ...[
              const SizedBox(height: 3),
              Text(validity, style: t.label.copyWith(color: colour)),
            ],
          ] else
            Text(
              'None on this trip yet.',
              style: t.body.copyWith(color: c.textMuted),
            ),
          if (canFile || canType) ...[
            const SizedBox(height: Space.s3),
            Wrap(
              spacing: Space.s2,
              runSpacing: Space.s2,
              children: [
                if (canFile)
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _attach,
                    icon: const Icon(Icons.upload_file_outlined, size: 18),
                    label: Text(number == null ? 'Attach' : 'Replace'),
                  ),
                if (canType)
                  TextButton(
                    onPressed: _busy ? null : _type,
                    child: Text(number == null ? 'Type the number' : 'Edit'),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// Number and validity, typed. Pops `(number, validUntil)`.
class _EwbForm extends StatefulWidget {
  const _EwbForm({required this.trip});

  final Trip trip;

  @override
  State<_EwbForm> createState() => _EwbFormState();
}

class _EwbFormState extends State<_EwbForm> {
  late final _number = TextEditingController(text: widget.trip.ewbNumber);
  late DateTime? _until = widget.trip.ewbValidUntil?.toLocal();

  @override
  void dispose() {
    _number.dispose();
    super.dispose();
  }

  /// The portal issues 12 digits; the server keeps only digits too.
  String get _digits => _number.text.replaceAll(RegExp(r'\D'), '');
  bool get _valid => _digits.length == 12;

  Future<void> _pick() async {
    final now = DateTime.now();
    final day = await showDatePicker(
      context: context,
      initialDate: _until ?? now,
      firstDate: DateTime(now.year - 1),
      lastDate: DateTime(now.year + 1),
      helpText: 'Valid until',
    );
    // The portal's validity runs to midnight at the end of that day.
    if (day != null && mounted) {
      setState(() => _until = DateTime(day.year, day.month, day.day, 23, 59));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return Container(
      decoration: BoxDecoration(
        color: c.surface3,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      ),
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            Space.gutter,
            Space.s5,
            Space.gutter,
            Space.s5,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('E-way bill', style: t.titleM),
              const SizedBox(height: Space.s4),
              TextField(
                controller: _number,
                autofocus: true,
                keyboardType: TextInputType.number,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(12),
                ],
                onChanged: (_) => setState(() {}),
                style: t.titleM.tnum,
                decoration: InputDecoration(
                  labelText: 'Number',
                  hintText: '12 digits',
                  counterText: '${_digits.length}/12',
                ),
              ),
              const SizedBox(height: Space.s3),
              OutlinedButton.icon(
                onPressed: _pick,
                icon: const Icon(Icons.event_outlined, size: 18),
                label: Text(
                  _until == null
                      ? 'Valid until (optional)'
                      : 'Valid until ${longDate(_until!)}',
                ),
              ),
              const SizedBox(height: Space.s5),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: _valid
                      ? () => Navigator.of(context).pop((_digits, _until))
                      : null,
                  child: Text(
                    'Save',
                    style: t.bodyStrong.copyWith(color: c.onPrimary),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
