import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/error/api_error.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../ui/widgets/driver_picker.dart';
import '../../../ui/widgets/states.dart';
import '../../contacts/models/contact.dart';
import '../inventory_controller.dart';
import '../models/inventory.dart';
import '../widgets/inventory_bits.dart';

/// A lorry changing hands, recorded where it happens.
///
/// The checklist is seeded from the lorry's inventory template, because what
/// should be aboard is the same question the audit asks — but the rows sent
/// are [HandoverItem]s, which is a different schema with no item ids, no
/// condition and no remarks. See the note on that class.
///
/// Both drivers are optional on the wire (`outgoing_driver_id` and
/// `incoming_driver_id` both default to null) and the form keeps them
/// optional: a lorry coming off a job with no replacement driver yet is an
/// ordinary Tuesday, and a required field would be filled with nonsense.
class HandoverFormScreen extends ConsumerStatefulWidget {
  const HandoverFormScreen({super.key, required this.truckId});

  final String truckId;

  @override
  ConsumerState<HandoverFormScreen> createState() =>
      _HandoverFormScreenState();
}

class _HandoverFormScreenState extends ConsumerState<HandoverFormScreen> {
  List<HandoverItem>? _items;
  AuditPrefill? _prefill;

  Contact? _outgoing;
  Contact? _incoming;
  final _location = TextEditingController();
  final _notes = TextEditingController();
  bool _saving = false;

  @override
  void dispose() {
    _location.dispose();
    _notes.dispose();
    super.dispose();
  }

  void _seed(AuditPrefill p) {
    if (_items != null) return;
    _prefill = p;
    _items = [
      for (final t in p.template?.items ?? const <TemplateItem>[])
        HandoverItem.fromTemplateItem(t),
    ];
  }

  List<HandoverItem> get _liars =>
      _items!.where((i) => i.lies).toList();

  int get _missing =>
      _items!.where((i) => i.status == HandoverItemStatus.missing).length;

