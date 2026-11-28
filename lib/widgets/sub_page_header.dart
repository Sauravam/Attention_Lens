import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../theme/app_colors.dart';

/// Sub-page header with back arrow, brand name, and page title.
/// Used on Settings sub-screens (Account, Notifications, Parental Controls).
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
          Text(
            'Attention Lens',
            style: GoogleFonts.spaceGrotesk(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: isLight ? AppColors.lightOnBackground : AppColors.darkOnBackground,
            ),
          ),

          const Spacer(),

          // Page title
          Text(
            pageTitle.toUpperCase(),
            style: GoogleFonts.spaceGrotesk(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: isLight ? AppColors.lightSubtext : AppColors.darkSubtext,
              letterSpacing: 1.0,
            ),
          ),
        ],
      ),
    );
  }
}
