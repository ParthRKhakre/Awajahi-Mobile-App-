import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/time/ist.dart';
import '../../../ui/widgets/states.dart';
import '../compliance_controller.dart';
import '../models/compliance.dart';
import '../widgets/compliance_bits.dart';

/// Board 39 — F2-21.
///
/// One screen for everything with a date on it. It mirrors what
/// `jobs/expiryAlerts.js` already emails daily at 08:00 IST, and when F2-22
/// lands the push notifications reuse that job's logic. Two definitions of
/// "expiring" is how a customer gets an email about a document the app says
/// is fine.
class ExpiringSoonScreen extends ConsumerWidget {
  const ExpiringSoonScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final state = ref.watch(complianceControllerProvider);
    final fleet = state.fleet;

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.pop(),
        ),
        title: const Text('Expiring soon'),
      ),
      body: fleet == null
          ? const Center(child: CircularProgressIndicator())
          : _body(context, state, fleet),
    );
  }

  Widget _body(
    BuildContext context,
    ComplianceState state,
    FleetCompliance fleet,
  ) {
    final items = fleet.expiringItems;

    if (items.isEmpty) {
      return ListView(
        children: [
          SizedBox(
            height: 480,
            child: EmptyState(
              icon: Icons.verified_outlined,
              title: fleet.validCount > 0
                  ? 'Nothing expiring'
                  : 'Nothing checked yet',
              body: fleet.validCount > 0
                  ? 'No paperwork across your fleet expires in the next 30 days.'
                  : "We don't have expiry dates for any of your lorries yet.",
            ),
          ),
        ],
      );
    }

    // Expired → this week → next 30 days. Worst first.
    final expired = items.where((i) => i.state == ExpiryState.expired).toList();
    final thisWeek = items
        .where((i) => i.state == ExpiryState.soon && i.daysLeft <= 7)
        .toList();
    final later = items
        .where((i) => i.state == ExpiryState.soon && i.daysLeft > 7)
        .toList();

    return ListView(
      padding: const EdgeInsets.fromLTRB(
        Space.gutter,
        0,
        Space.gutter,
        Space.s8 * 2,
      ),
      children: [
        if (state.offline && state.fetchedAt != null) ...[
          Align(
            alignment: Alignment.centerLeft,
            child: StaleChip(fetchedAt: state.fetchedAt!),
          ),
          const SizedBox(height: Space.s3),
        ],
        Row(
          children: [
            Expanded(
              child: _Counter(
                n: expired.length,
                label: 'Expired',
                danger: true,
              ),
            ),
            const SizedBox(width: Space.s2 + 2),
            Expanded(
              child: _Counter(
                n: thisWeek.length + later.length,
                label: 'Next 30 days',
              ),
            ),
          ],
        ),
        const SizedBox(height: Space.s4),
        if (expired.isNotEmpty)
          _group(context, 'Already expired', expired, true),
        if (thisWeek.isNotEmpty) _group(context, 'This week', thisWeek, false),
        if (later.isNotEmpty) _group(context, 'Next 30 days', later, false),
      ],
    );
  }

  Widget _group(
    BuildContext context,
    String title,
    List<ExpiryItem> items,
    bool danger,
  ) {
    final c = context.colors;
    final t = context.text;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(2, Space.s4, 2, Space.s2),
          child: Text(
            title.toUpperCase(),
            style: t.eyebrow.copyWith(color: c.textDim),
          ),
        ),
        Container(
          decoration: BoxDecoration(
            color: c.card,
            borderRadius: Radii.cardBorder,
            border: Border.all(
              color: danger ? c.danger.withValues(alpha: 0.26) : c.border,
            ),
          ),
          padding: const EdgeInsets.symmetric(horizontal: Space.s3 + 2),
          child: Column(
            children: [
              for (var i = 0; i < items.length; i++) ...[
                _Row(item: items[i]),
                if (i != items.length - 1) Divider(height: 1, color: c.border),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _Counter extends StatelessWidget {
  const _Counter({required this.n, required this.label, this.danger = false});

  final int n;
  final String label;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final colour = danger ? c.danger : c.warning;
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 11),
      decoration: BoxDecoration(
        color: c.card,
        borderRadius: Radii.cardBorder,
        border: Border.all(
          color: n > 0 ? colour.withValues(alpha: 0.30) : c.border,
        ),
      ),
      child: Column(
        children: [
          Text(
            '$n',
            style: t.titleL.copyWith(color: n > 0 ? colour : c.textDim).tnum,
          ),
          const SizedBox(height: 2),
          Text(label, style: t.caption.copyWith(color: c.textMuted)),
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.item});

  final ExpiryItem item;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final colour = expiryColour(context, item.state);
    final days = item.daysLeft;

    // An expired row says HOW LONG it has been expired. "15 days ago" is a
    // different conversation from "yesterday".
    final detail = days < 0
        ? 'Lapsed ${shortDate(item.date)} · ${-days} ${-days == 1 ? 'day' : 'days'} ago'
        : '${shortDate(item.date)} · ${days == 0 ? 'today' : 'in $days ${days == 1 ? 'day' : 'days'}'}';

    return InkWell(
      onTap: () =>
          context.push('/compliance/${Uri.encodeComponent(item.owner)}'),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: Space.s3),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: c.tint(colour),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                Icons.local_shipping_outlined,
                size: 18,
                color: colour,
              ),
            ),
            const SizedBox(width: Space.s3),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text.rich(
                    TextSpan(
                      style: t.bodyStrong.copyWith(color: c.text),
                      children: [
                        TextSpan(text: item.label),
                        const TextSpan(text: '  ·  '),
                        TextSpan(
                          text: item.owner,
                          style: t.plate.copyWith(
                            color: c.textMuted,
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(detail, style: t.caption.copyWith(color: colour).tnum),
                ],
              ),
            ),
            Icon(Icons.chevron_right, size: 18, color: c.textDim),
          ],
        ),
      ),
    );
  }
}
