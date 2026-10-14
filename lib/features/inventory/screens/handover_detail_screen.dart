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

/// One handover, and the two signatures that close it.
///
/// ## Where the record comes from
///
/// The list, not an endpoint. `inventoryRoutes.js` has `GET /handovers` and no
/// `GET /handovers/:id`, so there is nothing to fetch one by. That is fine
/// while the row came from the list the screen behind this one is already
/// holding, and it is why a deep link into a handover that is not in the last
/// thirty gets a stated miss rather than a spinner that never ends.
class HandoverDetailScreen extends ConsumerWidget {
  const HandoverDetailScreen({super.key, required this.handoverId});

  final String handoverId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final state = ref.watch(inventoryProvider);

    DriverHandover? handover;
    for (final h in state.handovers) {
      if (h.handoverId == handoverId) handover = h;
    }

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.pop(),
        ),
        title: Text(handover?.truckNo ?? 'Handover'),
      ),
      body: handover == null
          ? _missing(context, ref, state)
          : _body(context, ref, handover),
    );
  }

  Widget _missing(BuildContext context, WidgetRef ref, InventoryState state) {
    if (state.loading) {
      return const Padding(
        padding: EdgeInsets.all(Space.gutter),
        child: Column(
          children: [
            SkeletonBox(width: double.infinity, height: 96, radius: 12),
            SizedBox(height: Space.s2),
            SkeletonBox(width: double.infinity, height: 64, radius: 12),
          ],
        ),
      );
    }
    return EmptyState(
      icon: Icons.search_off,
      title: 'Handover not in this list',
      body:
          'Handovers are read thirty at a time and this one is older than '
          'that, or it belongs to another company.',
      action: FilledButton(
        onPressed: () => ref.read(inventoryProvider.notifier).refresh(),
        child: const Text('Reload'),
      ),
    );
  }

  Widget _body(BuildContext context, WidgetRef ref, DriverHandover h) {
    final c = context.colors;
    final t = context.text;
    final canSign = ref.watch(accessProvider).can(Res.inventory, Act.update);

    final short = h.checklist.where((i) => i.isException).toList();
    final fine = h.checklist.where((i) => !i.isException).toList();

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
                      h.truckNo,
                      style: t.titleM.copyWith(color: c.text).tnum,
                    ),
                  ),
                  InventoryPill(
                    label: h.statusLabel,
                    colour: h.isClosed ? c.success : c.warning,
                  ),
                ],
              ),
              const SizedBox(height: Space.s3),
              _Party(
                label: 'Handed over by',
                name: h.outgoingLabel,
                signedAt: h.outgoingAckAt,
              ),
              const SizedBox(height: Space.s2),
              _Party(
                label: 'Taken over by',
                name: h.incomingLabel,
                signedAt: h.incomingAckAt,
              ),
            ],
          ),
        ),
        const SizedBox(height: Space.s3),
        if (h.handoverDate != null)
          _MetaRow(label: 'Date', value: longDate(h.handoverDate!)),
        if (h.location != null) _MetaRow(label: 'Where', value: h.location!),
        if (h.notes != null) _MetaRow(label: 'Notes', value: h.notes!),
        const SizedBox(height: Space.s4),

        if (canSign && !h.isClosed) ...[
          _SignBar(handover: h),
          const SizedBox(height: Space.s4),
        ],

        if (short.isNotEmpty) ...[
          Text(
            'Missing or damaged',
            style: t.eyebrow.copyWith(color: c.textDim),
          ),
          const SizedBox(height: Space.s2),
          for (final i in short) ...[
            _ItemRow(item: i),
            const SizedBox(height: Space.s2),
          ],
          const SizedBox(height: Space.s3),
        ],

        if (fine.isNotEmpty) ...[
          Text('Verified', style: t.eyebrow.copyWith(color: c.textDim)),
          const SizedBox(height: Space.s2),
          for (final i in fine) ...[
            _ItemRow(item: i),
            const SizedBox(height: Space.s2),
          ],
        ],

        if (h.checklist.isEmpty)
          Text(
            'No checklist was recorded with this handover — the lorry had '
            'none assigned at the time.',
            style: t.caption.copyWith(color: c.textMuted),
          ),

        const SizedBox(height: Space.s3),
        Text(
          h.isClosed
              ? 'Both signatures are in, so this record can no longer be '
                    'changed.'
              : 'Once both drivers have signed, this record is fixed.',
          style: t.caption.copyWith(color: c.textDim),
        ),
      ],
    );
  }
}

