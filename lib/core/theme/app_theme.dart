
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'tokens.dart';

/// F0-02 — tokens to ThemeData.
///
/// Outfit and Inter are both **variable** fonts, which means `fontWeight` alone
/// renders at the default 400 instance. Every style here sets `fontVariations`
/// as well; [_outfit] and [_inter] are the only places that is allowed to
/// happen, so a weight can never silently fail to apply.
class AppText extends ThemeExtension<AppText> {
  const AppText({
    required this.display,
    required this.titleL,
    required this.titleM,
    required this.body,
    required this.bodyStrong,
    required this.label,
    required this.caption,
    required this.eyebrow,
    required this.plate,
  });

  /// KPI numbers. 32 / 700 Outfit.
  final TextStyle display;

  /// Screen titles. 24 / 700 Outfit.
  final TextStyle titleL;

  /// Section headings. 18 / 600 Outfit.
  final TextStyle titleM;

  /// 15 / 400 Inter.
  final TextStyle body;

  /// 15 / 600 Inter.
  final TextStyle bodyStrong;

  /// 13 / 500 Inter.
  final TextStyle label;

  /// 12 / 400 Inter.
  final TextStyle caption;

  /// 11 / 700 Inter, uppercase, tracked.
  final TextStyle eyebrow;

  /// Vehicle numbers — `MH 12 AB 1234`. Tracked uppercase so a plate reads as
  /// a plate and not as prose.
  final TextStyle plate;

  static FontVariation _wght(int w) => FontVariation('wght', w.toDouble());

  static FontWeight _weight(int w) => switch (w) {
        <= 400 => FontWeight.w400,
        <= 500 => FontWeight.w500,
        <= 600 => FontWeight.w600,
        <= 700 => FontWeight.w700,
        _ => FontWeight.w800,
      };

  static TextStyle _outfit(double size, int weight,
          {double height = 1.2, double? letterSpacing}) =>
      TextStyle(
        fontFamily: 'Outfit',
        fontSize: size,
        height: height,
        letterSpacing: letterSpacing,
        fontWeight: _weight(weight),
        fontVariations: [_wght(weight)],
      );

  static TextStyle _inter(double size, int weight,
          {double height = 1.45, double? letterSpacing}) =>
      TextStyle(
        fontFamily: 'Inter',
        fontSize: size,
        height: height,
        letterSpacing: letterSpacing,
        fontWeight: _weight(weight),
        fontVariations: [_wght(weight)],
      );

  static final scale = AppText(
    display: _outfit(32, 700, height: 1.1, letterSpacing: -0.6),
    titleL: _outfit(24, 700, height: 1.2, letterSpacing: -0.3),
    titleM: _outfit(18, 600, height: 1.3),
    body: _inter(15, 400),
    bodyStrong: _inter(15, 600),
    label: _inter(13, 500, height: 1.35),
    caption: _inter(12, 400, height: 1.35),
    eyebrow: _inter(11, 700, height: 1.3, letterSpacing: 1.1),
    plate: _inter(15, 600, letterSpacing: 0.9),
  );

  @override
  AppText copyWith({
    TextStyle? display,
    TextStyle? titleL,
    TextStyle? titleM,
    TextStyle? body,
    TextStyle? bodyStrong,
    TextStyle? label,
    TextStyle? caption,
    TextStyle? eyebrow,
    TextStyle? plate,
  }) =>
      AppText(
        display: display ?? this.display,
        titleL: titleL ?? this.titleL,
        titleM: titleM ?? this.titleM,
        body: body ?? this.body,
        bodyStrong: bodyStrong ?? this.bodyStrong,
        label: label ?? this.label,
        caption: caption ?? this.caption,
        eyebrow: eyebrow ?? this.eyebrow,
        plate: plate ?? this.plate,
      );

