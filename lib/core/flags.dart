/// Switches for screens that are built but must stay off until the server
/// side is safe. Set one to true, rebuild, and the screen is back as it was.
/// Not const only so tests can switch a hidden screen on.
///
/// F-164, decided 5 Nov 2026: ship without these two until the backend
/// branch fix/security-stage-d is deployed.
abstract final class Flags {
  /// Today's fuel prices (Tools) and the diesel price prefilled into the
  /// toll quote. Off because the live server makes up a price when it has
  /// none (BE-35, fixed only on the unmerged branch).
  static bool fuelPrices = false;

  /// Creating and changing custom roles from the phone (F-160). Off because
  /// the live server lets the wrong people change roles (BE-37). Viewing the
  /// list stays on.
  static bool customRoleEditing = false;
}
