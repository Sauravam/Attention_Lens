import 'package:flutter/material.dart';
import '../theme/app_typography.dart';
import '../theme/app_colors.dart';

/// Sub-page header with back arrow, brand name, and page title.
/// Used on Settings sub-screens (Account, Notifications) and Budget Planner.
class SubPageHeader extends StatelessWidget {
  final String pageTitle;
  final VoidCallback? onBack;

  const SubPageHeader({
    super.key,
    required this.pageTitle,
    this.onBack,
  });

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final isLight = brightness == Brightness.light;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      child: Row(
        children: [
          // Back arrow
          GestureDetector(
            onTap: onBack ?? () => Navigator.of(context).pop(),
            child: Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: isLight ? AppColors.lightSurface : AppColors.darkSurface,
                shape: BoxShape.circle,
                border: Border.all(
                  color: isLight ? AppColors.lightBorder : AppColors.darkBorder,
                  width: 2,
                ),
              ),
              child: Icon(
                Icons.arrow_back,
                color: isLight ? AppColors.lightOnBackground : AppColors.darkOnBackground,
                size: 20,
              ),
            ),
          ),
          const SizedBox(width: 12),

          // Brand name
          Flexible(
            fit: FlexFit.loose,
            flex: 4,
            child: Text(
              'Attention Lens',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTypography.spaceGrotesk(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: isLight ? AppColors.lightOnBackground : AppColors.darkOnBackground,
              ),
            ),
          ),

          const SizedBox(width: 8),

          // Page title
          Expanded(
            flex: 5,
            child: Text(
              pageTitle.toUpperCase(),
              textAlign: TextAlign.end,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: AppTypography.spaceGrotesk(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: isLight ? AppColors.lightSubtext : AppColors.darkSubtext,
                letterSpacing: 0.5,
                height: 1.15,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
