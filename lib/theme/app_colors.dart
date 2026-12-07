import 'dart:math' as math;
import 'package:flutter/material.dart';

/// Semantic color tokens for Attention Lens (Neubrutalist theme).
///
/// Paired light/dark surface and accessible foreground tokens guarantee WCAG AA
/// contrast (`>= 4.5:1` for text, `>= 3:1` for interactive borders/controls).
class AppColors {
  AppColors._();

  // ── Shared Brand & Category Accent Fills ──
  static const primary = Color(0xFFFF90E8);       // pink — brand primary fill
  static const success = Color(0xFF22C55E);        // green — positive fill/ring
  static const warning = Color(0xFFF59E0B);        // amber — caution fill/ring
  static const error = Color(0xFFBA1A1A);          // red — overspent / negative
  static const info = Color(0xFF3B82F6);           // blue — utility / info
  static const nudgeYellow = Color(0xFFFED000);    // soft nudge background
  static const critical = Color(0xFF8B1A1A);       // dark red — critical label

  // ── Category Accent Fills (charts, icon glyphs, ring arcs) ──
  static const categoryDeepWork = Color(0xFF22C55E);
  static const categorySocial = Color(0xFFFF90E8);
  static const categoryLearning = Color(0xFF3B82F6);
  static const categoryUtility = Color(0xFFF59E0B);
  static const categoryEntertainment = Color(0xFF8B5CF6);

  // ── Light Theme Surfaces & Text ──
  static const lightBackground = Color(0xFFF4F4F0);     // off-white
  static const lightSurface = Color(0xFFFFFFFF);         // card backgrounds
  static const lightOnBackground = Color(0xFF000000);    // primary text
  static const lightOnSurface = Color(0xFF000000);       // card text
  static const lightBorder = Color(0xFF000000);          // card/button borders
  static const lightOnPrimary = Color(0xFF000000);       // text on pink
  static const lightShadow = Color(0xFF000000);          // hard offset shadow
  // Raised from #6B7280 (~4.4:1 on #F4F4F0) to #4B5563 (~6.9:1 on #F4F4F0)
  static const lightSubtext = Color(0xFF4B5563);

  // ── Dark Theme Surfaces & Text ──
  static const darkBackground = Color(0xFF121212);       // near-black
  static const darkSurface = Color(0xFF1E1E1E);          // card backgrounds
  static const darkSurfaceElevated = Color(0xFF2A2A2A);  // elevated cards/headers
  static const darkOnBackground = Color(0xFFF4F4F0);     // primary text (off-white)
  static const darkOnSurface = Color(0xFFE0E0E0);        // card text
  static const darkBorder = Color(0xFF3A3A3A);           // softer borders
  static const darkOnPrimary = Color(0xFF000000);        // text on pink (stays black)
  static const darkShadow = Color(0xFF000000);           // shadow
  static const darkSubtext = Color(0xFFB3B8C2);          // ~8.3:1 on #1E1E1E

  // ── Accessible Foreground Text Tokens (WCAG AA >= 4.5:1) ──
  static const lightAccentText = Color(0xFF9D174D);      // ~7.7:1 on light surface
  static const darkAccentText = Color(0xFFF9A8D4);       // ~8.6:1 on dark surface

  static Color accentText(Brightness b) =>
      b == Brightness.light ? lightAccentText : darkAccentText;

  static Color primaryText(Brightness b) =>
      b == Brightness.light ? lightOnBackground : darkOnBackground;

  static Color secondaryText(Brightness b) =>
      b == Brightness.light ? lightSubtext : darkSubtext;

  static Color surfaceFor(Brightness b) =>
      b == Brightness.light ? lightSurface : darkSurface;

  static Color backgroundFor(Brightness b) =>
      b == Brightness.light ? lightBackground : darkBackground;

  static Color outlineFor(Brightness b) =>
      b == Brightness.light ? lightBorder : darkBorder;

  static Color categoryColor(String categoryId) =>
      categoryAccentFill(categoryId);

  // ── Opaque Semantic Banner Surface / Text / Border Pairs ──
  static Color surfaceInfo(Brightness b) =>
      b == Brightness.light ? const Color(0xFFDBEAFE) : const Color(0xFF172554);
  static Color onSurfaceInfo(Brightness b) =>
      b == Brightness.light ? const Color(0xFF1E3A8A) : const Color(0xFFDBEAFE);
  static Color borderInfo(Brightness b) =>
      b == Brightness.light ? const Color(0xFF1D4ED8) : const Color(0xFF60A5FA);

  static Color surfaceWarning(Brightness b) =>
      b == Brightness.light ? const Color(0xFFFEF3C7) : const Color(0xFF3B2806);
  static Color onSurfaceWarning(Brightness b) =>
      b == Brightness.light ? const Color(0xFF78350F) : const Color(0xFFFEF3C7);
  static Color borderWarning(Brightness b) =>
      b == Brightness.light ? const Color(0xFFB45309) : const Color(0xFFF59E0B);

  static Color surfaceSuccess(Brightness b) =>
      b == Brightness.light ? const Color(0xFFDCFCE7) : const Color(0xFF0E2A1B);
  static Color onSurfaceSuccess(Brightness b) =>
      b == Brightness.light ? const Color(0xFF14532D) : const Color(0xFFDCFCE7);
  static Color borderSuccess(Brightness b) =>
      b == Brightness.light ? const Color(0xFF15803D) : const Color(0xFF22C55E);

