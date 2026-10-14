import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

import '../../../core/money/money.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../models/trip.dart';
import 'trip_bits.dart';

/// What the person marking a trip Unloaded said about the unloading.
class UnloadingReport {
  const UnloadingReport({this.exception, this.photos = const []});

  /// Null for a clean unloading.
  final UnloadingException? exception;

  /// Pictures of the shortage or damage, already compressed. Filed as trip
  /// documents after the status change, through the outbox.
  final List<File> photos;

  Map<String, dynamic> get body =>
      exception?.toJson() ?? UnloadingException.cleanJson;
}

/// The confirm sheet for the move to Unloaded.
///
/// Every other rung is a plain "are you sure". This one is where a shortage or
/// damage is recorded, at the gate, by the person who watched the load come
/// off — the web asks the same question at the same step. Pops an
/// [UnloadingReport], or null if the person backed out.
class UnloadingSheet extends StatefulWidget {
  const UnloadingSheet({super.key, required this.trip});

  final Trip trip;

  @override
  State<UnloadingSheet> createState() => _UnloadingSheetState();
}

class _UnloadingSheetState extends State<UnloadingSheet> {
  bool _problem = false;
  ExceptionType _type = ExceptionType.shortage;
  late final _loaded = TextEditingController(
    text: widget.trip.units == null ? '' : _fmt(widget.trip.units!),
  );
  final _delivered = TextEditingController();
  final _damage = TextEditingController();
  final _remarks = TextEditingController();
  final _claim = TextEditingController();
  final List<File> _photos = [];
  bool _shooting = false;

  static String _fmt(num n) =>
      n == n.roundToDouble() ? n.toInt().toString() : n.toString();

  @override
  void dispose() {
    for (final c in [_loaded, _delivered, _damage, _remarks, _claim]) {
      c.dispose();
    }
    super.dispose();
  }

  num? _num(TextEditingController c) => num.tryParse(c.text.trim());

  UnloadingException get _exception => UnloadingException(
    type: _type,
    loadedQty: _num(_loaded),
    deliveredQty: _num(_delivered),
    damageQty: _num(_damage),
    remarks: _remarks.text,
    claim: Money.tryParse(_claim.text),
  );

  /// A problem with nothing said about it is not worth recording. Any one of
  /// a quantity, a remark or a photo is enough.
  bool get _canSave {
    if (!_problem) return true;
    final e = _exception;
    return e.shortageQty != null ||
        (e.type.hasDamage && (e.damageQty ?? 0) > 0) ||
        (e.remarks?.trim().isNotEmpty ?? false) ||
        _photos.isNotEmpty;
  }

  Future<void> _shoot() async {
    if (_shooting) return;
    setState(() => _shooting = true);
    try {
      final shot = await ImagePicker().pickImage(
        source: ImageSource.camera,
        imageQuality: 85,
        maxWidth: 2000,
      );
      if (shot == null) return;
      var file = File(shot.path);
      // Compressed before it is queued: the documents endpoint caps at 5 MB,
      // and a photo can sit in the outbox for a day at an unloading point.
      try {
        final dir = await getTemporaryDirectory();
        final out =
            '${dir.path}/unloading_${DateTime.now().millisecondsSinceEpoch}.jpg';
        final result = await FlutterImageCompress.compressAndGetFile(
          file.absolute.path,
          out,
          quality: 75,
          minWidth: 1600,
          minHeight: 1600,
        );
        if (result != null) file = File(result.path);
      } catch (_) {
        // Compression is an optimisation; the original still uploads.
      }
      if (mounted) setState(() => _photos.add(file));
    } finally {
      if (mounted) setState(() => _shooting = false);
    }
  }

