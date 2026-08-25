import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/theme/tokens.dart';
import '../auth_controller.dart';

/// Board 05.
///
/// Covers exactly one network call — `GET /auth/me` — with three exits:
/// session valid → Home, `must_change_password` → the blocking screen,
/// anything else → login. The router owns the branching; this screen only has
/// to not spin forever.
class SplashScreen extends ConsumerStatefulWidget {
  const SplashScreen({super.key});

  @override
  ConsumerState<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends ConsumerState<SplashScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(authControllerProvider.notifier).restore();
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;

    return Scaffold(
      backgroundColor: c.bg,
      body: Stack(
        children: [
          Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 76,
                  height: 76,
                  decoration: BoxDecoration(
                    color: c.primary,
                    borderRadius: BorderRadius.circular(22),
                    boxShadow: [
                      BoxShadow(
                        color: c.primary.withValues(alpha: 0.32),
                        blurRadius: 40,
                        offset: const Offset(0, 12),
                      ),
                    ],
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    'A',
                    style: t.display.copyWith(
                      color: c.onPrimary,
                      fontSize: 42,
                      height: 1,
                    ),
                  ),
                ),
                const SizedBox(height: Space.s5),
                Text('Awajahi', style: t.titleL.copyWith(color: c.text)),
                const SizedBox(height: 6),
                Text(
                  'आवाजाही',
                  style: t.caption.copyWith(
                    color: c.textDim,
                    letterSpacing: 2.4,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 52,
            child: Column(
              children: [
                SizedBox(
                  width: 120,
                  height: 2,
                  child: LinearProgressIndicator(
                    backgroundColor: c.surface2,
                    color: c.primary,
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  'Restoring your session',
                  style: t.caption.copyWith(color: c.textDim),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