/// The two signature buttons.
///
/// Each names whose signature it is. The server's `acknowledge` takes a `role`
/// and treats **anything that is not `'outgoing'` as the incoming driver**, so
/// there is no neutral "sign" here — a single button would have to pick one,
/// and picking silently is how a driver who is not present gets signed for.
class _SignBar extends ConsumerWidget {
  const _SignBar({required this.handover});

  final DriverHandover handover;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = context.text;

    return InventoryCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Signatures', style: t.eyebrow.copyWith(color: c.textDim)),
          const SizedBox(height: Space.s2),
          Text(
            'Hand the phone to each driver. The incoming signature closes the '
            'handover and nothing about it can be changed afterwards.',
            style: t.caption.copyWith(color: c.textMuted),
          ),
          const SizedBox(height: Space.s3),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: handover.outgoingSigned
                      ? null
                      : () => _sign(context, ref, outgoing: true),
                  child: Text(
                    handover.outgoingSigned
                        ? 'Outgoing signed'
                        : 'Outgoing signs',
                  ),
                ),
              ),
              const SizedBox(width: Space.s2),
              Expanded(
                child: FilledButton(
                  onPressed: handover.incomingSigned
                      ? null
                      : () => _sign(context, ref, outgoing: false),
                  child: Text(
                    handover.incomingSigned
                        ? 'Incoming signed'
                        : 'Incoming signs',
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _sign(
    BuildContext context,
    WidgetRef ref, {
    required bool outgoing,
  }) async {
    final who = outgoing ? handover.outgoingLabel : handover.incomingLabel;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Sign as $who?'),
        content: Text(
          outgoing
              ? 'Records that $who handed the lorry over in the state listed '
                    'here.'
              : 'Records that $who accepted the lorry as listed here. This '
                    'closes the handover for good.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Not yet'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Sign'),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref
          .read(inventoryRepositoryProvider)
          .queueAcknowledge(
            handoverId: handover.handoverId,
            truckNo: handover.truckNo,
            outgoing: outgoing,
          );
      ref.read(inventoryProvider.notifier).refresh(background: true);
      messenger.showSnackBar(SnackBar(content: Text('Signed as $who.')));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(ApiError.from(e).message)));
    }
  }
}

class _Party extends StatelessWidget {
  const _Party({
    required this.label,
    required this.name,
    required this.signedAt,
  });

  final String label;
  final String name;
  final DateTime? signedAt;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: t.caption.copyWith(color: c.textMuted)),
              const SizedBox(height: 2),
              Text(name, style: t.bodyStrong.copyWith(color: c.text)),
            ],
          ),
        ),
        if (signedAt != null)
          InventoryPill(
            label: 'Signed ${shortDate(signedAt!)}',
            colour: c.success,
            icon: Icons.check,
          )
        else
          InventoryPill(label: 'Not signed', colour: c.textDim),
      ],
    );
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

  final HandoverItem item;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;

    return InventoryCard(
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(item.name, style: t.bodyStrong.copyWith(color: c.text)),
                const SizedBox(height: 2),
                Text(
                  '${item.verifiedQty} of ${item.expectedQty}',
                  style: t.caption.copyWith(color: c.textMuted).tnum,
                ),
              ],
            ),
          ),
          InventoryPill(
            label: item.status.label,
            colour: handoverStatusColour(context, item.status),
          ),
        ],
      ),
    );
  }
}