  Future<void> _save() async {
    final items = _items;
    final prefill = _prefill;
    if (items == null || prefill == null || _saving) return;

    final messenger = ScaffoldMessenger.of(context);

    // Same trap as the audit, in the handover's own vocabulary:
    // `missing_items_count` is built by filtering `status === 'missing'`, so a
    // short line left on Verified is signed off as a complete handover.
    if (_liars.isNotEmpty) {
      final names = _liars.map((i) => i.name).take(3).join(', ');
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            'Short but marked Verified: $names. Mark them Missing or '
            'Damaged, or put the count back.',
          ),
        ),
      );
      return;
    }

    if (_outgoing == null && _incoming == null) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Name at least one of the two drivers.'),
        ),
      );
      return;
    }

    setState(() => _saving = true);
    try {
      await ref
          .read(inventoryRepositoryProvider)
          .queueHandover(
            truckId: prefill.truckId,
            truckNo: prefill.truckNo,
            checklist: items,
            outgoingDriverId: _outgoing?.id,
            outgoingDriverName: _outgoing?.name,
            incomingDriverId: _incoming?.id,
            incomingDriverName: _incoming?.name,
            location: _location.text,
            notes: _notes.text,
          );
      if (!mounted) return;
      ref.read(inventoryProvider.notifier).refresh(background: true);
      messenger.showSnackBar(
        SnackBar(content: Text('Handover saved for ${prefill.truckNo}.')),
      );
      context.pop();
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      messenger.showSnackBar(SnackBar(content: Text(ApiError.from(e).message)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final async = ref.watch(auditPrefillProvider(widget.truckId));

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.close),
          onPressed: () => context.pop(),
        ),
        title: Text(
          _prefill == null ? 'Handover' : 'Handover · ${_prefill!.truckNo}',
        ),
      ),
      body: async.when(
        loading: () => const Padding(
          padding: EdgeInsets.all(Space.gutter),
          child: Column(
            children: [
              SkeletonBox(width: double.infinity, height: 80, radius: 12),
              SizedBox(height: Space.s2),
              SkeletonBox(width: double.infinity, height: 80, radius: 12),
            ],
          ),
        ),
        error: (e, _) => ErrorState(
          message: "Couldn't open the lorry",
          detail: ApiError.from(e).message,
          onRetry: () => ref.invalidate(auditPrefillProvider(widget.truckId)),
        ),
        data: (prefill) {
          _seed(prefill);
          return _form();
        },
      ),
      bottomNavigationBar: async.maybeWhen(
        data: (_) => _saveBar(),
        orElse: () => null,
      ),
    );
  }

  Widget _form() {
    final c = context.colors;
    final t = context.text;
    final items = _items!;

    InputDecoration field(String hint) => InputDecoration(
      hintText: hint,
      isDense: true,
      filled: true,
      fillColor: c.surface2,
      border: const OutlineInputBorder(
        borderRadius: Radii.controlBorder,
        borderSide: BorderSide.none,
      ),
    );

    return ListView(
      padding: const EdgeInsets.fromLTRB(
        Space.gutter,
        Space.s3,
        Space.gutter,
        Space.s6,
      ),
      children: [
        _DriverField(
          label: 'Handing over',
          driver: _outgoing,
          onPick: () async {
            final picked = await pickDriver(context, 'Handing over');
            if (picked != null) setState(() => _outgoing = picked);
          },
          onClear: () => setState(() => _outgoing = null),
        ),
        const SizedBox(height: Space.s2),
        _DriverField(
          label: 'Taking over',
          driver: _incoming,
          onPick: () async {
            final picked = await pickDriver(context, 'Taking over');
            if (picked != null) setState(() => _incoming = picked);
          },
          onClear: () => setState(() => _incoming = null),
        ),
        const SizedBox(height: Space.s3),
        TextField(
          controller: _location,
          textCapitalization: TextCapitalization.words,
          decoration: field('Where (optional)'),
        ),
        const SizedBox(height: Space.s4),

        if (items.isEmpty)
          InventoryCard(
            child: Text(
              'This lorry has no checklist assigned, so the handover records '
              'the drivers and the date but nothing about what went across '
              'with it.',
              style: t.caption.copyWith(color: c.warning),
            ),
          )
        else ...[
          Text('What goes across', style: t.eyebrow.copyWith(color: c.textDim)),
          const SizedBox(height: Space.s2),
          for (var i = 0; i < items.length; i++) ...[
            _HandoverItemCard(
              item: items[i],
              onQty: (q) =>
                  setState(() => items[i] = items[i].withVerifiedQty(q)),
              onStatus: (s) => setState(() => items[i] = items[i].withStatus(s)),
            ),
            const SizedBox(height: Space.s2),
          ],
        ],

        const SizedBox(height: Space.s3),
        TextField(
          controller: _notes,
          textCapitalization: TextCapitalization.sentences,
          maxLines: 3,
          minLines: 2,
          decoration: field('Notes (optional)'),
        ),
      ],
    );
  }

  Widget _saveBar() {
    final c = context.colors;
    final t = context.text;
    if (_items == null) return const SizedBox.shrink();

    return SafeArea(
      child: Container(
        padding: const EdgeInsets.fromLTRB(
          Space.gutter,
          Space.s3,
          Space.gutter,
          Space.s3,
        ),
        decoration: BoxDecoration(
          color: c.surface2,
          border: Border(top: BorderSide(color: c.border)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_missing > 0)
              Padding(
                padding: const EdgeInsets.only(bottom: Space.s2),
                child: Text(
                  '$_missing item${_missing == 1 ? '' : 's'} missing at '
                  'handover',
                  style: t.caption.copyWith(color: c.danger),
                ),
              ),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: _saving ? null : _save,
                child: _saving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Save handover'),
              ),
            ),
            const SizedBox(height: Space.s2),
            Text(
              'Both drivers sign afterwards, from the handover itself.',
              style: t.caption.copyWith(color: c.textDim),
            ),
          ],
        ),
      ),
    );
  }
}

class _DriverField extends StatelessWidget {
  const _DriverField({
    required this.label,
    required this.driver,
    required this.onPick,
    required this.onClear,
  });

  final String label;
  final Contact? driver;
  final VoidCallback onPick;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;

    return InventoryCard(
      onTap: onPick,
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: t.caption.copyWith(color: c.textMuted)),
                const SizedBox(height: 2),
                Text(
                  driver?.name ?? 'Choose a driver',
                  style: t.bodyStrong.copyWith(
                    color: driver == null ? c.textDim : c.text,
                  ),
                ),
              ],
            ),
          ),
          if (driver != null)
            IconButton(
              tooltip: 'Clear',
              icon: const Icon(Icons.close, size: 18),
              onPressed: onClear,
            )
          else
            Icon(Icons.chevron_right, size: 20, color: c.textDim),
        ],
      ),
    );
  }
}

class _HandoverItemCard extends StatelessWidget {
  const _HandoverItemCard({
    required this.item,
    required this.onQty,
    required this.onStatus,
  });

  final HandoverItem item;
  final ValueChanged<int> onQty;
  final ValueChanged<HandoverItemStatus> onStatus;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;

    return InventoryCard(
      borderColour: item.lies ? c.danger : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.name,
                      style: t.bodyStrong.copyWith(color: c.text),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Expected ${item.expectedQty}',
                      style: t.caption.copyWith(
                        color: item.isShort ? c.danger : c.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              QtyStepper(value: item.verifiedQty, onChanged: onQty),
            ],
          ),
          const SizedBox(height: Space.s3),
          ChoiceRow<HandoverItemStatus>(
            options: HandoverItemStatus.values,
            selected: item.status,
            labelOf: (v) => v.label,
            colourOf: handoverStatusColour,
            onSelected: onStatus,
          ),
        ],
      ),
    );
  }
}
