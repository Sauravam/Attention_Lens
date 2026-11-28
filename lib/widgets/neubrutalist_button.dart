import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../theme/app_colors.dart';

/// Neubrutalist button variants.
/// 
/// - [NeubrutalistButton.primary] — black fill, white text (default)
/// - [NeubrutalistButton.secondary] — white fill, black border
/// - [NeubrutalistButton.accent] — pink fill, black text (Login only)
class NeubrutalistButton extends StatelessWidget {
  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final _ButtonVariant _variant;
  final bool fullWidth;

  const NeubrutalistButton.primary({
    super.key,
    required this.label,
    this.onPressed,
    this.icon,
    this.fullWidth = true,
  }) : _variant = _ButtonVariant.primary;

  const NeubrutalistButton.secondary({
    super.key,
    required this.label,
    this.onPressed,
    this.icon,
    this.fullWidth = true,
  }) : _variant = _ButtonVariant.secondary;

  const NeubrutalistButton.accent({
    super.key,
    required this.label,
    this.onPressed,
    this.icon,
    this.fullWidth = true,
  }) : _variant = _ButtonVariant.accent;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final isLight = brightness == Brightness.light;

    Color bgColor;
    Color textColor;
    Color borderColor;

    switch (_variant) {
      case _ButtonVariant.primary:
        bgColor = isLight ? AppColors.lightOnBackground : AppColors.darkOnBackground;
        textColor = isLight ? AppColors.lightSurface : AppColors.darkBackground;
        borderColor = isLight ? AppColors.lightBorder : AppColors.darkBorder;
      case _ButtonVariant.secondary:
        bgColor = isLight ? AppColors.lightSurface : AppColors.darkSurface;
        textColor = isLight ? AppColors.lightOnBackground : AppColors.darkOnBackground;
        borderColor = isLight ? AppColors.lightBorder : AppColors.darkBorder;
      case _ButtonVariant.accent:
        bgColor = AppColors.primary;
        textColor = AppColors.lightOnPrimary; // always black on pink
        borderColor = isLight ? AppColors.lightBorder : AppColors.darkBorder;
    }

    final child = Row(
      mainAxisSize: fullWidth ? MainAxisSize.max : MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (icon != null) ...[
          Icon(icon, color: textColor, size: 20),
          const SizedBox(width: 8),
        ],
        Text(
          label,
          style: GoogleFonts.spaceGrotesk(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: textColor,
            letterSpacing: 0.5,
          ),
        ),
      ],
    );

    return GestureDetector(
      onTap: onPressed,
      child: Container(
        width: fullWidth ? double.infinity : null,
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
        decoration: BoxDecoration(
          color: bgColor,
          border: Border.all(color: borderColor, width: 2),
          borderRadius: BorderRadius.circular(8),
          boxShadow: [
            BoxShadow(
              color: (isLight ? AppColors.lightShadow : AppColors.darkShadow).withValues(alpha: 0.8),
              offset: const Offset(4, 4),
            ),
          ],
        ),
        child: child,
      ),
    );
  }
}

enum _ButtonVariant { primary, secondary, accent }
