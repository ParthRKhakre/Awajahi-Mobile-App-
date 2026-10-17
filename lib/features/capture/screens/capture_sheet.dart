import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../auth/auth_controller.dart';
import '../../auth/session.dart';

/// Board 16 — the **+** sheet. One thumb-tap from anywhere.
///
/// Ordered by daily frequency, not by module hierarchy: an owner logs several
/// diesel bills a day and creates a trip perhaps twice. The first item is
/// visually promoted for the same reason.
class CaptureSheet extends ConsumerWidget {
  const CaptureSheet({super.key});

  static Future<void> show(BuildContext context) {
    return showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => const CaptureSheet(),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = context.text;
    final perms = ref.watch(permissionsProvider);
    final access = ref.watch(accessProvider);

    final actions = <_Action>[
      if (perms.can(Res.expenses, Act.create))
        _Action(
          icon: Icons.receipt_long_outlined,
          title: 'Add expense',
          body: 'Diesel, toll, repair, driver advance',
          route: '/capture/expense',
          promoted: true,
        ),
      if (perms.can(Res.expenses, Act.create))
        _Action(
          icon: Icons.call_split,
          title: 'Split a bill',
          body: 'One diesel bill for three lorries',
          route: '/capture/split',
        ),
      if (perms.can(Res.partyPayments, Act.create))
        _Action(
          icon: Icons.south_west,
          title: 'Record payment',
          body: 'Money received from a customer',
          route: '/capture/payment',
          colour: c.success,
        ),
      if (perms.can(Res.expenses, Act.create) && access.canSeeBankDetails)
        _Action(
          icon: Icons.swap_horiz,
          title: 'Move money',
          body: 'Between your own bank accounts',
          route: '/capture/transfer',
          colour: c.info,
        ),
      if (perms.can(Res.documents, Act.create))
        _Action(
          icon: Icons.photo_camera_outlined,
          title: 'Snap a document',
          body: 'POD, RC, insurance, permit',
          route: '/documents/new',
          colour: c.info,
        ),
      if (perms.can(Res.documents, Act.create))
        _Action(
          icon: Icons.auto_awesome_outlined,
          title: 'Quick upload',
          body: 'A pile of bilties, PODs and bills at once',
          route: '/documents/quick',
          colour: c.info,
        ),
      if (perms.can(Res.trips, Act.create))
        _Action(
          icon: Icons.route_outlined,
          title: 'Create a trip',
          body: 'Route, lorry, freight',
          route: '/trips/new',
          colour: c.secondary,
        ),
    ];

    return Container(
      decoration: BoxDecoration(
        color: c.surface3,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      ),
      padding: const EdgeInsets.fromLTRB(
        Space.gutter,
        Space.s3,
        Space.gutter,
        Space.s5,
      ),
      child: SafeArea(
        top: false,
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
            Text('What happened?', style: t.titleM),
            const SizedBox(height: Space.s4),
            if (actions.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: Space.s4),
                child: Text(
                  'Your role cannot add anything here.',
                  style: t.body.copyWith(color: c.textMuted),
                ),
              )
            else
              for (var i = 0; i < actions.length; i++) ...[
                if (i != 0) const SizedBox(height: Space.s2 + 2),
                _Tile(
                  action: actions[i],
                  onTap: () {
                    Navigator.of(context).pop();
                    context.push(actions[i].route);
                  },
                ),
              ],
          ],
        ),
      ),
    );
  }
}

class _Action {
  const _Action({
    required this.icon,
    required this.title,
    required this.body,
    required this.route,
    this.promoted = false,
    this.colour,
  });

  final IconData icon;
  final String title;
  final String body;
  final String route;
  final bool promoted;
  final Color? colour;
}

class _Tile extends StatelessWidget {
  const _Tile({required this.action, required this.onTap});

  final _Action action;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final tint = action.colour ?? c.primary;

    return InkWell(
      onTap: onTap,
      borderRadius: Radii.cardBorder,
      child: Container(
        // 72dp, inside the thumb arc.
        constraints: const BoxConstraints(minHeight: 72),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: c.bg,
          borderRadius: Radii.cardBorder,
          border: Border.all(
            color: action.promoted
                ? c.primary.withValues(alpha: 0.28)
                : c.border,
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: action.promoted ? c.primary : c.tint(tint),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(
                action.icon,
                size: 21,
                color: action.promoted ? c.onPrimary : tint,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(action.title, style: t.body.copyWith(color: c.text)),
                  const SizedBox(height: 1),
                  Text(
                    action.body,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.caption.copyWith(color: c.textMuted),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
