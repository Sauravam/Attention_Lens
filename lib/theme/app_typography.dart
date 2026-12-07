import 'package:flutter/material.dart';

/// Attention Lens typography system — bundled Space Grotesk font, zero runtime HTTP fetches.
class AppTypography {
  AppTypography._();

  static const String fontFamily = 'SpaceGrotesk';
  static const List<String> _fallback = ['Roboto', 'sans-serif'];

  /// Drop-in replacement for `GoogleFonts.spaceGrotesk(...)` using bundled local TTFs.
  static TextStyle spaceGrotesk({
    TextStyle? textStyle,
    Color? color,
    Color? backgroundColor,
    double? fontSize,
    FontWeight? fontWeight,
    FontStyle? fontStyle,
    double? letterSpacing,
    double? wordSpacing,
    TextBaseline? textBaseline,
    double? height,
    Locale? locale,
    Paint? foreground,
    Paint? background,
    List<Shadow>? shadows,
    List<FontFeature>? fontFeatures,
    TextDecoration? decoration,
    Color? decorationColor,
    TextDecorationStyle? decorationStyle,
    double? decorationThickness,
  }) {
    final base = textStyle ?? const TextStyle();
    return base.copyWith(
      fontFamily: fontFamily,
      fontFamilyFallback: _fallback,
      color: color,
      backgroundColor: backgroundColor,
      fontSize: fontSize,
      fontWeight: fontWeight,
      fontStyle: fontStyle,
      letterSpacing: letterSpacing,
      wordSpacing: wordSpacing,
      textBaseline: textBaseline,
      height: height,
      locale: locale,
      foreground: foreground,
      background: background,
      shadows: shadows,
      fontFeatures: fontFeatures,
      decoration: decoration,
      decorationColor: decorationColor,
      decorationStyle: decorationStyle,
      decorationThickness: decorationThickness,
    );
  }

  /// Base text theme using bundled Space Grotesk.
  static TextTheme textTheme(Color onBackground, Color subtext) {
    return TextTheme(
      // Hero numbers — 185m, 1,440 min, +15%, BUDGET OVERDRAWN
      displayLarge: spaceGrotesk(
        fontSize: 56,
        fontWeight: FontWeight.w900,
        color: onBackground,
        height: 1.1,
      ),
      displayMedium: spaceGrotesk(
        fontSize: 40,
        fontWeight: FontWeight.w800,
        color: onBackground,
        height: 1.15,
      ),
      displaySmall: spaceGrotesk(
        fontSize: 32,
        fontWeight: FontWeight.w800,
        color: onBackground,
        height: 1.2,
      ),

      // Headlines — AFTERNOON SLUMP?, INSIGHTS, SETTINGS
      headlineLarge: spaceGrotesk(
        fontSize: 28,
        fontWeight: FontWeight.w700,
        color: onBackground,
        height: 1.25,
      ),
      headlineMedium: spaceGrotesk(
        fontSize: 24,
        fontWeight: FontWeight.w700,
        color: onBackground,
        height: 1.3,
      ),
      headlineSmall: spaceGrotesk(
        fontSize: 20,
        fontWeight: FontWeight.w700,
        color: onBackground,
        height: 1.35,
      ),

      // Titles — section headers, card titles
      titleLarge: spaceGrotesk(
        fontSize: 18,
        fontWeight: FontWeight.w600,
        color: onBackground,
        height: 1.4,
      ),
      titleMedium: spaceGrotesk(
        fontSize: 16,
        fontWeight: FontWeight.w600,
        color: onBackground,
        height: 1.4,
        letterSpacing: 0.15,
      ),
      titleSmall: spaceGrotesk(
        fontSize: 14,
        fontWeight: FontWeight.w600,
        color: onBackground,
        height: 1.4,
        letterSpacing: 0.1,
      ),

      // Body — descriptions, nudge copy
      bodyLarge: spaceGrotesk(
        fontSize: 16,
        fontWeight: FontWeight.w400,
        color: onBackground,
        height: 1.5,
      ),
      bodyMedium: spaceGrotesk(
        fontSize: 14,
        fontWeight: FontWeight.w400,
        color: onBackground,
        height: 1.5,
      ),
      bodySmall: spaceGrotesk(
        fontSize: 12,
        fontWeight: FontWeight.w500,
        color: subtext,
        height: 1.45,
      ),

      // Labels — DAILY INCOME, REMAINING, category names, button text
      labelLarge: spaceGrotesk(
        fontSize: 14,
        fontWeight: FontWeight.w600,
        color: onBackground,
        height: 1.4,
        letterSpacing: 1.0,
      ),
      labelMedium: spaceGrotesk(
        fontSize: 12,
        fontWeight: FontWeight.w600,
        color: subtext,
        height: 1.4,
        letterSpacing: 0.8,
      ),
      labelSmall: spaceGrotesk(
        fontSize: 12,
        fontWeight: FontWeight.w500,
        color: subtext,
        height: 1.35,
        letterSpacing: 0.6,
      ),
    );
  }
}
