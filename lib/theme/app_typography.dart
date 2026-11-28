import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// Attention Lens typography system — Space Grotesk only, all weights.
class AppTypography {
  AppTypography._();

  /// Base text theme using Space Grotesk via Google Fonts.
  static TextTheme textTheme(Color onBackground, Color subtext) {
    return TextTheme(
      // Hero numbers — 185m, 1,440 min, +15%, BUDGET OVERDRAWN
      displayLarge: GoogleFonts.spaceGrotesk(
        fontSize: 56,
        fontWeight: FontWeight.w900,
        color: onBackground,
        height: 1.1,
      ),
      displayMedium: GoogleFonts.spaceGrotesk(
        fontSize: 40,
        fontWeight: FontWeight.w800,
        color: onBackground,
        height: 1.15,
      ),
      displaySmall: GoogleFonts.spaceGrotesk(
        fontSize: 32,
        fontWeight: FontWeight.w800,
        color: onBackground,
        height: 1.2,
      ),

      // Headlines — AFTERNOON SLUMP?, INSIGHTS, SETTINGS
      headlineLarge: GoogleFonts.spaceGrotesk(
        fontSize: 28,
        fontWeight: FontWeight.w700,
        color: onBackground,
        height: 1.25,
      ),
      headlineMedium: GoogleFonts.spaceGrotesk(
        fontSize: 24,
        fontWeight: FontWeight.w700,
        color: onBackground,
        height: 1.3,
      ),
      headlineSmall: GoogleFonts.spaceGrotesk(
        fontSize: 20,
        fontWeight: FontWeight.w700,
        color: onBackground,
        height: 1.35,
      ),

      // Titles — section headers, card titles
      titleLarge: GoogleFonts.spaceGrotesk(
        fontSize: 18,
        fontWeight: FontWeight.w600,
        color: onBackground,
        height: 1.4,
      ),
      titleMedium: GoogleFonts.spaceGrotesk(
        fontSize: 16,
        fontWeight: FontWeight.w600,
        color: onBackground,
        height: 1.4,
        letterSpacing: 0.15,
      ),
      titleSmall: GoogleFonts.spaceGrotesk(
        fontSize: 14,
        fontWeight: FontWeight.w600,
        color: onBackground,
        height: 1.4,
        letterSpacing: 0.1,
      ),

      // Body — descriptions, nudge copy
      bodyLarge: GoogleFonts.spaceGrotesk(
        fontSize: 16,
        fontWeight: FontWeight.w400,
        color: onBackground,
        height: 1.5,
      ),
      bodyMedium: GoogleFonts.spaceGrotesk(
        fontSize: 14,
        fontWeight: FontWeight.w400,
        color: onBackground,
        height: 1.5,
      ),
      bodySmall: GoogleFonts.spaceGrotesk(
        fontSize: 12,
        fontWeight: FontWeight.w400,
        color: subtext,
        height: 1.5,
      ),

      // Labels — DAILY INCOME, REMAINING, category names, button text
      labelLarge: GoogleFonts.spaceGrotesk(
        fontSize: 14,
        fontWeight: FontWeight.w600,
        color: onBackground,
        height: 1.4,
        letterSpacing: 1.0,
      ),
      labelMedium: GoogleFonts.spaceGrotesk(
        fontSize: 12,
        fontWeight: FontWeight.w500,
        color: subtext,
        height: 1.4,
        letterSpacing: 1.0,
      ),
      labelSmall: GoogleFonts.spaceGrotesk(
        fontSize: 10,
        fontWeight: FontWeight.w500,
        color: subtext,
        height: 1.4,
        letterSpacing: 1.2,
      ),
    );
  }
}
