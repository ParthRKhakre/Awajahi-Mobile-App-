import 'package:flutter/material.dart';

/// F0-02 — Design tokens.
///
/// Source of truth is the design canvas at
/// `Desktop/Awajahi App/design/android_app/tokens.css`, which was lifted from
/// `frontend/src/index.css`. Keep the two in step: if a value changes here it
/// changes there, and vice versa.
///
/// Nothing in the app references a raw Color. Widgets read [AppColors] off the
/// theme so a token swap is one edit, not a grep.
class AppColors extends ThemeExtension<AppColors> {
  const AppColors({
    required this.bg,
    required this.surface1,
    required this.surface2,
    required this.surface3,
    required this.card,
    required this.border,
    required this.borderStrong,
    required this.primary,
    required this.onPrimary,
    required this.secondary,
    required this.text,
    required this.textMuted,
    required this.textDim,
    required this.success,
    required this.warning,
    required this.danger,
    required this.info,
    required this.status,
    required this.categorical,
  });

  final Color bg;
  final Color surface1;
  final Color surface2;

  /// Bottom sheets, menus, toasts. One step above [surface2].
  final Color surface3;
  final Color card;
  final Color border;
  final Color borderStrong;

  final Color primary;

  /// Label colour on a filled primary button. Near-black in dark theme,
  /// white in light — `#059669` is dark enough to need light text.
  final Color onPrimary;
  final Color secondary;

  final Color text;
  final Color textMuted;

  /// Third ink level. Timestamps and placeholders only — at ~3.9:1 it is
  /// AA for incidental text and must never carry a value the user must read.
  final Color textDim;

  final Color success;
  final Color warning;
  final Color danger;
  final Color info;

  /// Trip status ramp, indexed by `Trip.STATUS` 0..5.
  ///
  /// Salience falls as the trip completes: a trip in Loading needs watching,
  /// a trip at POD Received needs nothing and goes neutral slate. Red is
  /// deliberately absent — a trip's status is never a failure.
  final List<Color> status;

  /// Chart series colours. Deliberately skips warning and danger hues so a
  /// large expense slice can never be misread as an alert.
  final List<Color> categorical;

  /// A 14% tint of [c] for badge and chip fills.
  Color tint(Color c) => c.withValues(alpha: isLight ? 0.10 : 0.14);

  bool get isLight => bg.computeLuminance() > 0.5;

  static const dark = AppColors(
    bg: Color(0xFF020617),
    surface1: Color(0xFF101A30),
    surface2: Color(0xFF1A2540),
    surface3: Color(0xFF243052),
    card: Color(0xFF0F172A),
    border: Color(0x14FFFFFF),
    borderStrong: Color(0x29FFFFFF),
    primary: Color(0xFF10B981),
    onPrimary: Color(0xFF04140D),
    secondary: Color(0xFF6366F1),
    text: Color(0xFFF8FAFC),
    textMuted: Color(0xFF94A3B8),
    textDim: Color(0xFF64748B),
    success: Color(0xFF12B76A),
    warning: Color(0xFFF59E0B),
    danger: Color(0xFFE5476D),
    info: Color(0xFF3B82F6),
    status: [
      Color(0xFF3B82F6), // 0 Loading
      Color(0xFF6366F1), // 1 Loaded
      Color(0xFF10B981), // 2 In-Transit
      Color(0xFFF59E0B), // 3 Unloading
      Color(0xFF14B8A6), // 4 Unloaded
      Color(0xFF94A3B8), // 5 POD Received
    ],
    categorical: [
      Color(0xFF10B981),
      Color(0xFF6366F1),
      Color(0xFF14B8A6),
      Color(0xFFA78BFA),
      Color(0xFF38BDF8),
      Color(0xFF64748B),
    ],
  );

