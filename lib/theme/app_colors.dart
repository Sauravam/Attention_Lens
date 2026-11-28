import 'package:flutter/material.dart';

/// Attention Lens color system — Neubrutalist palette with full dark mode support.
/// 
/// Status colors (pink, green, amber, red, blue) stay vibrant in both themes.
/// Background/surface/border/text colors swap between light and dark.
class AppColors {
  AppColors._();

  // ── Shared (same in both themes) ──
  static const primary = Color(0xFFFF90E8);       // pink — brand primary
  static const success = Color(0xFF22C55E);        // green — on-track / positive
  static const warning = Color(0xFFF59E0B);        // amber — near-limit / caution
  static const error = Color(0xFFBA1A1A);          // red — overspent / negative
  static const info = Color(0xFF3B82F6);           // blue — utility / info
  static const nudgeYellow = Color(0xFFFED000);    // soft nudge background
  static const critical = Color(0xFF8B1A1A);       // dark red — critical overrides label

  // ── Category colors ──
  static const categoryDeepWork = Color(0xFF22C55E);
  static const categorySocial = Color(0xFFFF90E8);
  static const categoryLearning = Color(0xFF3B82F6);
  static const categoryUtility = Color(0xFFF59E0B);
  static const categoryEntertainment = Color(0xFF8B5CF6);

  // ── Light mode ──
  static const lightBackground = Color(0xFFF4F4F0);     // off-white
  static const lightSurface = Color(0xFFFFFFFF);         // card backgrounds
  static const lightOnBackground = Color(0xFF000000);    // primary text
  static const lightOnSurface = Color(0xFF000000);       // card text
  static const lightBorder = Color(0xFF000000);          // card/button borders
  static const lightOnPrimary = Color(0xFF000000);       // text on pink
  static const lightShadow = Color(0xFF000000);          // hard offset shadow
  static const lightSubtext = Color(0xFF6B7280);         // secondary text / labels

  // ── Dark mode ──
  static const darkBackground = Color(0xFF121212);       // near-black
  static const darkSurface = Color(0xFF1E1E1E);          // card backgrounds
  static const darkSurfaceElevated = Color(0xFF2A2A2A);  // elevated cards/headers
  static const darkOnBackground = Color(0xFFF4F4F0);     // primary text (off-white)
  static const darkOnSurface = Color(0xFFE0E0E0);        // card text
  static const darkBorder = Color(0xFF3A3A3A);           // softer borders
  static const darkOnPrimary = Color(0xFF000000);        // text on pink (stays black)
  static const darkShadow = Color(0xFF000000);           // shadow
  static const darkSubtext = Color(0xFF9CA3AF);          // secondary text / labels
}