  @override
  AppText lerp(ThemeExtension<AppText>? other, double t) {
    if (other is! AppText) return this;
    return AppText(
      display: TextStyle.lerp(display, other.display, t)!,
      titleL: TextStyle.lerp(titleL, other.titleL, t)!,
      titleM: TextStyle.lerp(titleM, other.titleM, t)!,
      body: TextStyle.lerp(body, other.body, t)!,
      bodyStrong: TextStyle.lerp(bodyStrong, other.bodyStrong, t)!,
      label: TextStyle.lerp(label, other.label, t)!,
      caption: TextStyle.lerp(caption, other.caption, t)!,
      eyebrow: TextStyle.lerp(eyebrow, other.eyebrow, t)!,
      plate: TextStyle.lerp(plate, other.plate, t)!,
    );
  }
}

/// Tabular figures. Every money amount, count, date and plate number in the
/// product wears this — a fleet owner scans a column of amounts for the big
/// one, and wandering digits force them to read each row instead.
const kTabular = [FontFeature.tabularFigures()];

extension TabularText on TextStyle {
  TextStyle get tnum => copyWith(fontFeatures: kTabular);
}

extension AppThemeX on BuildContext {
  AppColors get colors => Theme.of(this).extension<AppColors>()!;
  AppText get text => Theme.of(this).extension<AppText>()!;
}

