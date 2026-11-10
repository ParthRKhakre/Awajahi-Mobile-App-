import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/error/api_error.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../ui/widgets/states.dart';
import '../../auth/auth_controller.dart';
import '../roles.dart';
import '../team_controller.dart' as team;
import '../../../core/flags.dart';

/// F-160 — Team → Roles: every role, what it reaches and who has it; the
/// company's own roles made, changed and removed here.
class RolesScreen extends ConsumerWidget {
  const RolesScreen({super.key});

  Future<void> _open(
    BuildContext context,
    WidgetRef ref,
    RoleDef? role,
    List<RoleDef> all,
  ) async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => RoleEditor(role: role, startFrom: all),
      ),
    );
    if (changed == true) {
      ref.invalidate(roleDefsProvider);
      // The invite and change-role pickers list roles too.
      ref.invalidate(team.rolesProvider);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = context.text;
    final list = ref.watch(roleDefsProvider);
    final edit = canEditRoles(ref.watch(accessProvider));

    Widget tile(RoleDef r, List<RoleDef> all) => Card(
      key: ValueKey('role-${r.id}'),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        onTap: () => _open(context, ref, r, all),
        title: Text(r.name, style: t.bodyStrong),
        subtitle: Text(
          [
            r.reach,
            '${r.assigned} ${r.assigned == 1 ? 'person' : 'people'}',
          ].join(' · '),
          style: t.caption.copyWith(color: c.textMuted),
        ),
        trailing: r.locked
            ? Icon(Icons.lock_outline, size: 18, color: c.textDim)
            : Icon(Icons.chevron_right, color: c.textDim),
      ),
    );

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(title: const Text('Roles')),
      floatingActionButton: edit && list.hasValue
          ? FloatingActionButton.extended(
              onPressed: () => _open(context, ref, null, [
                ...list.requireValue.system,
                ...list.requireValue.custom,
              ]),
              icon: const Icon(Icons.add),
              label: const Text('New role'),
            )
          : null,
      body: list.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => ErrorState(
          message: e is ApiError && e.isTransport
              ? 'No signal'
              : "Couldn't load the roles",
          onRetry: () => ref.invalidate(roleDefsProvider),
        ),
        data: (r) {
          final all = [...r.system, ...r.custom];
          return ListView(
            padding: const EdgeInsets.fromLTRB(
              Space.gutter,
              Space.s3,
              Space.gutter,
              96,
            ),
            children: [
              if (r.custom.isNotEmpty) ...[
                Text(
                  "THE COMPANY'S",
                  style: t.eyebrow.copyWith(color: c.textDim),
                ),
                const SizedBox(height: Space.s2),
                for (final x in r.custom) tile(x, all),
                const SizedBox(height: Space.s4),
              ],
              Text('BUILT IN', style: t.eyebrow.copyWith(color: c.textDim)),
              const SizedBox(height: Space.s2),
              for (final x in r.system) tile(x, all),
              if (!edit)
                Padding(
                  padding: const EdgeInsets.only(top: Space.s3),
                  child: Text(
                    Flags.customRoleEditing
                        ? 'Only the owner can change roles from the phone.'
                        : 'Changing roles from the phone comes in a later '
                              'update. Use the website for now.',
                    style: t.caption.copyWith(color: c.textDim),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

/// Make a role (starting from another, or blank) or change one. Shows the
/// grid read-only for the owner and admin roles and for anyone who may not
/// edit roles. Returns true when the server changed something.
class RoleEditor extends ConsumerStatefulWidget {
  const RoleEditor({super.key, this.role, this.startFrom = const []});

  final RoleDef? role;
  final List<RoleDef> startFrom;

  @override
  ConsumerState<RoleEditor> createState() => _RoleEditorState();
}

class _RoleEditorState extends ConsumerState<RoleEditor> {
  late final _name = TextEditingController(text: widget.role?.name ?? '');
  late final _about = TextEditingController(
    text: widget.role?.description ?? '',
  );
  late Map<String, Set<String>> _grid = _copy(
    widget.role?.permissions ?? const {},
  );
  bool _saving = false;
  String? _error;

  static Map<String, Set<String>> _copy(Map<String, Set<String>> p) => {
    for (final e in p.entries) e.key: {...e.value},
  };

  bool get _creating => widget.role == null;

  @override
  void dispose() {
    _name.dispose();
    _about.dispose();
    super.dispose();
  }

  bool _on(String res, String act) {
    final a = _grid[res];
    return a != null && (a.contains(act) || a.contains('*'));
  }

  void _toggle(String res, String act, bool on) {
    setState(() {
      final a = {...?_grid[res]}..remove('*');
      if (on) {
        a.add(act);
        // Anything else needs seeing it first.
        a.add('read');
      } else {
        a.remove(act);
        // Not seeing it takes everything else with it.
        if (act == 'read') a.clear();
      }
      _grid = {..._grid, res: a};
    });
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.length < 2) {
      setState(() => _error = 'Give the role a name.');
      return;
    }
    final perms = rolePayload(_grid);
    if (perms.isEmpty) {
      setState(() => _error = 'Tick at least one thing this role may see.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final repo = ref.read(rolesRepositoryProvider);
    try {
      if (_creating) {
        await repo.create(
          name: name,
          description: _about.text,
          permissions: perms,
        );
      } else {
        await repo.update(
          widget.role!.id,
          name: name,
          description: _about.text,
          permissions: perms,
        );
      }
      if (mounted) Navigator.pop(context, true);
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = e.isTransport
            ? 'No signal. Nothing was saved.'
            : (e.rawCode == 'ROLE_ID_TAKEN'
                  ? 'There is already a role with that name.'
                  : e.message);
      });
    }
  }

  Future<void> _delete() async {
    final r = widget.role!;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete ${r.name}?'),
        content: const Text('Nobody has it, so nobody loses access.'),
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
      await ref.read(rolesRepositoryProvider).delete(r.id);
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
    final role = widget.role;
    final editable =
        canEditRoles(ref.watch(accessProvider)) && !(role?.locked ?? false);

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        title: Text(_creating ? 'New role' : role!.name),
        actions: [
          if (editable && role != null && !role.isSystem && role.assigned == 0)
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
                  child: _saving
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Text(_creating ? 'Make the role' : 'Save'),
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
          if (role != null && role.locked)
            Padding(
              padding: const EdgeInsets.only(bottom: Space.s3),
              child: Text(
                role.everything
                    ? 'This role can do everything. It is not changed from the phone, so nobody is locked out by mistake.'
                    : 'This role is not changed from the phone.',
                style: t.body.copyWith(color: c.textMuted),
              ),
            ),
          if (role != null && role.isSystem && editable)
            Padding(
              padding: const EdgeInsets.only(bottom: Space.s3),
              child: Text(
                'A built-in role. Saving makes the company its own copy; '
                'the ${role.assigned} ${role.assigned == 1 ? 'person' : 'people'} '
                'with it get the change.',
                style: t.caption.copyWith(color: c.warning),
              ),
            ),
          TextField(
            controller: _name,
            enabled: editable && !_saving,
            textCapitalization: TextCapitalization.words,
            decoration: const InputDecoration(
              labelText: 'Name',
              hintText: 'Site supervisor',
            ),
          ),
          const SizedBox(height: Space.s3),
          TextField(
            controller: _about,
            enabled: editable && !_saving,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              labelText: 'What it is for (optional)',
            ),
          ),
          if (_creating && widget.startFrom.isNotEmpty) ...[
            const SizedBox(height: Space.s3),
            DropdownButtonFormField<String>(
              decoration: const InputDecoration(labelText: 'Start from'),
              items: [
                for (final r in widget.startFrom)
                  if (!r.everything)
                    DropdownMenuItem(value: r.id, child: Text(r.name)),
              ],
              onChanged: (id) => setState(() {
                final src = widget.startFrom.firstWhere((r) => r.id == id);
                _grid = _copy(src.permissions);
              }),
            ),
          ],
          const SizedBox(height: Space.s4),
          if (role?.everything ?? false)
            Text(
              'Everything, everywhere.',
              style: t.bodyStrong.copyWith(color: c.text),
            )
          else
            for (final (res, label) in roleResources) ...[
              Text(label, style: t.bodyStrong.copyWith(color: c.text)),
              Wrap(
                spacing: Space.s1,
                children: [
                  for (final (act, actLabel) in roleActions)
                    FilterChip(
                      key: ValueKey('perm-$res-$act'),
                      label: Text(actLabel),
                      selected: _on(res, act),
                      onSelected: editable && !_saving
                          ? (v) => _toggle(res, act, v)
                          : null,
                    ),
                ],
              ),
              const SizedBox(height: Space.s3),
            ],
          if (_error case final e?)
            Text(e, style: t.body.copyWith(color: c.danger)),
        ],
      ),
    );
  }
}
