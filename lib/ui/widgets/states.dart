import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../core/theme/tokens.dart';
import '../../core/time/ist.dart';

/// F0-16 — every list has four states designed, not three.
///
/// Loading, empty, error, and offline-showing-stale-data. The fourth is the
/// one that gets forgotten, and it is the one this app hits several times a
/// day on a highway.

/// A calm, informative staleness chip. Never alarming — being offline is the
/// normal condition here, not an error.
class StaleChip extends StatelessWidget {
  const StaleChip({super.key, required this.fetchedAt, this.online = false});

  final DateTime fetchedAt;
  final bool online;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return Container(
      height: 24,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: c.textMuted.withValues(alpha: 0.12),
        borderRadius: Radii.pillBorder,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            online ? Icons.schedule : Icons.wifi_off,
            size: 12,
            color: c.textMuted,
          ),
          const SizedBox(width: 6),
          Text(
            online
                ? 'Updated ${relativePhrase(fetchedAt)}'
                : 'Offline · updated ${relativePhrase(fetchedAt)}',
            style: t.caption.copyWith(color: c.textMuted, fontSize: 11),
          ),
        ],
      ),
    );
  }
}

/// Queued-but-not-sent. Amber, never red — it resolves itself and there is
/// nothing for the user to do about it.
class QueuedChip extends StatelessWidget {
  const QueuedChip({super.key, required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      height: 24,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: c.tint(c.warning),
        borderRadius: Radii.pillBorder,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.schedule, size: 12, color: c.warning),
          const SizedBox(width: 6),
          Text(
            '$count waiting to sync',
            style: context.text.caption.copyWith(
              color: c.warning,
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _Centred extends StatelessWidget {
  const _Centred({
    required this.icon,
    required this.iconColor,
    required this.iconBg,
    required this.title,
    required this.body,
    this.action,
    this.footnote,
  });

  final IconData icon;
  final Color iconColor;
  final Color iconBg;
  final String title;
  final String body;
  final Widget? action;
  final String? footnote;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    return Center(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(28, 24, 28, 48),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                color: iconBg,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Icon(icon, size: 32, color: iconColor),
            ),
            const SizedBox(height: Space.s5),
            Text(
              title,
              style: t.titleM.copyWith(color: c.text),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: Space.s2),
            Text(
              body,
              style: t.body.copyWith(color: c.textMuted),
              textAlign: TextAlign.center,
            ),
            if (footnote != null) ...[
              const SizedBox(height: Space.s2),
              Text(footnote!, style: t.caption.copyWith(color: c.textDim).tnum),
            ],
            if (action != null) ...[const SizedBox(height: Space.s6), action!],
          ],
        ),
      ),
    );
  }
}

/// Names the filter that produced it and offers the way out. "No trips" on a
/// screen where the owner knows they have eight is a support ticket waiting to
/// happen.
class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.title,
    required this.body,
    this.icon = Icons.inbox_outlined,
    this.action,
  });

  final String title;
  final String body;
  final IconData icon;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return _Centred(
      icon: icon,
      iconColor: c.textDim,
      iconBg: c.surface2,
      title: title,
      body: body,
      action: action,
    );
  }
}

/// A permission the role does not hold, said out loud.
///
/// Distinct from [EmptyState] on purpose. "Nothing here" and "this is not
/// yours to see" are different claims, and showing the first when the second
/// is true sends an owner hunting for missing data that is really a role
/// setting. Distinct from [ErrorState] too: nothing failed, and there is
/// nothing to retry.
///
/// Reached by deep link, mostly. A gated control is absent rather than
/// disabled, so the screen behind it is the one place a role can arrive
/// somewhere it cannot read.
class DeniedState extends StatelessWidget {
  const DeniedState({super.key, required this.what});

  /// What was being opened, lower case: "the money overview", "reports".
  final String what;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return _Centred(
      icon: Icons.lock_outline,
      iconColor: c.textDim,
      iconBg: c.surface2,
      title: "You don't have access",
      body:
          'Your role does not cover $what. The fleet owner can change that '
          'from the web app.',
    );
  }
}

class ErrorState extends StatelessWidget {
  const ErrorState({
    super.key,
    required this.message,
    this.detail,
    this.onRetry,
  });

  final String message;
  final String? detail;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return _Centred(
      icon: Icons.warning_amber_rounded,
      iconColor: c.danger,
      iconBg: c.tint(c.danger),
      title: message,
      body: "The server didn't respond. This is on our side, not yours.",
      footnote: detail,
      action: onRetry == null
          ? null
          : FilledButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh, size: 18),
              label: const Text('Try again'),
            ),
    );
  }
}

/// Mirrors the real card's geometry so nothing jumps when data lands.
class SkeletonBox extends StatefulWidget {
  const SkeletonBox({
    super.key,
    required this.width,
    required this.height,
    this.radius = 6,
  });

  final double width;
  final double height;
  final double radius;

  @override
  State<SkeletonBox> createState() => _SkeletonBoxState();
}

class _SkeletonBoxState extends State<SkeletonBox>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );

  @override
  void initState() {
    super.initState();
    if (!WidgetsBinding
        .instance
        .platformDispatcher
        .accessibilityFeatures
        .disableAnimations) {
      _ctrl.repeat();
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final highlight = c.isLight
        ? Colors.black.withValues(alpha: 0.05)
        : Colors.white.withValues(alpha: 0.06);
    return ClipRRect(
      borderRadius: BorderRadius.circular(widget.radius),
      child: SizedBox(
        width: widget.width,
        height: widget.height,
        child: AnimatedBuilder(
          animation: _ctrl,
          builder: (_, _) {
            final x = _ctrl.value * 2 - 1;
            return DecoratedBox(
              decoration: BoxDecoration(
                color: c.surface2,
                gradient: LinearGradient(
                  begin: Alignment(x - 0.6, 0),
                  end: Alignment(x + 0.6, 0),
                  colors: [c.surface2, highlight, c.surface2],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