  /// Note the surface ramp does **not** mirror dark. [surface1] and [card] are
  /// white — above the `#f8fafc` page — while [surface2] is *darker* than the
  /// page. In light theme [surface2] is a recess (input wells, meter tracks,
  /// segmented tracks), never an elevation step.
  static const light = AppColors(
    bg: Color(0xFFF8FAFC),
    surface1: Color(0xFFFFFFFF),
    surface2: Color(0xFFEEF2F7),
    surface3: Color(0xFFFFFFFF),
    card: Color(0xFFFFFFFF),
    border: Color(0x1A0F172A),
    borderStrong: Color(0x330F172A),
    primary: Color(0xFF059669),
    onPrimary: Color(0xFFFFFFFF),
    secondary: Color(0xFF4F46E5),
    text: Color(0xFF0F172A),
    textMuted: Color(0xFF334155),
    textDim: Color(0xFF64748B),
    success: Color(0xFF059669),
    warning: Color(0xFFD97706),
    danger: Color(0xFFE11D48),
    info: Color(0xFF2563EB),
    status: [
      Color(0xFF2563EB),
      Color(0xFF4F46E5),
      Color(0xFF059669),
      Color(0xFFD97706),
      Color(0xFF0D9488),
      Color(0xFF64748B),
    ],
    categorical: [
      Color(0xFF059669),
      Color(0xFF4F46E5),
      Color(0xFF0D9488),
      Color(0xFF7C3AED),
      Color(0xFF0284C7),
      Color(0xFF64748B),
    ],
  );

  @override
  AppColors copyWith({
    Color? bg,
    Color? surface1,
    Color? surface2,
    Color? surface3,
    Color? card,
    Color? border,
    Color? borderStrong,
    Color? primary,
    Color? onPrimary,
    Color? secondary,
    Color? text,
    Color? textMuted,
    Color? textDim,
    Color? success,
    Color? warning,
    Color? danger,
    Color? info,
    List<Color>? status,
    List<Color>? categorical,
  }) {
    return AppColors(
      bg: bg ?? this.bg,
      surface1: surface1 ?? this.surface1,
      surface2: surface2 ?? this.surface2,
      surface3: surface3 ?? this.surface3,
      card: card ?? this.card,
      border: border ?? this.border,
      borderStrong: borderStrong ?? this.borderStrong,
      primary: primary ?? this.primary,
      onPrimary: onPrimary ?? this.onPrimary,
      secondary: secondary ?? this.secondary,
      text: text ?? this.text,
      textMuted: textMuted ?? this.textMuted,
      textDim: textDim ?? this.textDim,
      success: success ?? this.success,
      warning: warning ?? this.warning,
      danger: danger ?? this.danger,
      info: info ?? this.info,
      status: status ?? this.status,
      categorical: categorical ?? this.categorical,
    );
  }

  @override
  AppColors lerp(ThemeExtension<AppColors>? other, double t) {
    if (other is! AppColors) return this;
    List<Color> lerpList(List<Color> a, List<Color> b) => [
          for (var i = 0; i < a.length; i++) Color.lerp(a[i], b[i], t)!,
        ];
    return AppColors(
      bg: Color.lerp(bg, other.bg, t)!,
      surface1: Color.lerp(surface1, other.surface1, t)!,
      surface2: Color.lerp(surface2, other.surface2, t)!,
      surface3: Color.lerp(surface3, other.surface3, t)!,
      card: Color.lerp(card, other.card, t)!,
      border: Color.lerp(border, other.border, t)!,
      borderStrong: Color.lerp(borderStrong, other.borderStrong, t)!,
      primary: Color.lerp(primary, other.primary, t)!,
      onPrimary: Color.lerp(onPrimary, other.onPrimary, t)!,
      secondary: Color.lerp(secondary, other.secondary, t)!,
      text: Color.lerp(text, other.text, t)!,
      textMuted: Color.lerp(textMuted, other.textMuted, t)!,
      textDim: Color.lerp(textDim, other.textDim, t)!,
      success: Color.lerp(success, other.success, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      info: Color.lerp(info, other.info, t)!,
      status: lerpList(status, other.status),
      categorical: lerpList(categorical, other.categorical),
    );
  }
}

/// 4dp base scale. Screen gutter is [gutter]; nothing uses an off-scale value.
abstract final class Space {
  static const double s1 = 4;
  static const double s2 = 8;
  static const double s3 = 12;
  static const double s4 = 16;
  static const double s5 = 20;
  static const double s6 = 24;
  static const double s8 = 32;
  static const double gutter = 16;

  /// Minimum touch target. Enforced on every interactive widget.
  static const double touch = 48;
}

abstract final class Radii {
  static const card = Radius.circular(12);
  static const control = Radius.circular(10);
  static const sheet = Radius.circular(20);
  static const pill = Radius.circular(999);

  static const cardBorder = BorderRadius.all(card);
  static const controlBorder = BorderRadius.all(control);
  static const pillBorder = BorderRadius.all(pill);
  static const sheetBorder = BorderRadius.vertical(top: sheet);
}
