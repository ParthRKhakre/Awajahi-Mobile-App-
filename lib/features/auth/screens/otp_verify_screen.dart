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

typedef OtpArgs = ({String phone, String sessionId});

/// Board 07, step two.
///
/// **Anti-enumeration:** the backend hands an unregistered phone a synthetic
/// `syn-` session that always fails verification. This screen must treat that
/// identically to a wrong code — same copy, same attempt counter, same
/// timing — or it becomes a way to test whether a number is registered.
/// That is why there is no "this number isn't registered" branch anywhere here.
class OtpVerifyScreen extends ConsumerStatefulWidget {
  const OtpVerifyScreen({super.key, required this.args});

  final OtpArgs args;

  @override
  ConsumerState<OtpVerifyScreen> createState() => _OtpVerifyScreenState();
}

class _OtpVerifyScreenState extends ConsumerState<OtpVerifyScreen> {
  final _code = TextEditingController();
  final _focus = FocusNode();

  String _sessionId = '';
  bool _busy = false;
  ApiError? _error;

  /// Server cooldown is 60s.
  int _resendIn = 60;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _sessionId = widget.args.sessionId;
    _startCountdown();
    WidgetsBinding.instance.addPostFrameCallback((_) => _focus.requestFocus());
  }

  @override
  void dispose() {
    _timer?.cancel();
    _code.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _startCountdown() {
    _timer?.cancel();
    setState(() => _resendIn = 60);
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return t.cancel();
      setState(() => _resendIn--);
      if (_resendIn <= 0) t.cancel();
    });
  }

  Future<void> _verify() async {
    if (_code.text.length != 6 || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref
          .read(authControllerProvider.notifier)
          .verifyOtp(
            phoneE164: widget.args.phone,
            sessionId: _sessionId,
            otp: _code.text,
          );
      final digits = widget.args.phone.replaceAll(RegExp(r'\D'), '');
      unawaited(
        LastLogin.rememberOtp(
          digits.length > 10 ? digits.substring(digits.length - 10) : digits,
        ),
      );
    } on ApiError catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e;
        _code.clear();
      });
      _focus.requestFocus();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _resend() async {
    if (_resendIn > 0) return;
    setState(() => _error = null);
    try {
      final s = await ref
          .read(authControllerProvider.notifier)
          .sendOtp(widget.args.phone);
      if (!mounted) return;
      setState(() => _sessionId = s.sessionId);
      _startCountdown();
    } on ApiError catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  String get _prettyPhone {
    final d = widget.args.phone.replaceAll(RegExp(r'\D'), '');
    if (d.length < 10) return widget.args.phone;
    final last10 = d.substring(d.length - 10);
    return '+91 ${last10.substring(0, 5)} ${last10.substring(5)}';
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back),
          onPressed: () => context.pop(),
        ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: Space.gutter),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Enter the code',
                      style: t.titleL.copyWith(color: c.text),
                    ),
                    const SizedBox(height: 6),
                    Text.rich(
                      TextSpan(
                        style: t.body.copyWith(color: c.textMuted),
                        children: [
                          const TextSpan(text: 'Sent to '),
                          TextSpan(
                            text: _prettyPhone,
                            style: t.body.copyWith(color: c.text).tnum,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: Space.s8 - 4),
                    _Boxes(
                      controller: _code,
                      focusNode: _focus,
                      hasError: _error != null,
                      onChanged: (v) {
                        setState(() {});
                        if (v.length == 6) _verify();
                      },
                    ),
                    if (_error != null) ...[
                      const SizedBox(height: Space.s3),
                      Text(
                        _error!.message,
                        style: t.label.copyWith(color: c.danger),
                      ),
                    ],
                    const SizedBox(height: Space.s4 + 2),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          _resendIn > 0
                              ? 'Resend in 0:${_resendIn.toString().padLeft(2, '0')}'
                              : 'Didn\'t get it?',
                          style: t.label.copyWith(color: c.textDim).tnum,
                        ),
                        if (_resendIn <= 0)
                          TextButton(
                            onPressed: _resend,
                            child: const Text('Resend code'),
                          )
                        else
                          GestureDetector(
                            onTap: () => context.pop(),
                            child: Text(
                              'Change number',
                              style: t.label.copyWith(
                                color: c.primary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: Space.s6 + 2),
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
                        children: [
                          Icon(Icons.schedule, size: 18, color: c.textDim),
                          const SizedBox(width: 9),
                          Expanded(
                            child: Text(
                              'The code expires in 5 minutes. You have 5 tries.',
                              style: t.caption.copyWith(
                                color: c.textMuted,
                                height: 1.5,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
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
              child: SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: _code.text.length == 6 && !_busy ? _verify : null,
                  child: _busy
                      ? SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.2,
                            color: c.onPrimary,
                          ),
                        )
                      : const Text('Verify and continue'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Six boxes driven by one invisible field — so paste, autofill and the
/// system SMS suggestion all keep working.
class _Boxes extends StatelessWidget {
  const _Boxes({
    required this.controller,
    required this.focusNode,
    required this.onChanged,
    required this.hasError,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final ValueChanged<String> onChanged;
  final bool hasError;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final value = controller.text;

    return Stack(
      children: [
        Row(
          children: List.generate(6, (i) {
            final filled = i < value.length;
            final isNext = i == value.length && focusNode.hasFocus;
            return Expanded(
              child: Padding(
                padding: EdgeInsets.only(right: i == 5 ? 0 : Space.s2),
                child: Container(
                  height: 56,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: c.surface1,
                    borderRadius: Radii.controlBorder,
                    border: Border.all(
                      color: hasError
                          ? c.danger
                          : (filled || isNext ? c.primary : c.border),
                      width: isNext ? 1.6 : 1,
                    ),
                  ),
                  child: Text(
                    filled ? value[i] : '',
                    style: t.titleL.copyWith(color: c.text, fontSize: 22).tnum,
                  ),
                ),
              ),
            );
          }),
        ),
        Positioned.fill(
          child: Opacity(
            opacity: 0,
            child: TextField(
              controller: controller,
              focusNode: focusNode,
              keyboardType: TextInputType.number,
              autofillHints: const [AutofillHints.oneTimeCode],
              maxLength: 6,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              onChanged: onChanged,
              decoration: const InputDecoration(counterText: ''),
              showCursor: false,
              enableInteractiveSelection: false,
            ),
          ),
        ),
      ],
    );
  }
}
