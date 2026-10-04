import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/error/api_error.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../ui/widgets/states.dart';
import '../inventory_controller.dart';
import '../models/inventory.dart';
import '../widgets/inventory_bits.dart';

/// The count, taken standing at the lorry.
///
/// Everything about this screen assumes one hand and no signal: the counts are
/// steppers rather than a keyboard, the checklist arrives prefilled as fully
/// present so a clean lorry is one tap, and the save queues through the outbox
/// rather than waiting on a request.
///
/// ## What the form refuses to save
///
/// A line counted short and left on **Good**. The server's compliance roll-up
/// reads the condition and never the quantity, so that combination files the
/// lorry green while the audit itself records three missing tyres — the worst
/// kind of wrong record, because it looks like a completed check.
///
/// Lowering a count moves the line to Missing on its own
/// ([AuditItem.withActualQty]); this guard is for the case where somebody then
/// taps Good back on top of it.
class AuditFormScreen extends ConsumerStatefulWidget {
  const AuditFormScreen({super.key, required this.truckId});

  final String truckId;

  @override
  ConsumerState<AuditFormScreen> createState() => _AuditFormScreenState();
}

class _AuditFormScreenState extends ConsumerState<AuditFormScreen> {
  List<AuditItem>? _items;
  AuditPrefill? _prefill;
  final _remarks = <String, TextEditingController>{};
  bool _saving = false;

  @override
  void dispose() {
    for (final c in _remarks.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _seed(AuditPrefill p) {
    if (_items != null) return;
    _prefill = p;
    _items = [...p.items];
  }

  TextEditingController _remarkFor(AuditItem item) =>
      _remarks.putIfAbsent(item.itemId, () {
        return TextEditingController(text: item.remarks);
      });

  void _update(int index, AuditItem next) {
    setState(() => _items![index] = next);
  }

  List<AuditItem> get _liars => _items!.where((i) => i.lies).toList();

  int get _exceptions => _items!.where((i) => i.isException).length;

  Future<void> _save({required bool completed}) async {
    final items = _items;
    final prefill = _prefill;
    if (items == null || prefill == null || _saving) return;

    final messenger = ScaffoldMessenger.of(context);

    // Only a completed check is allowed to be internally consistent — a draft
    // is a count somebody walked away from halfway, and demanding it add up
    // is how a half-done count gets abandoned instead of saved.
    if (completed && _liars.isNotEmpty) {
      final names = _liars.map((i) => i.name).take(3).join(', ');
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            'Counted short but marked Good: $names. Mark them Missing or '
            'Damaged, or put the count back.',
          ),
        ),
      );
      return;
    }

    setState(() => _saving = true);
    // Fold the typed remarks in at save time rather than on every keystroke:
    // a setState per character over twenty lines is a rebuild of the whole
    // list for nothing.
    final withRemarks = [
      for (final i in items)
        i.copyWith(remarks: _remarks[i.itemId]?.text.trim() ?? i.remarks),
    ];

