import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import '../theme/app_colors.dart';

/// Production-ready, null-safe Attention Lens eye emblem widget.
///
/// Features:
/// - Renders a crisp vector SVG eye (no raster blurring at any DPI)
/// - Auto-switches between dark/light SVG variants based on [ThemeData]
///   or explicit [isDark] override
/// - Circular clip with configurable [diameter]
/// - Optional accent [borderColor] ring (defaults to brand pink)
/// - Safe-zone padding so the eye stays visible under circular masks
///
/// Named constructors for common use-cases:
/// ```dart
/// AttentionLensLogo.small()    // 56 — nav / list items
/// AttentionLensLogo.medium()   // 96 — cards / tiles
/// AttentionLensLogo.large()    // 140 — splash / login hero
/// AttentionLensLogo.launcher() // 192 — no ring, for launcher icon preview
/// ```
class AttentionLensLogo extends StatelessWidget {
  /// Outer diameter of the circular widget in logical pixels.
  final double diameter;

  /// Padding between the SVG and the circular clip boundary.
  /// Increase to keep the eye well within the safe zone.
  final double padding;

  /// Width of the outer accent ring. Set to 0 to hide.
  final double borderWidth;

  /// Color of the outer accent ring. Defaults to brand pink.
  final Color? borderColor;

  /// Force a specific theme. When null, reads [Theme.of(context).brightness].
  final bool? isDark;

  const AttentionLensLogo({
    super.key,
    this.diameter = 96,
    this.padding = 8,
    this.borderWidth = 2.5,
    this.borderColor,
    this.isDark,
  });

  /// 56 × 56 — navigation bars, list tiles, compact headers.
  const AttentionLensLogo.small({super.key})
      : diameter = 56,
        padding = 6,
        borderWidth = 2,
        borderColor = null,
        isDark = null;

  /// 96 × 96 — cards, setting rows, mid-size placements.
  const AttentionLensLogo.medium({super.key})
      : diameter = 96,
        padding = 8,
        borderWidth = 2.5,
        borderColor = null,
        isDark = null;

  /// 140 × 140 — login hero, splash screen, onboarding.
  const AttentionLensLogo.large({super.key})
      : diameter = 140,
        padding = 12,
        borderWidth = 3,
        borderColor = null,
        isDark = null;

  /// 192 × 192 — launcher icon preview, no border ring.
  const AttentionLensLogo.launcher({super.key})
      : diameter = 192,
        padding = 16,
        borderWidth = 0,
        borderColor = null,
        isDark = null;

  @override
  Widget build(BuildContext context) {
    final dark = isDark ?? (Theme.of(context).brightness == Brightness.dark);
    final asset = dark
        ? 'assets/icons/logo_eye_dark.svg'
        : 'assets/icons/logo_eye_light.svg';


    final ring = borderColor ?? AppColors.primary;
    final innerSize = diameter - (borderWidth * 2);

    Widget eye = SvgPicture.asset(
      asset,
      width: innerSize,
      height: innerSize,
      fit: BoxFit.contain,
      semanticsLabel: 'Attention Lens logo',
    );

    // Apply safe-zone padding so the eye is not clipped by circular masks
    if (padding > 0) {
      eye = Padding(padding: EdgeInsets.all(padding), child: eye);
    }

    // Transparent circular clip — SVG has no background, floats over parent
    Widget circle = ClipOval(
      child: SizedBox(
        width: innerSize,
        height: innerSize,
        child: eye,
      ),
    );

    // Accent ring
    if (borderWidth > 0) {
      circle = Container(
        width: diameter,
        height: diameter,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: ring, width: borderWidth),
          // Hard Neubrutalist shadow
          boxShadow: [
            BoxShadow(
              color: ring.withValues(alpha: 0.4),
              offset: const Offset(3, 3),
              blurRadius: 0,
            ),
          ],
        ),
        child: circle,
      );
    }

    return circle;
  }
}
