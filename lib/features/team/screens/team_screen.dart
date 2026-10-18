import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../core/time/ist.dart';
import '../../../ui/widgets/states.dart';
import '../../auth/auth_controller.dart';
import '../../auth/session.dart';
import '../models/team_member.dart';
import '../team_actions.dart';
import '../team_controller.dart';
import 'roles_screen.dart';

/// Phase 10 — who can get into this company's data, and as what.
///
/// Every control on it is gated separately, because the grants are separate:
/// the seeded manager holds `users` read, create and update but **not**
/// delete, so it can invite somebody and change their role and cannot take
/// their access away.
class TeamScreen extends ConsumerWidget {
  const TeamScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final state = ref.watch(teamProvider);
    final access = ref.watch(accessProvider);
    final meId = ref.watch(sessionProvider)?.userId;

    // Inviting needs both: `users:create` to add the person, and `roles:read`
    // to name the role they are added as. The seeded manager and operations
    // manager hold both; an accountant holds neither.
    final canInvite =
        access.can(Res.users, Act.create) && access.canRead(Res.roles);

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.pop(),
        ),
        title: const Text('Team'),
        actions: [
          // F-160.
          if (ref.watch(accessProvider).canRead(Res.roles))
            IconButton(
              tooltip: 'Roles',
              icon: const Icon(Icons.admin_panel_settings_outlined),
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute(builder: (_) => const RolesScreen()),
              ),
            ),
          if (canInvite)
            IconButton(
              tooltip: 'Invite someone',
              icon: const Icon(Icons.person_add_alt_1_outlined),
              onPressed: () => context.push('/team/invite'),
            ),
        ],
      ),
      body: RefreshIndicator(
        color: c.primary,
        backgroundColor: c.surface2,
        onRefresh: () => ref.read(teamProvider.notifier).refresh(),
        child: _body(context, ref, state, meId),
      ),
    );
  }

  Widget _body(
    BuildContext context,
    WidgetRef ref,
    TeamState state,
    String? meId,
  ) {
    const pad = EdgeInsets.fromLTRB(
      Space.gutter,
      Space.s3,
      Space.gutter,
      Space.s8,
    );

    if (state.loading && !state.hasData) {
      return ListView(
        padding: pad,
        children: const [
          SkeletonBox(width: double.infinity, height: 64, radius: 12),
          SizedBox(height: Space.s2),
          SkeletonBox(width: double.infinity, height: 64, radius: 12),
          SizedBox(height: Space.s2),
          SkeletonBox(width: double.infinity, height: 64, radius: 12),
        ],
      );
    }

    if (state.failed && !state.hasData) {
      return ListView(
        padding: pad,
        children: [
          SizedBox(
            height: MediaQuery.sizeOf(context).height * 0.5,
            child: ErrorState(
              message: "Couldn't load the team",
              onRetry: () => ref.read(teamProvider.notifier).refresh(),
            ),
          ),
        ],
      );
    }

    if (!state.hasData) {
      return ListView(
        padding: pad,
        children: [
          SizedBox(
            height: MediaQuery.sizeOf(context).height * 0.5,
            child: const EmptyState(
              icon: Icons.group_outlined,
              title: 'Nobody else yet',
              body:
                  'Invite somebody and they will appear here with the role '
                  'you gave them.',
            ),
          ),
        ],
      );
    }

    // Outside parties last, then alphabetically. A supplier or driver with a
    // login is a different kind of row from a colleague, and burying them in
    // the middle of the staff list is how one gets left behind after a job
    // ends.
    final rows = [...state.rows]
      ..sort((a, b) {
        if (a.isOutsider != b.isOutsider) return a.isOutsider ? 1 : -1;
        return a.displayName.toLowerCase().compareTo(
          b.displayName.toLowerCase(),
        );
      });

    final outsiders = rows.where((r) => r.isOutsider).length;

    return ListView(
      padding: pad,
      children: [
        if (state.offline && state.fetchedAt != null) ...[
          Align(
            alignment: Alignment.centerLeft,
            child: StaleChip(fetchedAt: state.fetchedAt!),
          ),
          const SizedBox(height: Space.s3),
        ],
        _Summary(total: rows.length, outsiders: outsiders),
        const SizedBox(height: Space.s3),
        for (final m in rows) ...[
          _MemberRow(
            member: m,
            isMe: m.userId == meId,
            onTap: () => showMemberActions(context, ref, m),
          ),
          const SizedBox(height: Space.s2),
        ],
        const SizedBox(height: Space.s3),
        Text(
          'What a role can see and do is decided by its permissions, not by '
          'its name. Roles themselves are written on the web.',
          style: context.text.caption.copyWith(color: context.colors.textDim),
        ),
      ],
    );
  }
}

class _Summary extends StatelessWidget {
  const _Summary({required this.total, required this.outsiders});

  final int total;
  final int outsiders;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return Text(
      outsiders == 0
          ? '$total with access'
          : '$total with access · $outsiders from outside the company',
      style: t.caption.copyWith(color: c.textMuted),
    );
  }
}

class _MemberRow extends StatelessWidget {
  const _MemberRow({
    required this.member,
    required this.isMe,
    required this.onTap,
  });

  final TeamMember member;
  final bool isMe;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;

    final contact = member.phone?.trim().isNotEmpty == true
        ? member.phone!.trim()
        : (member.email?.trim() ?? '');

    return InkWell(
      onTap: onTap,
      borderRadius: Radii.cardBorder,
      child: Container(
        padding: const EdgeInsets.all(Space.s3 + 2),
        decoration: BoxDecoration(
          color: c.card,
          borderRadius: Radii.cardBorder,
          border: Border.all(color: c.border),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          member.displayName,
                          style: t.bodyStrong.copyWith(color: c.text),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (isMe) ...[
                        const SizedBox(width: Space.s2),
                        Text(
                          'you',
                          style: t.caption.copyWith(color: c.textDim),
                        ),
                      ],
                    ],
                  ),
                  if (contact.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      contact,
                      style: t.caption.copyWith(color: c.textMuted).tnum,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                  if (member.grantedAt != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      'Added ${shortDate(member.grantedAt!)}',
                      style: t.caption.copyWith(color: c.textDim),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: Space.s2),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                _Pill(
                  label: member.roleLabel,
                  colour: member.isOutsider ? c.warning : c.primary,
                ),
                if (member.isPending) ...[
                  const SizedBox(height: 4),
                  Text('Invited', style: t.caption.copyWith(color: c.textDim)),
                ] else if (!member.isActive) ...[
                  const SizedBox(height: 4),
                  Text('No access', style: t.caption.copyWith(color: c.danger)),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.label, required this.colour});

  final String label;
  final Color colour;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: c.tint(colour),
        borderRadius: Radii.pillBorder,
      ),
      child: Text(
        label,
        style: context.text.caption.copyWith(
          fontSize: 11,
          color: colour,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
