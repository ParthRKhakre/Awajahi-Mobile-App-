import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/error/api_error.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/time/ist.dart';
import '../../../ui/widgets/states.dart';
import '../../auth/auth_controller.dart';
import '../../auth/session.dart';
import '../inventory_controller.dart';
import '../models/inventory.dart';
import '../widgets/inventory_bits.dart';

final _auditProvider = FutureProvider.autoDispose.family<InventoryAudit, String>(
  (ref, id) => ref.watch(inventoryRepositoryProvider).fetchAudit(id),
);

/// One check, as it was recorded.
///
/// Read-only by design, not by omission: `InventoryAuditSchema` throws on any
/// update once the status is `completed`, so an edit control here would be a
/// button that always fails. A correction is a new check, and the screen says
/// that in words rather than leaving the reader to discover it.
class AuditDetailScreen extends ConsumerWidget {
  const AuditDetailScreen({super.key, required this.auditId});

  final String auditId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final async = ref.watch(_auditProvider(auditId));
    final canDelete = ref.watch(accessProvider).can(Res.inventory, Act.delete);

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.pop(),
        ),
        title: Text(async.valueOrNull?.truckNo ?? 'Check'),
        actions: [
          if (canDelete && async.hasValue)
            IconButton(
              tooltip: 'Delete this check',
              icon: const Icon(Icons.delete_outline),
              onPressed: () => _confirmDelete(context, ref, async.value!),
            ),
        ],
      ),
      body: async.when(
        loading: () => const Padding(
          padding: EdgeInsets.all(Space.gutter),
          child: Column(
            children: [
              SkeletonBox(width: double.infinity, height: 96, radius: 12),
              SizedBox(height: Space.s2),
              SkeletonBox(width: double.infinity, height: 64, radius: 12),
            ],
          ),
        ),
        error: (e, _) => ErrorState(
          message: "Couldn't load the check",
          detail: ApiError.from(e).message,
          onRetry: () => ref.invalidate(_auditProvider(auditId)),
        ),
        data: (audit) => _body(context, ref, audit),
      ),
    );
  }

  Widget _body(BuildContext context, WidgetRef ref, InventoryAudit audit) {
    final c = context.colors;
    final t = context.text;

    final exceptions = audit.items.where((i) => i.isException).toList();
    final clean = audit.items.where((i) => !i.isException).toList();

    return ListView(
      padding: const EdgeInsets.fromLTRB(
        Space.gutter,
        Space.s3,
        Space.gutter,
        Space.s8,
      ),
      children: [
        InventoryCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      audit.templateName ?? 'Checklist',
                      style: t.titleM.copyWith(color: c.text),
                    ),
                  ),
                  InventoryPill(
                    label: audit.isDraft ? 'Draft' : audit.compliance.label,
                    colour: audit.isDraft
                        ? c.textDim
                        : ratingColour(context, audit.compliance),
                  ),
                ],
              ),
              const SizedBox(height: Space.s3),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: InventoryStat(
                      value: '${audit.totalGood}',
                      label: 'Items good',
                      colour: c.success,
                    ),
                  ),
                  Expanded(
                    child: InventoryStat(
                      value: '${audit.totalMissing}',
                      label: 'Items missing',
                      colour: audit.totalMissing > 0 ? c.danger : null,
                      // The distinction the server's totals cannot make. Two
                      // tyres off one line is one missing item and two units
                      // short, and an owner ordering replacements needs the
                      // second number.
                      footnote: audit.unitsShort > 0
                          ? '${audit.unitsShort} units short'
                          : null,
                    ),
                  ),
                  Expanded(
                    child: InventoryStat(
                      value:
                          '${audit.totalDamaged + audit.totalNeedsReplacement}',
                      label: 'Damaged or to replace',
                      colour:
                          audit.totalDamaged + audit.totalNeedsReplacement > 0
                          ? c.warning
                          : null,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: Space.s3),
        _MetaRow(
          label: 'Checked',
          value: audit.auditDate == null
              ? 'No date'
              : longDate(audit.auditDate!),
        ),
        _MetaRow(label: 'By', value: audit.auditorName ?? 'Not recorded'),
        if (audit.branch != null)
          _MetaRow(label: 'Branch', value: audit.branch!),
        const SizedBox(height: Space.s4),

        if (exceptions.isNotEmpty) ...[
          Text(
            'Needs attention',
            style: t.eyebrow.copyWith(color: c.textDim),
          ),
          const SizedBox(height: Space.s2),
          for (final i in exceptions) ...[
            _ItemRow(item: i),
            const SizedBox(height: Space.s2),
          ],
          const SizedBox(height: Space.s3),
        ],

        if (clean.isNotEmpty) ...[
          Text('All present', style: t.eyebrow.copyWith(color: c.textDim)),
          const SizedBox(height: Space.s2),
          for (final i in clean) ...[
            _ItemRow(item: i),
            const SizedBox(height: Space.s2),
          ],
        ],

        const SizedBox(height: Space.s3),
        Text(
          audit.isDraft
              ? 'A draft counts towards nothing until it is completed — not '
                    'the register, not the fleet figures.'
              : 'A completed check cannot be edited. If something here is '
                    'wrong, take a new check of the same lorry.',
          style: t.caption.copyWith(color: c.textDim),
        ),
      ],
    );
  }

  Future<void> _confirmDelete(
    BuildContext context,
    WidgetRef ref,
    InventoryAudit audit,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete this check of ${audit.truckNo}?'),
        content: const Text(
          'It stops counting towards the register and the fleet figures. The '
          'deletion itself is recorded in the lorry history, with who did it.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Keep'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: context.colors.danger,
            ),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    try {
      await ref.read(inventoryRepositoryProvider).deleteAudit(audit.auditId);
      await ref.read(inventoryProvider.notifier).refresh();
      messenger.showSnackBar(
        SnackBar(content: Text('Check of ${audit.truckNo} deleted.')),
      );
      if (navigator.canPop()) navigator.pop();
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(ApiError.from(e).message)));
    }
  }
}

class _MetaRow extends StatelessWidget {
  const _MetaRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 92,
            child: Text(label, style: t.caption.copyWith(color: c.textMuted)),
          ),
          Expanded(
            child: Text(value, style: t.body.copyWith(color: c.text)),
          ),
        ],
      ),
    );
  }
}

class _ItemRow extends StatelessWidget {
  const _ItemRow({required this.item});

  final AuditItem item;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final colour = conditionColour(context, item.condition);

    return InventoryCard(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(item.name, style: t.bodyStrong.copyWith(color: c.text)),
                const SizedBox(height: 2),
                Text(
                  '${item.actualQty} of ${item.standardQty}'
                  '${item.shortageQty > 0 ? ' · ${item.shortageQty} short' : ''}',
                  style: t.caption.copyWith(color: c.textMuted).tnum,
                ),
                if (item.remarks.trim().isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    item.remarks.trim(),
                    style: t.caption.copyWith(color: c.textDim),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: Space.s2),
          InventoryPill(label: item.condition.label, colour: colour),
        ],
      ),
    );
  }
}