    try {
      await ref
          .read(inventoryRepositoryProvider)
          .queueAudit(
            truckId: prefill.truckId,
            truckNo: prefill.truckNo,
            templateId: prefill.template?.templateId,
            items: withRemarks,
            completed: completed,
          );
      if (!mounted) return;
      ref.read(inventoryProvider.notifier).refresh(background: true);
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            completed
                ? 'Check saved for ${prefill.truckNo}.'
                : 'Draft saved for ${prefill.truckNo}.',
          ),
        ),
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
        title: Text(_prefill?.truckNo ?? 'Check'),
      ),
      body: async.when(
        loading: () => const Padding(
          padding: EdgeInsets.all(Space.gutter),
          child: Column(
            children: [
              SkeletonBox(width: double.infinity, height: 96, radius: 12),
              SizedBox(height: Space.s2),
              SkeletonBox(width: double.infinity, height: 96, radius: 12),
            ],
          ),
        ),
        error: (e, _) => ErrorState(
          message: "Couldn't open the checklist",
          detail: ApiError.from(e).message,
          onRetry: () => ref.invalidate(auditPrefillProvider(widget.truckId)),
        ),
        data: (prefill) {
          _seed(prefill);
          if (!prefill.hasTemplate) return _noTemplate(prefill);
          return _form(prefill);
        },
      ),
      bottomNavigationBar: async.maybeWhen(
        data: (p) => p.hasTemplate ? _saveBar() : null,
        orElse: () => null,
      ),
    );
  }

  Widget _noTemplate(AuditPrefill prefill) {
    return EmptyState(
      icon: Icons.playlist_add,
      title: 'No checklist on ${prefill.truckNo}',
      body:
          'A check counts against a checklist, and this lorry has none '
          'assigned. Assign one from the register, or write a new checklist '
          'on the web.',
      action: FilledButton(
        onPressed: () => context.pop(),
        child: const Text('Back to the register'),
      ),
    );
  }

  Widget _form(AuditPrefill prefill) {
    final c = context.colors;
    final t = context.text;
    final items = _items!;

    return ListView(
      padding: const EdgeInsets.fromLTRB(
        Space.gutter,
        Space.s3,
        Space.gutter,
        Space.s6,
      ),
      children: [
        Text(
          prefill.template!.name,
          style: t.titleM.copyWith(color: c.text),
        ),
        const SizedBox(height: 2),
        Text(
          'Everything starts counted as present. Change only what is not.',
          style: t.caption.copyWith(color: c.textMuted),
        ),
        const SizedBox(height: Space.s3),
        for (var i = 0; i < items.length; i++) ...[
          _ItemCard(
            item: items[i],
            remarks: _remarkFor(items[i]),
            onQty: (q) => _update(i, items[i].withActualQty(q)),
            onCondition: (cond) =>
                _update(i, items[i].copyWith(condition: cond)),
          ),
          const SizedBox(height: Space.s2),
        ],
      ],
    );
  }

  Widget _saveBar() {
    final c = context.colors;
    final t = context.text;
    final items = _items;
    if (items == null) return const SizedBox.shrink();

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
            Row(
              children: [
                Expanded(
                  child: Text(
                    _exceptions == 0
                        ? 'All ${items.length} items present'
                        : '$_exceptions of ${items.length} need attention',
                    style: t.caption.copyWith(
                      color: _exceptions == 0 ? c.success : c.warning,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: _saving ? null : () => _save(completed: false),
                  child: const Text('Save draft'),
                ),
              ],
            ),
            const SizedBox(height: Space.s2),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: _saving ? null : () => _save(completed: true),
                child: _saving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Save check'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ItemCard extends StatefulWidget {
  const _ItemCard({
    required this.item,
    required this.remarks,
    required this.onQty,
    required this.onCondition,
  });

  final AuditItem item;
  final TextEditingController remarks;
  final ValueChanged<int> onQty;
  final ValueChanged<ItemCondition> onCondition;

  @override
  State<_ItemCard> createState() => _ItemCardState();
}

class _ItemCardState extends State<_ItemCard> {
  bool _showRemarks = false;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final item = widget.item;
    final showRemarks = _showRemarks || widget.remarks.text.isNotEmpty;

    return InventoryCard(
      // A line that would file the lorry green while recording a shortage is
      // outlined, not just coloured, so it is findable by scrolling.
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
                      item.isShort
                          ? 'Should be ${item.standardQty} · '
                                '${item.standardQty - item.actualQty} short'
                          : 'Should be ${item.standardQty}',
                      style: t.caption.copyWith(
                        color: item.isShort ? c.danger : c.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
              QtyStepper(
                value: item.actualQty,
                onChanged: widget.onQty,
              ),
            ],
          ),
          const SizedBox(height: Space.s3),
          ChoiceRow<ItemCondition>(
            options: ItemCondition.values,
            selected: item.condition,
            labelOf: (v) => v.label,
            colourOf: conditionColour,
            onSelected: widget.onCondition,
          ),
          if (item.lies) ...[
            const SizedBox(height: Space.s2),
            Text(
              'Counted short but marked Good. Saved like this the lorry comes '
              'out green, because the server reads the condition and not the '
              'count.',
              style: t.caption.copyWith(color: c.danger),
            ),
          ],
          if (showRemarks) ...[
            const SizedBox(height: Space.s3),
            TextField(
              controller: widget.remarks,
              textCapitalization: TextCapitalization.sentences,
              maxLines: 2,
              minLines: 1,
              decoration: InputDecoration(
                hintText: 'Remarks',
                isDense: true,
                filled: true,
                fillColor: c.surface2,
                border: const OutlineInputBorder(
                  borderRadius: Radii.controlBorder,
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ] else
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () => setState(() => _showRemarks = true),
                icon: const Icon(Icons.notes, size: 16),
                label: const Text('Add a remark'),
                style: TextButton.styleFrom(
                  padding: EdgeInsets.zero,
                  minimumSize: const Size(0, 32),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
            ),
        ],
      ),
    );
  }
}
