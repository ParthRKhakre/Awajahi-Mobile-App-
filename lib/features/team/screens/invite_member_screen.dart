import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/error/api_error.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../../../ui/widgets/states.dart';
import '../../contacts/contacts_controller.dart';
import '../../contacts/models/contact.dart';
import '../models/role_option.dart';
import '../team_controller.dart';

/// Inviting somebody into this company.
///
/// The server's rules, mirrored here so a mistake is caught before the round
/// trip rather than as a 400 with a code in it:
///
/// - phone is required (`PHONE_REQUIRED`)
/// - email is required, because that is where the temporary password is sent
///   (`EMAIL_REQUIRED`) — this is not an optional contact field
/// - `owner` cannot be assigned by invitation (`INVALID_ROLE`)
/// - a `driver` or `supplier` membership will not save without a
///   `linked_entity_id`, and that one is enforced in the model rather than the
///   service, so the invitation row is written before it fails
class InviteMemberScreen extends ConsumerStatefulWidget {
  const InviteMemberScreen({super.key});

  @override
  ConsumerState<InviteMemberScreen> createState() => _InviteMemberScreenState();
}

class _InviteMemberScreenState extends ConsumerState<InviteMemberScreen> {
  final _name = TextEditingController();
  final _phone = TextEditingController();
  final _email = TextEditingController();

  RoleOption? _role;
  Contact? _entity;

  bool _sending = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _email.dispose();
    super.dispose();
  }

  /// Which contact list backs the entity picker for the chosen role.
  ContactKind? get _entityKind => switch (_role?.roleId) {
    'driver' => ContactKind.drivers,
    'supplier' => ContactKind.suppliers,
    _ => null,
  };

  String? get _blocker {
    if (_phone.text.trim().isEmpty) return 'A phone number is needed.';
    if (_email.text.trim().isEmpty) {
      return 'An email is needed — the temporary password is sent there.';
    }
    if (!_email.text.contains('@')) return 'That email does not look right.';
    if (_role == null) return 'Pick a role.';
    if (_role!.needsEntityLink && _entity == null) {
      return 'Pick which ${_role!.name.toLowerCase()} this is.';
    }
    return null;
  }

  Future<void> _send() async {
    final blocker = _blocker;
    if (blocker != null) {
      setState(() => _error = blocker);
      return;
    }

    setState(() {
      _sending = true;
      _error = null;
    });

    try {
      final existing = await ref
          .read(teamRepositoryProvider)
          .invite(
            phone: _phone.text,
            email: _email.text,
            roleName: _role!.roleId,
            name: _name.text,
            linkedEntityId: _entity?.id,
          );
      if (!mounted) return;
      // The list is the confirmation: the new row is on it.
      ref.read(teamProvider.notifier).refresh();
      final messenger = ScaffoldMessenger.of(context);
      context.pop();
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            invitedMessage(
              _name.text.trim().isEmpty
                  ? _phone.text.trim()
                  : _name.text.trim(),
              existingAccount: existing,
            ),
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = ApiError.from(e).message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final roles = ref.watch(rolesProvider);

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.close),
          onPressed: () => context.pop(),
        ),
        title: const Text('Invite someone'),
      ),
      body: roles.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, _) => Center(
          child: Padding(
            padding: const EdgeInsets.all(Space.s6),
            child: ErrorState(
              message: "Couldn't load the roles",
              onRetry: () => ref.invalidate(rolesProvider),
            ),
          ),
        ),
        data: (all) {
          // Owner is filtered out rather than shown and refused. The server
          // rejects it outright, and a role you can tap but never use is a
          // worse answer than one that is not offered.
          final options = all.where((r) => !r.isOwner).toList();

          return ListView(
            padding: const EdgeInsets.fromLTRB(
              Space.gutter,
              Space.s4,
              Space.gutter,
              Space.s8,
            ),
            children: [
              _Field(
                label: 'Name',
                optional: true,
                child: TextField(
                  controller: _name,
                  textCapitalization: TextCapitalization.words,
                  decoration: const InputDecoration(hintText: 'Ravi Kumar'),
                ),
              ),
              _Field(
                label: 'Phone',
                child: TextField(
                  controller: _phone,
                  keyboardType: TextInputType.phone,
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp(r'[0-9+ ]')),
                  ],
                  decoration: const InputDecoration(hintText: '98765 43210'),
                ),
              ),
              _Field(
                label: 'Email',
                hint: 'Their temporary password is sent here.',
                child: TextField(
                  controller: _email,
                  keyboardType: TextInputType.emailAddress,
                  autocorrect: false,
                  decoration: const InputDecoration(
                    hintText: 'name@company.in',
                  ),
                ),
              ),
              const SizedBox(height: Space.s2),
              Text('Role', style: t.label.copyWith(color: c.textMuted)),
              const SizedBox(height: Space.s2),
              for (final r in options) ...[
                _RoleTile(
                  role: r,
                  selected: _role?.roleId == r.roleId,
                  onTap: () => setState(() {
                    _role = r;
                    _entity = null;
                    _error = null;
                  }),
                ),
                const SizedBox(height: Space.s2),
              ],
              if (_entityKind != null) ...[
                const SizedBox(height: Space.s3),
                _EntityPicker(
                  kind: _entityKind!,
                  selected: _entity,
                  onPick: (x) => setState(() {
                    _entity = x;
                    _error = null;
                  }),
                ),
              ],
              if (_error != null) ...[
                const SizedBox(height: Space.s4),
                Text(_error!, style: t.body.copyWith(color: c.danger)),
              ],
              const SizedBox(height: Space.s5),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: _sending ? null : _send,
                  child: Text(_sending ? 'Sending…' : 'Send invitation'),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _Field extends StatelessWidget {
  const _Field({
    required this.label,
    required this.child,
    this.hint,
    this.optional = false,
  });

  final String label;
  final Widget child;
  final String? hint;
  final bool optional;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.s4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(label, style: t.label.copyWith(color: c.textMuted)),
              if (optional) ...[
                const SizedBox(width: 6),
                Text('optional', style: t.caption.copyWith(color: c.textDim)),
              ],
            ],
          ),
          const SizedBox(height: Space.s2),
          child,
          if (hint != null) ...[
            const SizedBox(height: 4),
            Text(hint!, style: t.caption.copyWith(color: c.textDim)),
          ],
        ],
      ),
    );
  }
}

