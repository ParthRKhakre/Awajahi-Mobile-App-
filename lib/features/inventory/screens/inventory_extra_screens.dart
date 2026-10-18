import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/error/api_error.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/time/ist.dart';
import '../../../ui/widgets/states.dart';
import '../../auth/auth_controller.dart';
import '../../auth/session.dart';
import '../inventory_controller.dart';
import '../models/inventory.dart';
import '../models/inventory_event.dart';

final _historyProvider = FutureProvider.autoDispose
    .family<List<InventoryEvent>, InventoryEventType?>(
      (ref, type) => ref.watch(inventoryRepositoryProvider).history(type: type),
    );

final checklistsProvider = FutureProvider.autoDispose<List<InventoryTemplate>>(
  (ref) => ref.watch(inventoryRepositoryProvider).templates(),
);

/// F-161 — every inventory check, handover and checklist change across the
/// fleet, newest first.
class InventoryHistoryScreen extends ConsumerStatefulWidget {
  const InventoryHistoryScreen({super.key});

  @override
  ConsumerState<InventoryHistoryScreen> createState() =>
      _InventoryHistoryScreenState();
}

class _InventoryHistoryScreenState
    extends ConsumerState<InventoryHistoryScreen> {
  InventoryEventType? _type;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final list = ref.watch(_historyProvider(_type));
    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(title: const Text('Inventory history')),
      body: Column(
        children: [
          SizedBox(
            height: 48,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(
                horizontal: Space.gutter,
                vertical: Space.s2,
              ),
              children: [
                for (final (type, label) in [
                  (null, 'All'),
                  (InventoryEventType.auditCompleted, 'Checks'),
                  (InventoryEventType.handoverCreated, 'Handovers'),
                  (InventoryEventType.handoverAcknowledged, 'Accepted'),
                  (InventoryEventType.templateAssigned, 'Checklists'),
                ])
                  Padding(
                    padding: const EdgeInsets.only(right: Space.s2),
                    child: ChoiceChip(
                      label: Text(label),
                      selected: _type == type,
                      onSelected: (_) => setState(() => _type = type),
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: list.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => ErrorState(
                message: e is ApiError && e.isTransport
                    ? 'No signal'
                    : "Couldn't load the history",
                onRetry: () => ref.invalidate(_historyProvider(_type)),
              ),
              data: (events) => events.isEmpty
                  ? const EmptyState(
                      icon: Icons.history,
                      title: 'Nothing yet',
                      body: 'Checks and handovers show up here as they happen.',
                    )
                  : RefreshIndicator(
                      onRefresh: () =>
                          ref.refresh(_historyProvider(_type).future),
                      child: ListView.separated(
                        padding: const EdgeInsets.fromLTRB(
                          Space.gutter,
                          Space.s2,
                          Space.gutter,
                          Space.s8,
                        ),
                        itemCount: events.length,
                        separatorBuilder: (_, _) =>
                            Divider(height: 1, color: c.border),
                        itemBuilder: (context, i) {
                          final e = events[i];
                          final colour = switch (e.severity) {
                            EventSeverity.good => c.success,
                            EventSeverity.warning => c.warning,
                            EventSeverity.bad => c.danger,
                            EventSeverity.info => c.textMuted,
                          };
                          return ListTile(
                            contentPadding: EdgeInsets.zero,
                            leading: Icon(
                              Icons.circle,
                              size: 12,
                              color: colour,
                            ),
                            minLeadingWidth: 12,
                            title: Text(
                              '${e.type.label} · ${e.truckNo}',
                              style: t.bodyStrong.copyWith(color: c.text),
                            ),
                            subtitle: Text(
                              [
                                if (e.detail.isNotEmpty) e.detail,
                                if (e.actor.isNotEmpty) e.actor,
                                if (e.at case final d?) relative(d),
                              ].join(' · '),
                              style: t.caption.copyWith(color: c.textMuted),
                            ),
                          );
                        },
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

/// F-161 — the checklists lorries are checked against.
class ChecklistsScreen extends ConsumerWidget {
  const ChecklistsScreen({super.key});

  Future<void> _open(
    BuildContext context,
    WidgetRef ref,
    InventoryTemplate? t,
  ) async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => ChecklistEditor(template: t)),
    );
    if (changed == true) ref.invalidate(checklistsProvider);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = context.text;
    final list = ref.watch(checklistsProvider);
    final canCreate = ref.watch(accessProvider).can(Res.inventory, Act.create);
    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(title: const Text('Checklists')),
      floatingActionButton: canCreate
          ? FloatingActionButton.extended(
              onPressed: () => _open(context, ref, null),
              icon: const Icon(Icons.add),
              label: const Text('New checklist'),
            )
          : null,
      body: list.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => ErrorState(
          message: e is ApiError && e.isTransport
              ? 'No signal'
              : "Couldn't load the checklists",
          onRetry: () => ref.invalidate(checklistsProvider),
        ),
        data: (rows) => rows.isEmpty
            ? const EmptyState(
                icon: Icons.checklist,
                title: 'No checklists yet',
                body:
                    'A checklist is what a lorry should carry: tools, tarpaulin, papers.',
              )
            : ListView.separated(
                padding: const EdgeInsets.fromLTRB(
                  Space.gutter,
                  Space.s3,
                  Space.gutter,
                  96,
                ),
                itemCount: rows.length,
                separatorBuilder: (_, _) => const SizedBox(height: Space.s3),
                itemBuilder: (context, i) {
                  final x = rows[i];
                  return Card(
                    clipBehavior: Clip.antiAlias,
                    child: ListTile(
                      onTap: () => _open(context, ref, x),
                      title: Text(x.name, style: t.bodyStrong),
                      subtitle: Text(
                        [
                          '${x.items.length} items',
                          if (x.vehicleCount > 0)
                            'on ${x.vehicleCount} lorries',
                          ?x.vehicleType,
                        ].join(' · '),
                        style: t.caption.copyWith(color: c.textMuted),
                      ),
                      trailing: Icon(Icons.chevron_right, color: c.textDim),
                    ),
                  );
                },
              ),
      ),
    );
  }
}

class ChecklistEditor extends ConsumerStatefulWidget {
  const ChecklistEditor({super.key, this.template});

  final InventoryTemplate? template;

  @override
  ConsumerState<ChecklistEditor> createState() => _ChecklistEditorState();
}

class _ItemRow {
  _ItemRow(this.id, String name, int qty)
    : name = TextEditingController(text: name),
      qty = TextEditingController(text: '$qty');

  final String id;
  final TextEditingController name;
  final TextEditingController qty;

  void dispose() {
    name.dispose();
    qty.dispose();
  }
}

class _ChecklistEditorState extends ConsumerState<ChecklistEditor> {
  late final _name = TextEditingController(text: widget.template?.name ?? '');
  late final _type = TextEditingController(
    text: widget.template?.vehicleType ?? '',
  );
  late final List<_ItemRow> _items = [
    for (final i in widget.template?.items ?? const <TemplateItem>[])
      _ItemRow(i.itemId, i.name, i.standardQty),
  ];
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _type.dispose();
    for (final i in _items) {
      i.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final items = [
      for (final i in _items)
        if (i.name.text.trim().isNotEmpty)
          TemplateItem(
            itemId: i.id,
            name: i.name.text,
            standardQty: int.tryParse(i.qty.text.trim()) ?? 1,
          ),
    ];
    if (_name.text.trim().isEmpty || items.isEmpty) {
      setState(() => _error = 'A name and at least one item.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref
          .read(inventoryRepositoryProvider)
          .saveTemplate(
            templateBody(
              name: _name.text,
              vehicleType: _type.text.trim().isEmpty ? null : _type.text.trim(),
              items: items,
            ),
            id: widget.template?.templateId,
          );
      if (mounted) Navigator.pop(context, true);
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e.isTransport ? 'No signal. Nothing was saved.' : e.message;
      });
    }
  }

  Future<void> _delete() async {
    final x = widget.template!;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete ${x.name}?'),
        content: Text(
          x.vehicleCount > 0
              ? 'It is set on ${x.vehicleCount} lorries; they will have no checklist until another is set. Past checks are kept.'
              : 'Past checks are kept.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: context.colors.danger,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _saving = true);
    try {
      await ref.read(inventoryRepositoryProvider).deleteTemplate(x.templateId);
      if (mounted) Navigator.pop(context, true);
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e.isTransport ? 'No signal.' : e.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final a = ref.watch(accessProvider);
    final editing = widget.template != null;
    final editable = a.can(Res.inventory, editing ? Act.update : Act.create);
    final canDelete = editing && a.can(Res.inventory, Act.delete);

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        title: Text(editing ? widget.template!.name : 'New checklist'),
        actions: [
          if (canDelete)
            IconButton(
              tooltip: 'Delete',
              icon: const Icon(Icons.delete_outline),
              onPressed: _saving ? null : _delete,
            ),
        ],
      ),
      bottomNavigationBar: editable
          ? SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(Space.s3),
                child: FilledButton(
                  onPressed: _saving ? null : _save,
                  child: const Text('Save checklist'),
                ),
              ),
            )
          : null,
      body: ListView(
        padding: const EdgeInsets.fromLTRB(
          Space.gutter,
          Space.s3,
          Space.gutter,
          Space.s8,
        ),
        children: [
          TextField(
            controller: _name,
            enabled: editable,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(
              labelText: 'Name',
              hintText: '10-wheeler standard kit',
            ),
          ),
          const SizedBox(height: Space.s3),
          TextField(
            controller: _type,
            enabled: editable,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(
              labelText: 'For which lorries (optional)',
              hintText: 'Trailer',
            ),
          ),
          const SizedBox(height: Space.s4),
          Text(
            'What the lorry should carry',
            style: t.bodyStrong.copyWith(color: c.text),
          ),
          const SizedBox(height: Space.s2),
          for (var i = 0; i < _items.length; i++)
            Padding(
              key: ObjectKey(_items[i]),
              padding: const EdgeInsets.only(bottom: Space.s2),
              child: Row(
                children: [
                  Expanded(
                    flex: 4,
                    child: TextField(
                      controller: _items[i].name,
                      enabled: editable,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: InputDecoration(labelText: 'Item ${i + 1}'),
                    ),
                  ),
                  const SizedBox(width: Space.s2),
                  Expanded(
                    child: TextField(
                      controller: _items[i].qty,
                      enabled: editable,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      decoration: const InputDecoration(labelText: 'Qty'),
                    ),
                  ),
                  if (editable)
                    IconButton(
                      tooltip: 'Remove',
                      icon: const Icon(Icons.close, size: 18),
                      onPressed: () =>
                          setState(() => _items.removeAt(i).dispose()),
                    ),
                ],
              ),
            ),
          if (editable)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: () =>
                    setState(() => _items.add(_ItemRow('', '', 1))),
                icon: const Icon(Icons.add, size: 18),
                label: const Text('Add an item'),
              ),
            ),
          if (_error case final e?)
            Text(e, style: t.body.copyWith(color: c.danger)),
        ],
      ),
    );
  }
}
