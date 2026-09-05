import 'package:awajahi/features/auth/session.dart';
import 'package:awajahi/features/shell/app_shell.dart';
import 'package:flutter_test/flutter_test.dart';

/// The tab bar calls `goBranch(i)` with the index into [kTabs], so that order
/// has to match the `StatefulShellBranch` order in `core/router.dart`. Nothing
/// in the type system connects the two, and getting it wrong sends every tab
/// to the wrong screen — which is exactly the kind of fault that looks like a
/// routing mystery rather than an off-by-one.
///
/// Reordering [kTabs] fails this test. Reorder the branches in the same commit.
void main() {
  group('tab bar', () {
    test('paths are in the branch order the router declares', () {
      expect(kTabs.map((t) => t.path).toList(), [
        '/',
        '/trips',
        '/money',
        '/more',
      ]);
    });

    test('no path is declared twice', () {
      final paths = kTabs.map((t) => t.path).toList();
      expect(paths.toSet(), hasLength(paths.length));
    });

    test('every gate names a resource the backend actually knows', () {
      // A typo here is a tab that silently never renders for anyone — the
      // permission map simply has no such key, so canRead is always false.
      for (final tab in kTabs) {
        if (tab.resource == null) continue;
        expect(
          Res.all,
          contains(tab.resource),
          reason: '${tab.label} is gated on an unknown resource',
        );
      }
    });

    test('the bar stays at four — Compliance and Challans live on Home', () {
      // A fifth tab crowds every label to roughly 60dp on a 360dp phone.
      // Both sections are reachable from Home cards that have room to carry
      // their own state, which a tab does not.
      expect(kTabs, hasLength(4));
      expect(kTabs.map((t) => t.path), isNot(contains('/compliance')));
      expect(kTabs.map((t) => t.path), isNot(contains('/challans')));
    });

    test('More is always visible, whatever the role', () {
      final more = kTabs.firstWhere((t) => t.path == '/more');
      expect(more.resource, isNull);
      expect(Permissions.empty.canRead(more.resource ?? ''), isFalse);
    });

    test('a role with no permissions still gets a usable bar', () {
      final visible = kTabs
          .where(
            (t) => t.resource == null || Permissions.empty.canRead(t.resource!),
          )
          .toList();
      expect(visible, isNotEmpty);
      expect(visible.single.path, '/more');
    });
  });
}