ThemeData buildAppTheme(Brightness brightness) {
  final c = brightness == Brightness.dark ? AppColors.dark : AppColors.light;
  final t = AppText.scale;
  final isDark = brightness == Brightness.dark;

  final scheme = ColorScheme(
    brightness: brightness,
    primary: c.primary,
    onPrimary: c.onPrimary,
    secondary: c.secondary,
    onSecondary: Colors.white,
    error: c.danger,
    onError: Colors.white,
    surface: c.card,
    onSurface: c.text,
    surfaceContainerLowest: c.bg,
    surfaceContainerLow: c.card,
    surfaceContainer: c.surface1,
    surfaceContainerHigh: c.surface2,
    surfaceContainerHighest: c.surface3,
    outline: c.borderStrong,
    outlineVariant: c.border,
  );

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor: c.bg,
    canvasColor: c.bg,
    splashFactory: InkSparkle.splashFactory,
    extensions: [c, t],

    fontFamily: 'Inter',
    textTheme: TextTheme(
      displayLarge: t.display.copyWith(color: c.text),
      headlineLarge: t.titleL.copyWith(color: c.text),
      titleLarge: t.titleL.copyWith(color: c.text),
      titleMedium: t.titleM.copyWith(color: c.text),
      bodyLarge: t.body.copyWith(color: c.text),
      bodyMedium: t.body.copyWith(color: c.text),
      bodySmall: t.caption.copyWith(color: c.textMuted),
      labelLarge: t.bodyStrong.copyWith(color: c.text),
      labelMedium: t.label.copyWith(color: c.textMuted),
      labelSmall: t.caption.copyWith(color: c.textDim),
    ),

    appBarTheme: AppBarTheme(
      backgroundColor: c.bg,
      foregroundColor: c.text,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: t.titleM.copyWith(color: c.text),
      systemOverlayStyle: isDark
          ? SystemUiOverlayStyle.light.copyWith(
              statusBarColor: Colors.transparent,
              systemNavigationBarColor: c.surface1,
            )
          : SystemUiOverlayStyle.dark.copyWith(
              statusBarColor: Colors.transparent,
              systemNavigationBarColor: c.surface1,
            ),
    ),

    // Elevation is a lightness step, not a shadow. On a cheap LCD in daylight
    // a drop shadow reads as mud; a ~7% lift reads instantly. The FAB and a
    // raised bottom sheet are the only two exceptions in the whole app.
    cardTheme: CardThemeData(
      color: c.card,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: Radii.cardBorder,
        side: BorderSide(color: c.border),
      ),
    ),

    dividerTheme: DividerThemeData(color: c.border, thickness: 1, space: 1),

    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: c.primary,
        foregroundColor: c.onPrimary,
        minimumSize: const Size(0, Space.touch),
        padding: const EdgeInsets.symmetric(horizontal: Space.s5),
        textStyle: t.bodyStrong,
        shape: const RoundedRectangleBorder(borderRadius: Radii.controlBorder),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: c.text,
        minimumSize: const Size(0, Space.touch),
        padding: const EdgeInsets.symmetric(horizontal: Space.s5),
        textStyle: t.bodyStrong,
        side: BorderSide(color: c.borderStrong),
        shape: const RoundedRectangleBorder(borderRadius: Radii.controlBorder),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: c.primary,
        minimumSize: const Size(0, Space.touch),
        textStyle: t.label.copyWith(
          fontWeight: FontWeight.w600,
          fontVariations: const [FontVariation('wght', 600)],
        ),
      ),
    ),

    // In light theme the field fill is surface2 — *darker* than the page —
    // because a white field on a white card has no edge. In dark theme it is
    // surface1, a step up. This is the recess rule from the design canvas.
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: isDark ? c.surface1 : c.surface2,
      contentPadding: const EdgeInsets.symmetric(
        horizontal: Space.s3,
        vertical: Space.s3,
      ),
      hintStyle: t.body.copyWith(color: c.textDim),
      labelStyle: t.label.copyWith(color: c.textMuted),
      errorStyle: t.caption.copyWith(color: c.danger),
      border: OutlineInputBorder(
        borderRadius: Radii.controlBorder,
        borderSide: BorderSide(color: c.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: Radii.controlBorder,
        borderSide: BorderSide(color: c.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: Radii.controlBorder,
        borderSide: BorderSide(color: c.primary, width: 1.6),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: Radii.controlBorder,
        borderSide: BorderSide(color: c.danger),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: Radii.controlBorder,
        borderSide: BorderSide(color: c.danger, width: 1.6),
      ),
    ),

    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: c.primary,
      foregroundColor: c.onPrimary,
      elevation: 6,
      focusElevation: 6,
      hoverElevation: 6,
      highlightElevation: 8,
      shape: const CircleBorder(),
    ),

    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: c.surface1,
      indicatorColor: Colors.transparent,
      elevation: 0,
      height: 60,
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      labelTextStyle: WidgetStateProperty.resolveWith(
        (s) => t.caption.copyWith(
          fontSize: 10,
          fontWeight: FontWeight.w500,
          fontVariations: const [FontVariation('wght', 500)],
          color: s.contains(WidgetState.selected) ? c.primary : c.textDim,
        ),
      ),
      iconTheme: WidgetStateProperty.resolveWith(
        (s) => IconThemeData(
          size: 22,
          color: s.contains(WidgetState.selected) ? c.primary : c.textDim,
        ),
      ),
    ),

    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: c.surface3,
      surfaceTintColor: Colors.transparent,
      modalBarrierColor: isDark
          ? const Color(0xB8020617)
          : const Color(0x730F172A),
      shape: const RoundedRectangleBorder(borderRadius: Radii.sheetBorder),
      showDragHandle: true,
      dragHandleColor: c.textMuted.withValues(alpha: 0.4),
    ),

    snackBarTheme: SnackBarThemeData(
      backgroundColor: c.surface3,
      contentTextStyle: t.body.copyWith(color: c.text),
      behavior: SnackBarBehavior.floating,
      shape: const RoundedRectangleBorder(borderRadius: Radii.controlBorder),
    ),

    chipTheme: ChipThemeData(
      backgroundColor: Colors.transparent,
      selectedColor: c.tint(c.primary),
      side: BorderSide(color: c.border),
      labelStyle: t.label.copyWith(color: c.textMuted),
      shape: const RoundedRectangleBorder(borderRadius: Radii.pillBorder),
      padding: const EdgeInsets.symmetric(horizontal: Space.s3, vertical: 6),
    ),

    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: c.primary,
      linearTrackColor: c.surface2,
      circularTrackColor: c.surface2,
    ),

    listTileTheme: ListTileThemeData(
      iconColor: c.textMuted,
      textColor: c.text,
      minVerticalPadding: Space.s3,
    ),
  );
}
