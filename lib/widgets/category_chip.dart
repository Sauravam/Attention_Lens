import 'package:flutter/material.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';

/// Shared accessible pill/chip for category allocations, durations, and tags.
/// Uses opaque paired category tints and accessible `>= 4.5:1` foreground text.
class CategoryChip extends StatelessWidget {
  final String categoryId;
  final String label;
  final IconData? icon;
  final bool dense;

  const CategoryChip({
    super.key,
    required this.categoryId,
    required this.label,
    this.icon,
    this.dense = false,
  });

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final bg = AppColors.categorySurfaceColor(categoryId, brightness);
    final fg = AppColors.categoryTextColor(categoryId, brightness);
    final border = AppColors.categoryBorderColor(categoryId, brightness);

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: dense ? 8 : 10,
        vertical: dense ? 3 : 5,
      ),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(100),
        border: Border.all(color: border, width: 1.5),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: dense ? 13 : 15, color: fg),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: AppTypography.spaceGrotesk(
              fontSize: dense ? 12 : 13,
              fontWeight: FontWeight.w700,
              color: fg,
            ),
          ),
        ],
      ),
    );
  }
}
