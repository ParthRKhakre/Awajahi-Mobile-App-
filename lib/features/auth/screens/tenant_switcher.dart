import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../auth_controller.dart';

/// F0-10 — the tenant switcher.
///
/// The controller method has existed since Phase 0; this is the way in. It
/// only appears for someone who actually belongs to more than one company.
class TenantSwitcher extends ConsumerStatefulWidget {
  const TenantSwitcher({super.key});

  static Future<void> show(BuildContext context) {
    return showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isDismissible: true,
      builder: (_) => const TenantSwitcher(),
    );
  }

  @override
  ConsumerState<TenantSwitcher> createState() => _TenantSwitcherState();
}

class _TenantSwitcherState extends ConsumerState<TenantSwitcher> {
  String? _switching;

  Future<void> _switch(String tenantId) async {
    if (_switching != null) return;
    setState(() => _switching = tenantId);

    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(authControllerProvider.notifier).switchTenant(tenantId);
      if (!mounted) return;
      navigator.pop();
    } catch (_) {
      if (!mounted) return;
      setState(() => _switching = null);
      messenger.showSnackBar(
        const SnackBar(
          content: Text("Couldn't switch. You are still on the same company."),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final user = ref.watch(sessionProvider);
    if (user == null) return const SizedBox.shrink();

    final rows = user.memberships.where((m) => m.isActive).toList();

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
            Text('Switch company', style: t.titleM),
            const SizedBox(height: Space.s2),
            Text(
              // Switching drops the current company's cached data. Saying so
              // is better than a screen that empties itself without warning.
              'Anything cached for this company is cleared. Queued writes stay '
              'with the company they were made in.',
              style: t.caption.copyWith(color: c.textMuted, height: 1.5),
            ),
            const SizedBox(height: Space.s4),
            for (final m in rows) ...[
              _Row(
                label: m.label,
                role: m.roleName,
                current: m.ownerId == user.activeTenantId,
                busy: _switching == m.ownerId,
                onTap: m.ownerId == user.activeTenantId
                    ? null
                    : () => _switch(m.ownerId),
              ),
              const SizedBox(height: Space.s2),
            ],
          ],
        ),
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({
    required this.label,
    required this.role,
    required this.current,
    required this.busy,
    this.onTap,
  });

  final String label;
  final String role;
  final bool current;
  final bool busy;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;

    return InkWell(
      onTap: onTap,
      borderRadius: Radii.cardBorder,
      child: Container(
        padding: const EdgeInsets.all(Space.s4),
        decoration: BoxDecoration(
          color: c.bg,
          borderRadius: Radii.cardBorder,
          border: Border.all(
            color: current ? c.primary.withValues(alpha: 0.4) : c.border,
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: t.body.copyWith(color: c.text),
                  ),
                  if (role.trim().isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(role, style: t.caption.copyWith(color: c.textDim)),
                  ],
                ],
              ),
            ),
            if (busy)
              SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: c.primary,
                ),
              )
            else if (current)
              Icon(Icons.check_circle, size: 20, color: c.primary),
          ],
        ),
      ),
    );
  }
}
