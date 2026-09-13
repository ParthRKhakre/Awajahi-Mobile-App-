import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/error/api_error.dart';
import '../../core/theme/app_theme.dart';
import '../../core/theme/tokens.dart';
import '../auth/auth_controller.dart';
import '../auth/session.dart';
import 'models/role_option.dart';
import 'models/team_member.dart';
import 'team_controller.dart';

/// What can be done to one member, from the row.
///
/// Gated per action, because `users:update` and `users:delete` are separate
/// grants: the seeded manager and operations_manager hold read, create and
/// update, and **not** delete, so they can change somebody's role but cannot
/// take their access away.
///
/// A role that can do neither still gets the sheet, and it says so. A row that
/// does nothing when tapped reads as a broken row; "your role can see who is
/// on the team but not change it" reads as the answer it is.
Future<void> showMemberActions(
  BuildContext context,
  WidgetRef ref,
  TeamMember member,
) {
  final access = ref.read(accessProvider);
  final canChange = access.can(Res.users, Act.update);
  final canRevoke = access.can(Res.users, Act.delete);
  final isSelf = ref.read(sessionProvider)?.userId == member.userId;

  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: context.colors.surface3,
    shape: const RoundedRectangleBorder(borderRadius: Radii.sheetBorder),
    builder: (_) => _MemberSheet(
      member: member,
      canChange: canChange && !isSelf,
      canRevoke: canRevoke && !isSelf,
      isSelf: isSelf,
    ),
  );
}

class _MemberSheet extends ConsumerWidget {
  const _MemberSheet({
    required this.member,
    required this.canChange,
    required this.canRevoke,
    required this.isSelf,
  });

  final TeamMember member;
  final bool canChange;
  final bool canRevoke;
  final bool isSelf;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = context.text;

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          Space.gutter,
          Space.s5,
          Space.gutter,
          Space.s4,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              member.displayName,
              style: t.titleM.copyWith(color: c.text),
            ),
            const SizedBox(height: 2),
            Text(
              '${member.roleLabel}${member.isOutsider ? ' · outside the company' : ''}',
              style: t.caption.copyWith(color: c.textMuted),
            ),
            const SizedBox(height: Space.s4),

            if (isSelf)
              // Not a permission question. The server would allow an owner to
              // change their own role and lock themselves out of their own
              // company, and no screen should make that a two-tap mistake.
              Text(
                'This is you. Your own role and access are changed from the '
                'web, deliberately.',
                style: t.body.copyWith(color: c.textMuted),
              ),

            // The context to hand on is the navigator's, not this sheet's.
            //
            // Both of these close the sheet and then open something else, and
            // this widget goes away with it — looking an ancestor up off a
            // dead context throws. Same reason `challan_detail_sheet` captures
            // `navigator.context` before it pops.
            if (canChange)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.badge_outlined, color: c.primary),
                title: const Text('Change role'),
                onTap: () {
                  final navigator = Navigator.of(context);
                  final root = navigator.context;
                  navigator.pop();
                  _changeRole(root, ref, member);
                },
              ),

            if (canRevoke)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(Icons.person_remove_outlined, color: c.danger),
                title: Text(
                  'Remove access',
                  style: TextStyle(color: c.danger),
                ),
                onTap: () {
                  final navigator = Navigator.of(context);
                  final root = navigator.context;
                  navigator.pop();
                  _confirmRevoke(root, ref, member);
                },
              ),

            if (!isSelf && !canChange && !canRevoke)
              Text(
                'Your role can see who is on the team but not change it.',
                style: t.body.copyWith(color: c.textMuted),
              ),
          ],
        ),
      ),
    );
  }
}

Future<void> _changeRole(
  BuildContext context,
  WidgetRef ref,
  TeamMember member,
) async {
  final picked = await showModalBottomSheet<RoleOption>(
    context: context,
    backgroundColor: context.colors.surface3,
    shape: const RoundedRectangleBorder(borderRadius: Radii.sheetBorder),
    builder: (_) => _RolePicker(current: member.roleName),
  );
  if (picked == null || !context.mounted) return;

  final messenger = ScaffoldMessenger.of(context);
  try {
    await ref.read(teamRepositoryProvider).changeRole(
          member.userId,
          picked.roleId,
        );
    ref.read(teamProvider.notifier).refresh();
    messenger.showSnackBar(
      SnackBar(
        content: Text('${member.displayName} is now ${picked.name}.'),
      ),
    );
  } catch (e) {
    messenger.showSnackBar(
      SnackBar(content: Text(ApiError.from(e).message)),
    );
  }
}

class _RolePicker extends ConsumerWidget {
  const _RolePicker({required this.current});

  final String current;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = context.text;
    final roles = ref.watch(rolesProvider);

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(
          Space.gutter,
          Space.s5,
          Space.gutter,
          Space.s4,
        ),
        child: roles.when(
          loading: () => const Padding(
            padding: EdgeInsets.all(Space.s6),
            child: Center(child: CircularProgressIndicator()),
          ),
          error: (e, _) => Padding(
            padding: const EdgeInsets.all(Space.s4),
            child: Text(
              ApiError.from(e).message,
              style: t.body.copyWith(color: c.danger),
            ),
          ),
          data: (all) {
            // Owner is not assignable here for the same reason it is not
            // offered on an invitation: the server refuses it, and a
            // transfer of ownership is not a role change.
            final options = all.where((r) => !r.isOwner).toList();
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Change role to', style: t.titleM.copyWith(color: c.text)),
                const SizedBox(height: Space.s3),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final r in options)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(r.name),
                          subtitle: r.description == null
                              ? null
                              : Text(
                                  r.description!,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                          trailing: r.roleId == current
                              ? Icon(Icons.check, color: c.primary, size: 18)
                              : null,
                          enabled: r.roleId != current,
                          onTap: () => Navigator.of(context).pop(r),
                        ),
                    ],
                  ),
                ),
                if (options.any((r) => r.needsEntityLink))
                  Padding(
                    padding: const EdgeInsets.only(top: Space.s3),
                    child: Text(
                      'Moving someone to Driver or Supplier needs their record '
                      'linked, which is done from the web.',
                      style: t.caption.copyWith(color: c.textDim),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

Future<void> _confirmRevoke(
  BuildContext context,
  WidgetRef ref,
  TeamMember member,
) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('Remove ${member.displayName}?'),
      // What actually happens, rather than a warning. The membership is
      // marked revoked, not deleted: they keep any other company they belong
      // to, and the row stays here saying "No access" so it is visible that
      // somebody was removed rather than never added.
      content: const Text(
        'They lose access to this company immediately. Their account and any '
        'other company they belong to are untouched, and you can invite them '
        'again.',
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
          child: const Text('Remove access'),
        ),
      ],
    ),
  );

  if (ok != true || !context.mounted) return;

  final messenger = ScaffoldMessenger.of(context);
  try {
    await ref.read(teamRepositoryProvider).revoke(member.userId);
    ref.read(teamProvider.notifier).refresh();
    messenger.showSnackBar(
      SnackBar(content: Text('${member.displayName} no longer has access.')),
    );
  } catch (e) {
    messenger.showSnackBar(
      SnackBar(content: Text(ApiError.from(e).message)),
    );
  }
}