class _RoleTile extends StatelessWidget {
  const _RoleTile({
    required this.role,
    required this.selected,
    required this.onTap,
  });

  final RoleOption role;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;

    return InkWell(
      onTap: onTap,
      borderRadius: Radii.cardBorder,
      child: Container(
        padding: const EdgeInsets.all(Space.s3 + 2),
        decoration: BoxDecoration(
          color: selected ? c.tint(c.primary) : c.card,
          borderRadius: Radii.cardBorder,
          border: Border.all(color: selected ? c.primary : c.border),
        ),
        child: Row(
          children: [
            Icon(
              selected
                  ? Icons.radio_button_checked
                  : Icons.radio_button_unchecked,
              size: 18,
              color: selected ? c.primary : c.textDim,
            ),
            const SizedBox(width: Space.s3),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          role.name,
                          style: t.bodyStrong.copyWith(color: c.text),
                        ),
                      ),
                      if (!role.isSystem) ...[
                        const SizedBox(width: Space.s2),
                        Text(
                          'custom',
                          style: t.caption.copyWith(color: c.secondary),
                        ),
                      ],
                    ],
                  ),
                  if (role.description != null &&
                      role.description!.trim().isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      role.description!,
                      style: t.caption.copyWith(color: c.textMuted),
                    ),
                  ],
                ],
              ),
            ),
            if (role.assignedCount > 0)
              Text(
                '${role.assignedCount}',
                style: t.caption.copyWith(color: c.textDim).tnum,
              ),
          ],
        ),
      ),
    );
  }
}

/// Which driver or supplier record the invitee *is*.
///
/// Not a nicety. `models/User.js` refuses to save a driver or supplier
/// membership without a `linked_entity_id`, and it throws after the invitation
/// row has been written — so leaving this out produces a half-made invitation
/// and an opaque error.
class _EntityPicker extends ConsumerWidget {
  const _EntityPicker({
    required this.kind,
    required this.selected,
    required this.onPick,
  });

  final ContactKind kind;
  final Contact? selected;
  final ValueChanged<Contact> onPick;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.colors;
    final t = context.text;
    final state = ref.watch(contactsProvider(kind));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Which ${kind.one}', style: t.label.copyWith(color: c.textMuted)),
        const SizedBox(height: 4),
        Text(
          'This login is tied to one record, and the server will not create it '
          'without one.',
          style: t.caption.copyWith(color: c.textDim),
        ),
        const SizedBox(height: Space.s2),
        if (state.loading && state.rows.isEmpty)
          const SkeletonBox(width: double.infinity, height: 48, radius: 10)
        else if (state.rows.isEmpty)
          Text(
            'No ${kind.label.toLowerCase()} on record yet. Add one first, or '
            'invite from the web.',
            style: t.body.copyWith(color: c.textMuted),
          )
        else
          Wrap(
            spacing: Space.s2,
            runSpacing: Space.s2,
            children: [
              for (final x in state.rows)
                ChoiceChip(
                  label: Text(x.name),
                  selected: selected?.id == x.id,
                  onSelected: (_) => onPick(x),
                ),
            ],
          ),
      ],
    );
  }
}
