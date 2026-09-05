import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/error/api_error.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../auth_controller.dart';

/// Board 08 — the only truly modal screen in the app.
///
/// It exists because `must_change_password: true` in the JWT makes every
/// `authorise()`-gated route return 403 PASSWORD_CHANGE_REQUIRED. Only
/// `/auth/me`, `/auth/switch-tenant` and `/auth/change-password` still work,
/// so without this step the user lands on a Home screen where every card
/// errors.
///
/// No back arrow, no tab bar. And the copy says up front that this signs you
/// out everywhere, because `POST /auth/change-password` revokes every refresh
/// token including this client's — the re-login is not a surprise, it is the
/// documented behaviour.
class ForcePasswordScreen extends ConsumerStatefulWidget {
  const ForcePasswordScreen({super.key});

  @override
  ConsumerState<ForcePasswordScreen> createState() =>
      _ForcePasswordScreenState();
}

class _ForcePasswordScreenState extends ConsumerState<ForcePasswordScreen> {
  final _current = TextEditingController();
  final _next = TextEditingController();

  bool _busy = false;
  ApiError? _error;

  @override
  void initState() {
    super.initState();
    _next.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _current.dispose();
    _next.dispose();
    super.dispose();
  }

  bool get _longEnough => _next.text.length >= 8;
  bool get _hasNumber => RegExp(r'\d').hasMatch(_next.text);
  bool get _hasLetter => RegExp(r'[A-Za-z]').hasMatch(_next.text);
  bool get _valid =>
      _longEnough && _hasNumber && _hasLetter && _current.text.isNotEmpty;

  Future<void> _submit() async {
    if (!_valid || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(authControllerProvider.notifier)
          .changePassword(
            currentPassword: _current.text,
            newPassword: _next.text,
          );
      // On success the controller drops us to AuthSignedOut and the router
      // takes us back to login. Nothing more to do here.
    } on ApiError catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;

    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor: c.bg,
        body: SafeArea(
          child: Column(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(
                    Space.gutter,
                    36,
                    Space.gutter,
                    Space.s4,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Align(
                        alignment: Alignment.centerLeft,
                        child: Container(
                          width: 52,
                          height: 52,
                          decoration: BoxDecoration(
                            color: c.tint(c.warning),
                            borderRadius: BorderRadius.circular(15),
                          ),
                          child: Icon(
                            Icons.lock_outline,
                            size: 24,
                            color: c.warning,
                          ),
                        ),
                      ),
                      const SizedBox(height: Space.s6 - 2),
                      Text(
                        'Set your own password',
                        style: t.titleL.copyWith(color: c.text),
                      ),
                      const SizedBox(height: Space.s2),
                      Text(
                        'Your account is still on the temporary password your '
                        'administrator created. You have to replace it before '
                        'you can use the app.',
                        style: t.body.copyWith(
                          color: c.textMuted,
                          height: 1.55,
                        ),
                      ),
                      const SizedBox(height: 14),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 11,
                        ),
                        decoration: BoxDecoration(
                          color: c.surface1,
                          border: Border.all(color: c.border),
                          borderRadius: Radii.controlBorder,
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              Icons.info_outline,
                              size: 18,
                              color: c.textDim,
                            ),
                            const SizedBox(width: 9),
                            Expanded(
                              child: Text(
                                'Changing it signs you out everywhere, '
                                'including here. You\'ll log in once more with '
                                'the new password.',
                                style: t.caption.copyWith(
                                  color: c.textMuted,
                                  height: 1.5,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: Space.s6 - 2),
                      if (_error != null) ...[
                        Text(
                          _error!.message,
                          style: t.label.copyWith(color: c.danger),
                        ),
                        const SizedBox(height: Space.s3),
                      ],
                      TextField(
                        controller: _current,
                        obscureText: true,
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(
                          labelText: 'Temporary password',
                        ),
                      ),
                      const SizedBox(height: Space.s4 - 1),
                      TextField(
                        controller: _next,
                        obscureText: true,
                        decoration: const InputDecoration(
                          labelText: 'New password',
                        ),
                      ),
                      const SizedBox(height: 14),
                      _Rule(ok: _longEnough, text: 'At least 8 characters'),
                      _Rule(ok: _hasNumber, text: 'One number'),
                      _Rule(
                        ok: _hasLetter,
                        text: "One letter that isn't a number",
                      ),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  Space.gutter,
                  0,
                  Space.gutter,
                  Space.s3,
                ),
                child: Column(
                  children: [
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        onPressed: _valid && !_busy ? _submit : null,
                        child: _busy
                            ? SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.2,
                                  color: c.onPrimary,
                                ),
                              )
                            : const Text('Set password and continue'),
                      ),
                    ),
                    TextButton(
                      onPressed: _busy
                          ? null
                          : () => ref
                                .read(authControllerProvider.notifier)
                                .logout(),
                      child: Text(
                        'Log out instead',
                        style: t.label.copyWith(color: c.textMuted),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Rule extends StatelessWidget {
  const _Rule({required this.ok, required this.text});

  final bool ok;
  final String text;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          Icon(
            ok ? Icons.check : Icons.close,
            size: 14,
            color: ok ? c.success : c.textDim,
          ),
          const SizedBox(width: Space.s2),
          Text(
            text,
            style: context.text.caption.copyWith(
              color: ok ? c.textMuted : c.textDim,
            ),
          ),
        ],
      ),
    );
  }
}