  void _save() => Navigator.of(context).pop(
    UnloadingReport(
      exception: _problem ? _exception : null,
      photos: _problem ? List.of(_photos) : const [],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final e = _exception;
    final unit = e.unit;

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
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(
            Space.gutter,
            Space.s3,
            Space.gutter,
            Space.s5,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: c.textMuted.withValues(alpha: 0.4),
                    borderRadius: Radii.pillBorder,
                  ),
                ),
              ),
              const SizedBox(height: Space.s5),
              Row(
                children: [
                  Expanded(
                    child: Text('Move to Unloaded?', style: t.titleM),
                  ),
                  TripStatusBadge(
                    status: TripStatus.unloaded,
                    compact: true,
                  ),
                ],
              ),
              const SizedBox(height: Space.s4),
              Text(
                'Any shortage or damage?',
                style: t.label.copyWith(color: c.textMuted),
              ),
              const SizedBox(height: 9),
              SegmentedButton<bool>(
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment(value: false, label: Text('No, all clean')),
                  ButtonSegment(value: true, label: Text('Yes')),
                ],
                selected: {_problem},
                onSelectionChanged: (v) => setState(() => _problem = v.first),
              ),
              if (_problem) ...[
                const SizedBox(height: Space.s4),
                Wrap(
                  spacing: Space.s2,
                  runSpacing: Space.s2,
                  children: [
                    for (final type in ExceptionType.values)
                      ChoiceChip(
                        label: Text(type.label),
                        selected: type == _type,
                        onSelected: (_) => setState(() => _type = type),
                      ),
                  ],
                ),
                const SizedBox(height: Space.s4),
                Row(
                  children: [
                    Expanded(
                      child: _QtyField(
                        controller: _loaded,
                        label: 'Loaded ($unit)',
                        onChanged: () => setState(() {}),
                      ),
                    ),
                    const SizedBox(width: Space.s3),
                    Expanded(
                      child: _QtyField(
                        controller: _delivered,
                        label: 'Delivered ($unit)',
                        onChanged: () => setState(() {}),
                      ),
                    ),
                  ],
                ),
                if (e.shortageQty != null) ...[
                  const SizedBox(height: Space.s2),
                  Text(
                    'Short by ${_fmt(e.shortageQty!)} $unit',
                    style: t.label.copyWith(color: c.warning).tnum,
                  ),
                ],
                if (_type.hasDamage) ...[
                  const SizedBox(height: Space.s3),
                  _QtyField(
                    controller: _damage,
                    label: 'Damaged (bags, boxes or $unit)',
                    onChanged: () => setState(() {}),
                  ),
                ],
                const SizedBox(height: Space.s3),
                TextField(
                  controller: _claim,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(
                    labelText: 'Claim amount (optional)',
                    prefixText: '₹ ',
                  ),
                ),
                const SizedBox(height: Space.s3),
                TextField(
                  controller: _remarks,
                  minLines: 1,
                  maxLines: 3,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                    labelText: "Receiver's remarks",
                    hintText: 'What the receiver wrote or said',
                  ),
                ),
                const SizedBox(height: Space.s3),
                Wrap(
                  spacing: Space.s2,
                  runSpacing: Space.s2,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    for (var i = 0; i < _photos.length; i++)
                      InputChip(
                        avatar: const Icon(Icons.photo_outlined, size: 16),
                        label: Text('Photo ${i + 1}'),
                        onDeleted: () => setState(() => _photos.removeAt(i)),
                      ),
                    OutlinedButton.icon(
                      onPressed: _shooting ? null : _shoot,
                      icon: const Icon(Icons.photo_camera_outlined, size: 18),
                      label: Text(
                        _photos.isEmpty ? 'Take a photo' : 'Another photo',
                      ),
                    ),
                  ],
                ),
                if (_photos.isNotEmpty) ...[
                  const SizedBox(height: Space.s2),
                  Text(
                    "Photos are filed on the trip's Docs tab, and upload "
                    'when there is signal.',
                    style: t.caption.copyWith(color: c.textDim),
                  ),
                ],
              ],
              const SizedBox(height: Space.s5),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: _canSave ? _save : null,
                  child: Text(
                    _problem ? 'Mark unloaded with a problem' : 'Mark unloaded',
                    style: t.bodyStrong.copyWith(color: c.onPrimary),
                  ),
                ),
              ),
              if (!_canSave) ...[
                const SizedBox(height: Space.s2),
                Center(
                  child: Text(
                    'Enter a quantity, a remark or a photo',
                    style: t.caption.copyWith(color: c.textDim),
                  ),
                ),
              ],
              const SizedBox(height: Space.s2),
              SizedBox(
                width: double.infinity,
                child: TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Not yet'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _QtyField extends StatelessWidget {
  const _QtyField({
    required this.controller,
    required this.label,
    required this.onChanged,
  });

  final TextEditingController controller;
  final String label;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) => TextField(
    controller: controller,
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
    onChanged: (_) => onChanged(),
    decoration: InputDecoration(labelText: label),
  );
}
