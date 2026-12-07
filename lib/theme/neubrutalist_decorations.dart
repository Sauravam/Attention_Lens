import 'package:flutter/material.dart';
import 'app_colors.dart';

/// Neubrutalist decoration factories for cards, buttons, badges, and inputs.
/// 
/// Two tiers:
/// - Standard: 2px border, 4px offset shadow, 12px radius
/// - Hero: 4px border, 8px offset shadow, 8px radius
class NeubrutalistDecorations {
  NeubrutalistDecorations._();

  /// Ensures any card/banner background stays 100% opaque so solid hard-offset
  /// shadows never bleed behind translucent colors.
  static Color opaqueSurface(Color? candidate, Brightness brightness) {
    final base = brightness == Brightness.light
        ? AppColors.lightSurface
        : AppColors.darkSurface;
    if (candidate == null || candidate.a == 0) return base;
    if (candidate.a < 1.0) return Color.alphaBlend(candidate, base);
    return candidate;
  }

  // ── Standard card ──
  static BoxDecoration standardCard({
    required Brightness brightness,
    Color? backgroundColor,
  }) {
    final isLight = brightness == Brightness.light;
    return BoxDecoration(
      color: opaqueSurface(backgroundColor, brightness),
      border: Border.all(
        color: isLight ? AppColors.lightBorder : AppColors.darkBorder,
        width: 2,
      ),
      borderRadius: BorderRadius.circular(12),
      boxShadow: [
        BoxShadow(
          color: isLight ? AppColors.lightShadow : AppColors.darkShadow.withValues(alpha: 0.5),
          offset: const Offset(4, 4),
        ),
      ],
    );
  }

  // ── Hero card (login card, dashboard balance, weekly growth) ──
  static BoxDecoration heroCard({
    required Brightness brightness,
    Color? backgroundColor,
  }) {
    final isLight = brightness == Brightness.light;
    return BoxDecoration(
      color: opaqueSurface(backgroundColor, brightness),
      border: Border.all(
        color: isLight ? AppColors.lightBorder : AppColors.darkBorder,
        width: 4,
      ),
      borderRadius: BorderRadius.circular(8),
      boxShadow: [
        BoxShadow(
          color: isLight ? AppColors.lightShadow : AppColors.darkShadow.withValues(alpha: 0.5),
          offset: const Offset(8, 8),
        ),
      ],
    );
  }

  // ── Pill badge (category pills, status badges) ──
  static BoxDecoration pillBadge({
    required Color color,
    Color? borderColor,
  }) {
    return BoxDecoration(
      color: color,
      border: borderColor != null
          ? Border.all(color: borderColor, width: 2)
          : null,
      borderRadius: BorderRadius.circular(100),
    );
  }

  // ── Input field ──
  static BoxDecoration inputField({
    required Brightness brightness,
  }) {
    final isLight = brightness == Brightness.light;
    return BoxDecoration(
      color: isLight ? AppColors.lightSurface : AppColors.darkSurface,
      border: Border.all(
        color: isLight ? AppColors.lightBorder : AppColors.darkBorder,
        width: 2,
      ),
      borderRadius: BorderRadius.circular(8),
    );
  }

  // ── Section card with colored background ──
  static BoxDecoration sectionCard({
    required Brightness brightness,
    required Color backgroundColor,
  }) {
    final isLight = brightness == Brightness.light;
    return BoxDecoration(
      color: opaqueSurface(backgroundColor, brightness),
      border: Border.all(
        color: isLight ? AppColors.lightBorder : AppColors.darkBorder,
        width: 2,
      ),
      borderRadius: BorderRadius.circular(12),
      boxShadow: [
        BoxShadow(
          color: isLight ? AppColors.lightShadow : AppColors.darkShadow.withValues(alpha: 0.5),
          offset: const Offset(4, 4),
        ),
      ],
    );
  }

  // ── Chart card (dashed border style via solid + smaller shadow) ──
  static BoxDecoration chartCard({
    required Brightness brightness,
  }) {
    final isLight = brightness == Brightness.light;
    return BoxDecoration(
      color: isLight ? AppColors.lightSurface : AppColors.darkSurface,
      border: Border.all(
        color: isLight
            ? AppColors.primary.withValues(alpha: 0.4)
            : AppColors.primary.withValues(alpha: 0.3),
        width: 2,
      ),
      borderRadius: BorderRadius.circular(12),
    );
  }
}
