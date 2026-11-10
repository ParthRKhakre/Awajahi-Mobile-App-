import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/error/api_error.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../auth_controller.dart';
import '../last_login.dart';
import '../mobile_number.dart';

/// Boards 06 and 07 (step one).
class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

enum _Mode { password, otp }

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _phone = TextEditingController();

  _Mode _mode = _Mode.password;
  bool _obscure = true;
  bool _busy = false;
  ApiError? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_restoreLastLogin());
  }

  /// Mobile sheet #29. Fill in whoever last logged in on this phone, unless
  /// the person has already started typing.
  Future<void> _restoreLastLogin() async {
    final last = await LastLogin.read();
    if (!mounted) return;
    setState(() {
      if (_email.text.isEmpty && last.identifier != null) {
        _email.text = last.identifier!;
      }
      if (_phone.text.isEmpty && last.phone != null) {
        _phone.text = const IndianMobileFormatter()
            .formatEditUpdate(
              TextEditingValue.empty,
              TextEditingValue(text: last.phone!),
            )
            .text;
      }
      if (last.usedOtp && _email.text.isEmpty) _mode = _Mode.otp;
    });
  }

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _phone.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } on ApiError catch (e) {
      if (mounted) setState(() => _error = e);
    } catch (e) {
      if (mounted) {
        setState(() => _error = ApiError.from(e));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _submitPassword() {
    if (_email.text.trim().isEmpty || _password.text.isEmpty) return;
    final typed = _email.text.trim();
    _run(() async {
      await ref
          .read(authControllerProvider.notifier)
          .loginWithPassword(loginIdentifier(_email.text), _password.text);
      // Hand the pair to Android's password manager, which offers to save
      // it; and keep the identifier for next time.
      TextInput.finishAutofillContext();
      unawaited(LastLogin.rememberPassword(typed));
    });
  }

  void _submitPhone() {
    final digits = indianMobileDigits(_phone.text);
    if (digits.length != 10) {
      setState(
        () => _error = ApiError(
          code: ApiErrorCode.unknown,
          message: 'Enter a 10-digit mobile number.',
        ),
      );
      return;
    }
    final e164 = '+91$digits';
    _run(() async {
      final session = await ref
          .read(authControllerProvider.notifier)
          .sendOtp(e164);
      if (!mounted) return;
      context.push('/otp', extra: (phone: e164, sessionId: session.sessionId));
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;

    // A one-off notice from the state machine — "Your session expired".
    final authState = ref.watch(authControllerProvider);
    final notice = authState is AuthSignedOut ? authState.notice : null;

    // On a 360x800 screen the keyboard takes roughly half the height. With an
    // error banner as well, the logo and the 40dp header are what push the
    // focused field under the action bar — so they collapse while typing and
    // come back when the keyboard closes.
    final keyboardUp = MediaQuery.viewInsetsOf(context).bottom > 0;

    return Scaffold(
      backgroundColor: c.bg,
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(
                  Space.gutter,
                  keyboardUp ? Space.s4 : 40,
                  Space.gutter,
                  Space.s6,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (!keyboardUp) ...[
                      _Mark(),
                      const SizedBox(height: Space.s8 - 4),
                    ],
                    Text(
                      'Welcome back',
                      style: t.titleL.copyWith(color: c.text),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      _mode == _Mode.password
                          ? 'Log in to your Awajahi account'
                          : "We'll text you a 6-digit code",
                      style: t.body.copyWith(color: c.textMuted),
                    ),
                    const SizedBox(height: Space.s6 - 2),
                    _Segmented(
                      value: _mode,
                      onChanged: (m) => setState(() {
                        _mode = m;
                        _error = null;
                      }),
                    ),
                    const SizedBox(height: Space.s6 - 2),
                    if (_error != null) ...[
                      _Banner(error: _error!),
                      const SizedBox(height: Space.s4 + 2),
                    ] else if (notice != null) ...[
                      _Notice(text: notice),
                      const SizedBox(height: Space.s4 + 2),
                    ],
                    if (_mode == _Mode.password)
                      ..._passwordFields(c, t)
                    else
                      ..._phoneFields(c, t),
                  ],
                ),
              ),
            ),
            // The bar carries the page ground and a hairline. Without it the
            // scroll content runs underneath and a focused field's border is
            // clipped mid-stroke, which reads as a rendering bug rather than
            // as content continuing below.
            Container(
              decoration: BoxDecoration(
                color: c.bg,
                border: Border(top: BorderSide(color: c.border)),
              ),
              padding: const EdgeInsets.fromLTRB(
                Space.gutter,
                Space.s3,
                Space.gutter,
                Space.s3,
              ),
              child: Column(
                children: [
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton(
                      onPressed: _busy
                          ? null
                          : (_mode == _Mode.password
                                ? _submitPassword
                                : _submitPhone),
                      child: _busy
                          ? SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.2,
                                color: c.onPrimary,
                              ),
                            )
                          : Text(
                              _mode == _Mode.password ? 'Log in' : 'Send code',
                            ),
                    ),
                  ),
                  if (!keyboardUp) ...[
                    const SizedBox(height: 10),
                    // F-145. An invitation email carries a temporary
                    // password, not a link: logging in with it is how an
                    // invitation is accepted, and the app then asks for a
                    // password of their own.
                    Text(
                      'Invited by your company? Log in with the email and '
                      'temporary password in the invitation.',
                      textAlign: TextAlign.center,
                      style: t.caption.copyWith(color: c.textMuted),
                    ),
                    TextButton(
                      onPressed: _busy ? null : () => context.go('/register'),
                      child: const Text('New to Awajahi? Create an account'),
                    ),
                    Text(
                      'Trouble logging in? Call 1800 419 2020',
                      style: t.caption.copyWith(color: c.textDim).tnum,
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _passwordFields(AppColors c, AppText t) => [
    AutofillGroup(
      child: Column(
        children: [
          TextField(
            controller: _email,
            autofillHints: const [AutofillHints.username, AutofillHints.email],
            keyboardType: TextInputType.emailAddress,
            autocorrect: false,
            textInputAction: TextInputAction.next,
            // An email or a mobile number, as the web takes since 17 Oct 2026.
            decoration: const InputDecoration(
              labelText: 'Email or mobile number',
              prefixIcon: Icon(Icons.person_outline, size: 20),
            ),
          ),
          const SizedBox(height: Space.s4),
          TextField(
            controller: _password,
            autofillHints: const [AutofillHints.password],
            obscureText: _obscure,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _submitPassword(),
            decoration: InputDecoration(
              labelText: 'Password',
              prefixIcon: const Icon(Icons.lock_outline, size: 20),
              suffixIcon: IconButton(
                icon: Icon(
                  _obscure
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                  size: 20,
                ),
                onPressed: () => setState(() => _obscure = !_obscure),
                tooltip: _obscure ? 'Show password' : 'Hide password',
              ),
            ),
          ),
        ],
      ),
    ),
    const SizedBox(height: Space.s3),
    Align(
      alignment: Alignment.centerRight,
      child: TextButton(
        onPressed: _busy ? null : _forgot,
        child: const Text('Forgot password?'),
      ),
    ),
  ];

  List<Widget> _phoneFields(AppColors c, AppText t) => [
    TextField(
      controller: _phone,
      autofillHints: const [AutofillHints.telephoneNumberNational],
      keyboardType: TextInputType.phone,
      textInputAction: TextInputAction.done,
      onSubmitted: (_) => _submitPhone(),
      inputFormatters: const [IndianMobileFormatter()],
      style: t.body.copyWith(color: c.text).tnum,
      decoration: InputDecoration(
        labelText: 'Mobile number',
        prefixIcon: Padding(
          padding: const EdgeInsets.fromLTRB(14, 14, 8, 14),
          child: Text('+91', style: t.body.copyWith(color: c.textMuted).tnum),
        ),
        prefixIconConstraints: const BoxConstraints(minWidth: 0, minHeight: 0),
        helperText: 'Standard SMS rates apply',
      ),
    ),
  ];

  Future<void> _forgot() async {
    final email = _email.text.trim();
    if (email.isEmpty) {
      setState(
        () => _error = ApiError(
          code: ApiErrorCode.unknown,
          message: 'Enter your email first, then tap Forgot password.',
        ),
      );
      return;
    }
    // /auth/forgot-password looks the account up by email only, and a reset
    // link sent "to" a phone number would say it was on its way and never
    // arrive.
    if (!email.contains('@')) {
      setState(
        () => _error = ApiError(
          code: ApiErrorCode.unknown,
          message:
              'Reset links go by email. Type your email, or log in with a '
              'code sent to your mobile instead.',
        ),
      );
      return;
    }
    await _run(() async {
      await ref.read(authRepositoryProvider).forgotPassword(email);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'If $email has an account, a reset link is on its way.',
          ),
        ),
      );
    });
  }
}

class _Mark extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          color: c.primary,
          borderRadius: BorderRadius.circular(13),
        ),
        alignment: Alignment.center,
        child: Text(
          'A',
          style: context.text.titleL.copyWith(color: c.onPrimary, fontSize: 24),
        ),
      ),
    );
  }
}