  static Color surfaceDanger(Brightness b) =>
      b == Brightness.light ? const Color(0xFFFEE2E2) : const Color(0xFF3B1518);
  static Color onSurfaceDanger(Brightness b) =>
      b == Brightness.light ? const Color(0xFF7F1D1D) : const Color(0xFFFEE2E2);
  static Color borderDanger(Brightness b) =>
      b == Brightness.light ? const Color(0xFFB91C1C) : const Color(0xFFF87171);

  static Color surfaceAccent(Brightness b) =>
      b == Brightness.light ? const Color(0xFFFCE7F3) : const Color(0xFF2E1629);
  static Color onSurfaceAccent(Brightness b) =>
      b == Brightness.light ? const Color(0xFF831843) : const Color(0xFFFCE7F3);
  static Color borderAccent(Brightness b) =>
      b == Brightness.light ? const Color(0xFF9D174D) : const Color(0xFFF472B6);

  // ── Category Semantic Surface / Accessible Foreground Pairs ──
  static Color categoryAccentFill(String categoryId) {
    switch (categoryId) {
      case 'deep_work':
        return categoryDeepWork;
      case 'social':
        return categorySocial;
      case 'learning':
        return categoryLearning;
      case 'entertainment':
        return categoryEntertainment;
      case 'utility':
      default:
        return categoryUtility;
    }
  }

  static Color categoryTextColor(String categoryId, Brightness b) {
    final light = b == Brightness.light;
    switch (categoryId) {
      case 'deep_work':
        return light ? const Color(0xFF14532D) : const Color(0xFF86EFAC);
      case 'social':
        return light ? const Color(0xFF831843) : const Color(0xFFFBCFE8);
      case 'learning':
        return light ? const Color(0xFF1E3A8A) : const Color(0xFF93C5FD);
      case 'entertainment':
        return light ? const Color(0xFF5B21B6) : const Color(0xFFDDD6FE);
      case 'utility':
      default:
        return light ? const Color(0xFF78350F) : const Color(0xFFFDE68A);
    }
  }

  static Color categorySurfaceColor(String categoryId, Brightness b) {
    final light = b == Brightness.light;
    switch (categoryId) {
      case 'deep_work':
        return light ? const Color(0xFFDCFCE7) : const Color(0xFF0E2A1B);
      case 'social':
        return light ? const Color(0xFFFCE7F3) : const Color(0xFF2E1629);
      case 'learning':
        return light ? const Color(0xFFDBEAFE) : const Color(0xFF172554);
      case 'entertainment':
        return light ? const Color(0xFFEDE9FE) : const Color(0xFF241744);
      case 'utility':
      default:
        return light ? const Color(0xFFFEF3C7) : const Color(0xFF3B2806);
    }
  }

  static Color categoryBorderColor(String categoryId, Brightness b) {
    final light = b == Brightness.light;
    switch (categoryId) {
      case 'deep_work':
        return light ? const Color(0xFF15803D) : const Color(0xFF22C55E);
      case 'social':
        return light ? const Color(0xFF9D174D) : const Color(0xFFF472B6);
      case 'learning':
        return light ? const Color(0xFF1D4ED8) : const Color(0xFF60A5FA);
      case 'entertainment':
        return light ? const Color(0xFF6D28D9) : const Color(0xFFA78BFA);
      case 'utility':
      default:
        return light ? const Color(0xFFB45309) : const Color(0xFFF59E0B);
    }
  }

  /// Map raw accent `Color` (from `Category.colorValue`) to a WCAG AA foreground text color.
  static Color accessibleColorForRaw(Color rawColor, Brightness b) {
    final val = rawColor.toARGB32();
    if (val == categoryDeepWork.toARGB32() || val == success.toARGB32()) {
      return categoryTextColor('deep_work', b);
    }
    if (val == categorySocial.toARGB32() || val == primary.toARGB32()) {
      return categoryTextColor('social', b);
    }
    if (val == categoryLearning.toARGB32() || val == info.toARGB32()) {
      return categoryTextColor('learning', b);
    }
    if (val == categoryEntertainment.toARGB32()) {
      return categoryTextColor('entertainment', b);
    }
    if (val == categoryUtility.toARGB32() || val == warning.toARGB32()) {
      return categoryTextColor('utility', b);
    }
    return primaryText(b);
  }

  /// WCAG 2.1 relative luminance for opaque sRGB color.
  static double relativeLuminance(Color c) {
    double lin(double v) =>
        v <= 0.03928 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
    final r = lin(c.r);
    final g = lin(c.g);
    final b = lin(c.b);
    return 0.2126 * r + 0.7152 * g + 0.0722 * b;
  }

  /// WCAG 2.1 contrast ratio (`1.0 .. 21.0`). Composites translucent [fg] over [bg].
  static double contrastRatio(Color fg, Color bg) {
    final opaqueBg = bg.a < 1.0 ? Color.alphaBlend(bg, Colors.white) : bg;
    final opaqueFg = fg.a < 1.0 ? Color.alphaBlend(fg, opaqueBg) : fg;
    final l1 = relativeLuminance(opaqueFg);
    final l2 = relativeLuminance(opaqueBg);
    final hi = math.max(l1, l2);
    final lo = math.min(l1, l2);
    return (hi + 0.05) / (lo + 0.05);
  }
}
