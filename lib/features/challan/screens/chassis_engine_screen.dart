import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../challan_controller.dart';

/// Board 29 — F1-06 and F1-07, the prerequisite.
///
/// `GET /api/compliance/challan/:truckNo` passes chassis and engine to the
/// provider, so a lorry that has never been RC-synced cannot have its challans
/// fetched at all. This is why those two features sit inside Phase 1 rather
/// than in Compliance: Challan does not work without them.
class ChassisEngineScreen extends ConsumerStatefulWidget {
  const ChassisEngineScreen({super.key, required this.truckNo});

  final String truckNo;

  @override
  ConsumerState<ChassisEngineScreen> createState() =>
      _ChassisEngineScreenState();
}

class _ChassisEngineScreenState extends ConsumerState<ChassisEngineScreen> {
  final _chassis = TextEditingController();
  final _engine = TextEditingController();
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final truck = ref.read(truckChallansProvider(widget.truckNo));
    _chassis.text = truck?.chassis ?? '';
    _engine.text = truck?.engine ?? '';
    _chassis.addListener(() => setState(() {}));
    _engine.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _chassis.dispose();
    _engine.dispose();
    super.dispose();
  }

  bool get _valid =>
      _chassis.text.trim().length >= 6 && _engine.text.trim().length >= 5;

  Future<void> _save() async {
    if (!_valid || _saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    final err = await ref
        .read(challanControllerProvider.notifier)
        .saveIdentity(
          widget.truckNo,
          chassis: _chassis.text,
          engine: _engine.text,
        );
    if (!mounted) return;
    setState(() {
      _saving = false;
      _error = err?.message;
    });
    if (err == null) context.pop();
  }

  Future<void> _rcSync() async {
    final confirmed = await _confirmPaidLookup();
    if (confirmed != true || !mounted) return;

    setState(() {
      _saving = true;
      _error = null;
    });
    final err = await ref
        .read(challanControllerProvider.notifier)
        .rcSync(widget.truckNo);
    if (!mounted) return;
    setState(() {
      _saving = false;
      _error = err?.message;
    });
    if (err == null) {
      final truck = ref.read(truckChallansProvider(widget.truckNo));
      _chassis.text = truck?.chassis ?? _chassis.text;
      _engine.text = truck?.engine ?? _engine.text;
      if (truck != null && !truck.needsIdentity) context.pop();
    }
  }

  Future<bool?> _confirmPaidLookup() {
    return showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) {
        final c = ctx.colors;
        final t = ctx.text;
        return SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              Space.gutter,
              0,
              Space.gutter,
              Space.s4,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Run an RC sync?',
                  style: t.titleM.copyWith(color: c.text),
                ),
                const SizedBox(height: 6),
                Text(
                  'This fetches the chassis, engine and all six expiry dates '
                  'for ${widget.truckNo} straight from the RC.',
                  style: t.body.copyWith(color: c.textMuted, height: 1.55),
                ),
                const SizedBox(height: Space.s4),
                Container(
                  padding: const EdgeInsets.all(Space.s3),
                  decoration: BoxDecoration(
                    color: c.tint(c.warning),
                    borderRadius: Radii.controlBorder,
                    border: Border.all(
                      color: c.warning.withValues(alpha: 0.30),
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.warning_amber_rounded,
                        size: 18,
                        color: c.warning,
                      ),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Text(
                          'Costs one paid lookup, and each lorry is capped at '
                          'five for its lifetime.',
                          style: t.caption.copyWith(
                            color: c.warning,
                            height: 1.5,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: Space.s5),
                FilledButton(
                  onPressed: () => Navigator.of(ctx).pop(true),
                  child: const Text('Run RC sync'),
                ),
                const SizedBox(height: Space.s2 + 2),
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(false),
                  child: Text(
                    "I'll type them in",
                    style: t.label.copyWith(color: c.textMuted),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.pop(),
        ),
        title: Text(widget.truckNo, style: t.plate.copyWith(fontSize: 16)),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          Space.gutter,
          0,
          Space.gutter,
          Space.s8,
        ),
        children: [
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
                Icon(Icons.info_outline, size: 18, color: c.textDim),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                    'Challan lookups need the chassis and engine number. Both '
                    'are on the RC book, and an RC sync fills them in '
                    'automatically.',
                    style: t.caption.copyWith(color: c.textMuted, height: 1.55),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: Space.s5),

          // The free path is offered first and the paid one is labelled as
          // paid. RC sync is the better answer — it fills six expiry dates too
          // — but someone holding the RC book should not spend a credit to
          // type two fields.
          Container(
            padding: const EdgeInsets.all(Space.s4),
            decoration: BoxDecoration(
              color: c.card,
              borderRadius: Radii.cardBorder,
              border: Border.all(color: c.primary.withValues(alpha: 0.28)),
            ),
            child: Column(
              children: [
                Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: c.tint(c.primary),
                        borderRadius: BorderRadius.circular(11),
                      ),
                      child: Icon(Icons.sync, size: 22, color: c.primary),
                    ),
                    const SizedBox(width: Space.s3),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Fetch from the RC',
                            style: t.bodyStrong.copyWith(color: c.text),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Fills chassis, engine and all six expiry dates',
                            style: t.caption.copyWith(color: c.textMuted),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: Space.s3 + 2),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: _saving ? null : _rcSync,
                    child: const Text('Run RC sync'),
                  ),
                ),
                const SizedBox(height: Space.s3 - 1),
                Divider(height: 1, color: c.border),
                const SizedBox(height: Space.s2 + 2),
                Row(
                  children: [
                    Icon(
                      Icons.warning_amber_rounded,
                      size: 14,
                      color: c.warning,
                    ),
                    const SizedBox(width: 7),
                    Text(
                      'Costs one paid lookup',
                      style: t.caption.copyWith(color: c.warning),
                    ),
                  ],
                ),
              ],
            ),
          ),

          const SizedBox(height: Space.s6 - 2),
          Row(
            children: [
              Expanded(child: Divider(color: c.border)),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: Space.s3),
                child: Text(
                  'or type them in',
                  style: t.caption.copyWith(color: c.textDim),
                ),
              ),
              Expanded(child: Divider(color: c.border)),
            ],
          ),
          const SizedBox(height: Space.s5 - 2),

          if (_error != null) ...[
            Text(_error!, style: t.label.copyWith(color: c.danger)),
            const SizedBox(height: Space.s3),
          ],

          TextField(
            controller: _chassis,
            textCapitalization: TextCapitalization.characters,
            autocorrect: false,
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp('[A-Za-z0-9]')),
              LengthLimitingTextInputFormatter(25),
              _Upper(),
            ],
            style: t.body.copyWith(color: c.text, letterSpacing: 0.9).tnum,
            decoration: const InputDecoration(
              labelText: 'Chassis number',
              helperText: 'From the RC book, usually 17 characters',
            ),
          ),
          const SizedBox(height: Space.s4),
          TextField(
            controller: _engine,
            textCapitalization: TextCapitalization.characters,
            autocorrect: false,
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp('[A-Za-z0-9]')),
              LengthLimitingTextInputFormatter(25),
              _Upper(),
            ],
            style: t.body.copyWith(color: c.text, letterSpacing: 0.9).tnum,
            decoration: const InputDecoration(
              labelText: 'Engine number',
              hintText: 'e.g. 40M8C1234567',
            ),
          ),
          const SizedBox(height: Space.s5 - 2),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(
                  Icons.photo_camera_outlined,
                  size: 16,
                  color: c.textDim,
                ),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  "Both are stamped on the chassis rail and the engine block if "
                  "the RC isn't to hand.",
                  style: t.caption.copyWith(color: c.textMuted, height: 1.5),
                ),
              ),
            ],
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            Space.gutter,
            0,
            Space.gutter,
            Space.s3,
          ),
          child: FilledButton(
            onPressed: _valid && !_saving ? _save : null,
            child: _saving
                ? SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.2,
                      color: c.onPrimary,
                    ),
                  )
                : const Text('Save and check challans'),
          ),
        ),
      ),
    );
  }
}

/// Chassis and engine numbers are uppercase on every RC book ever printed.
class _Upper extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) => newValue.copyWith(text: newValue.text.toUpperCase());
}
