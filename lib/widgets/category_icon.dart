import 'package:flutter/material.dart';
import '../theme/app_colors.dart';

/// Colored square badge with a Material icon inside.
/// Used in Dashboard wallets, Statement transfers, Insights breakdown,
/// and Budget Planner category cards.
class CategoryIcon extends StatelessWidget {
  final IconData icon;
  final Color color;
  final double size;

  const CategoryIcon({
    super.key,
    required this.icon,
    required this.color,
    this.size = 44,
  });

  /// Factory constructors for known categories.
  factory CategoryIcon.deepWork({double size = 44}) => CategoryIcon(
        icon: Icons.psychology_outlined,
        color: AppColors.categoryDeepWork,
        size: size,
      );

  factory CategoryIcon.social({double size = 44}) => CategoryIcon(
        icon: Icons.chat_bubble_outline,
        color: AppColors.categorySocial,
        size: size,
      );

  factory CategoryIcon.learning({double size = 44}) => CategoryIcon(
        icon: Icons.school_outlined,
        color: AppColors.categoryLearning,
        size: size,
      );

  factory CategoryIcon.utility({double size = 44}) => CategoryIcon(
        icon: Icons.build_outlined,
        color: AppColors.categoryUtility,
        size: size,
      );

  factory CategoryIcon.entertainment({double size = 44}) => CategoryIcon(
        icon: Icons.play_circle_outline,
        color: AppColors.categoryEntertainment,
        size: size,
      );

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final isLight = brightness == Brightness.light;

    final bgColor = Color.alphaBlend(
      color.withValues(alpha: isLight ? 0.16 : 0.24),
      isLight ? AppColors.lightSurface : AppColors.darkSurface,
    );
    final iconFg = AppColors.accessibleColorForRaw(color, brightness);

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isLight ? AppColors.lightBorder : AppColors.darkBorder,
          width: 1.5,
        ),
      ),
      child: Icon(
        icon,
        color: iconFg,
        size: size * 0.5,
      ),
    );
  }
}