class _Segmented extends StatelessWidget {
  const _Segmented({required this.value, required this.onChanged});

  final _Mode value;
  final ValueChanged<_Mode> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    Widget seg(_Mode m, String label) {
      final on = m == value;
      return Expanded(
        child: GestureDetector(
          onTap: () => onChanged(m),
          behavior: HitTestBehavior.opaque,
          child: Container(
            height: 38,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: on
                  ? (c.isLight ? c.surface1 : c.surface3)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              label,
              style: t.label.copyWith(
                color: on ? c.text : c.textMuted,
                fontWeight: FontWeight.w600,
                fontSize: 14,
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: c.surface2,
        borderRadius: Radii.controlBorder,
      ),
      child: Row(
        children: [seg(_Mode.password, 'Password'), seg(_Mode.otp, 'OTP')],
      ),
    );
  }
}

/// Names the consequence, not the mechanism. `ACCOUNT_LOCKED` carries the
/// unlock time in the server's own message, so it is shown verbatim.
class _Banner extends StatelessWidget {
  const _Banner({required this.error});

  final ApiError error;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;

    // Offline is not an error. A wrong password is the user's problem and
    // earns red; a dead zone is not their fault and must not look identical
    // to one — otherwise the strongest signal in the palette stops meaning
    // anything. Same rule as the staleness chip everywhere else.
    final transport = error.isTransport;
    final colour = transport ? c.textMuted : c.danger;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      decoration: BoxDecoration(
        color: transport
            ? c.textMuted.withValues(alpha: 0.12)
            : c.tint(c.danger),
        border: Border.all(
          color: transport ? c.border : c.danger.withValues(alpha: 0.30),
        ),
        borderRadius: Radii.controlBorder,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            transport ? Icons.wifi_off : Icons.warning_amber_rounded,
            size: 18,
            color: colour,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              transport
                  ? '${error.message} Check your signal and try again.'
                  : error.message,
              style: context.text.label.copyWith(color: colour, height: 1.5),
            ),
          ),
        ],
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      decoration: BoxDecoration(
        color: c.surface1,
        border: Border.all(color: c.border),
        borderRadius: Radii.controlBorder,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline, size: 18, color: c.textMuted),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: context.text.label.copyWith(
                color: c.textMuted,
                height: 1.5,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
