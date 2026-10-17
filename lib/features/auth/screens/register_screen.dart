import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/error/api_error.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../auth_controller.dart';
import '../mobile_number.dart';

/// The server's rules for a new account (authSchemas.js, config/security.js),
/// checked here so a mistake shows under its field instead of as a 400.
abstract final class RegisterRules {
  static const minPassword = 10;

  static String? name(String v) =>
      v.trim().length < 2 ? 'At least 2 letters' : null;

  static String? email(String v) =>
      RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(v.trim())
      ? null
      : 'Not a valid email address';

  static String? phone(String v) =>
      indianMobileDigits(v).length == 10 ? null : 'A 10-digit mobile number';

  /// Ten or more, a capital and a digit. The server also refuses passwords
  /// found in known breaches; that one can only be said after it answers.
  static String? password(String v) {
    if (v.length < minPassword) return 'At least $minPassword characters';
    if (!RegExp('[A-Z]').hasMatch(v)) return 'Needs a capital letter';
    if (!RegExp('[0-9]').hasMatch(v)) return 'Needs a number';
    return null;
  }
}

/// F-145 — a new transporter signs up from the phone: their name, the
/// company's, an email and a mobile number, and a password. The server
/// makes the account and the company and logs straight in; the auth state
/// moves and the router takes the new owner to Home.
///
/// Invited staff do not come here. Their invitation email carries a
/// temporary password, and logging in with it leads to setting their own.
class RegisterScreen extends ConsumerStatefulWidget {
  const RegisterScreen({super.key});

  @override
  ConsumerState<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends ConsumerState<RegisterScreen> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _company = TextEditingController();
  final _email = TextEditingController();
  final _phone = TextEditingController();
  final _password = TextEditingController();
  bool _obscure = true;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    for (final c in [_name, _company, _email, _phone, _password]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    if (!(_form.currentState?.validate() ?? false)) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(authControllerProvider.notifier)
          .register(
            name: _name.text,
            companyName: _company.text,
            email: _email.text,
            phone: '+91${indianMobileDigits(_phone.text)}',
            password: _password.text,
          );
      // Signed in: the router's redirect leaves this screen by itself.
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = switch (e.rawCode) {
          'ACCOUNT_EXISTS' =>
            'There is already an account with this mobile number or email. '
                'Log in instead, or use Forgot password.',
          _ when e.isTransport => "Couldn't reach the server. Try again.",
          _ => e.message,
        };
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;

    Widget field(
      TextEditingController ctl,
      String label, {
      String? Function(String)? check,
      TextInputType? keyboard,
      TextCapitalization caps = TextCapitalization.none,
      String? hint,
      Widget? prefix,
    }) => Padding(
      padding: const EdgeInsets.only(bottom: Space.s3),
      child: TextFormField(
        controller: ctl,
        enabled: !_busy,
        keyboardType: keyboard,
        textCapitalization: caps,
        autocorrect: false,
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
          prefixIcon: prefix,
        ),
        validator: (v) => check?.call(v ?? ''),
      ),
    );

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back),
          onPressed: _busy ? null : () => context.go('/login'),
        ),
        title: const Text('Create an account'),
      ),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(
            Space.gutter,
            Space.s3,
            Space.gutter,
            Space.s8,
          ),
          children: [
            Text(
              'For a transporter starting on Awajahi. Joining a company that '
              'already uses it? Ask the owner to invite you, then log in with '
              'the email and temporary password they send.',
              style: t.body.copyWith(color: c.textMuted, height: 1.4),
            ),
            const SizedBox(height: Space.s4),
            field(
              _name,
              'Your name',
              check: RegisterRules.name,
              caps: TextCapitalization.words,
            ),
            field(
              _company,
              'Company name',
              check: RegisterRules.name,
              caps: TextCapitalization.words,
              hint: 'As customers know it',
            ),
            field(
              _email,
              'Email',
              check: RegisterRules.email,
              keyboard: TextInputType.emailAddress,
            ),
            Padding(
              padding: const EdgeInsets.only(bottom: Space.s3),
              child: TextFormField(
                controller: _phone,
                enabled: !_busy,
                keyboardType: TextInputType.phone,
                inputFormatters: const [IndianMobileFormatter()],
                decoration: InputDecoration(
                  labelText: 'Mobile number',
                  prefixIcon: Padding(
                    padding: const EdgeInsets.fromLTRB(14, 14, 8, 14),
                    child: Text(
                      '+91',
                      style: t.body.copyWith(color: c.textMuted).tnum,
                    ),
                  ),
                  prefixIconConstraints: const BoxConstraints(
                    minWidth: 0,
                    minHeight: 0,
                  ),
                ),
                validator: (v) => RegisterRules.phone(v ?? ''),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(bottom: Space.s3),
              child: TextFormField(
                controller: _password,
                enabled: !_busy,
                obscureText: _obscure,
                decoration: InputDecoration(
                  labelText: 'Password',
                  helperText:
                      'At least ${RegisterRules.minPassword} characters, '
                      'with a capital letter and a number',
                  suffixIcon: IconButton(
                    tooltip: _obscure ? 'Show password' : 'Hide password',
                    icon: Icon(
                      _obscure
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                      size: 20,
                    ),
                    onPressed: () => setState(() => _obscure = !_obscure),
                  ),
                ),
                validator: (v) => RegisterRules.password(v ?? ''),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: Space.s2),
              Text(_error!, style: t.body.copyWith(color: c.danger)),
            ],
            const SizedBox(height: Space.s4),
            FilledButton(
              onPressed: _busy ? null : _submit,
              child: _busy
                  ? SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.2,
                        color: c.onPrimary,
                      ),
                    )
                  : const Text('Create account'),
            ),
          ],
        ),
      ),
    );
  }
}
