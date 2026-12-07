import 'package:flutter/material.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';

enum StatusBannerTone { info, warning, success, danger, accent }

/// Opaque, WCAG-accessible Neubrutalist status/information banner.
///
/// Guarantees no dark shadow bleed-through by strictly using paired opaque
/// semantic surface/text/border colors.
class StatusBanner extends StatelessWidget {
  final StatusBannerTone tone;
  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;

  const StatusBanner({
    super.key,
    required this.tone,
    required this.icon,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final isLight = brightness == Brightness.light;
    final (bg, fg, border) = _tokens(tone, brightness);

    final content = Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: border, width: 2),
        boxShadow: [
          BoxShadow(
            color: isLight ? AppColors.lightShadow : AppColors.darkShadow,
            offset: const Offset(3, 3),
          ),
        ],
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: isLight
                  ? Colors.white.withValues(alpha: 0.72)
                  : const Color(0xFF18181B),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: border, width: 1.5),
            ),
            child: Icon(icon, color: border, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: AppTypography.spaceGrotesk(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: fg,
                    height: 1.25,
                  ),
                ),
                if (subtitle != null && subtitle!.trim().isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    subtitle!,
                    style: AppTypography.spaceGrotesk(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: fg,
                      height: 1.35,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: 10),
            trailing!,
          ],
        ],
      ),
    );

    if (onTap == null) return content;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: content,
      ),
    );
  }

  static (Color bg, Color fg, Color border) _tokens(
    StatusBannerTone tone,
    Brightness b,
  ) {
    switch (tone) {
      case StatusBannerTone.info:
        return (
          AppColors.surfaceInfo(b),
          AppColors.onSurfaceInfo(b),
          AppColors.borderInfo(b),
        );
      case StatusBannerTone.warning:
        return (
          AppColors.surfaceWarning(b),
          AppColors.onSurfaceWarning(b),
          AppColors.borderWarning(b),
        );
      case StatusBannerTone.success:
        return (
          AppColors.surfaceSuccess(b),
          AppColors.onSurfaceSuccess(b),
          AppColors.borderSuccess(b),
        );
      case StatusBannerTone.danger:
        return (
          AppColors.surfaceDanger(b),
          AppColors.onSurfaceDanger(b),
          AppColors.borderDanger(b),
        );
      case StatusBannerTone.accent:
        return (
          AppColors.surfaceAccent(b),
          AppColors.onSurfaceAccent(b),
          AppColors.borderAccent(b),
        );
    }
  }
}
