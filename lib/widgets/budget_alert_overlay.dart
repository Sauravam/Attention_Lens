import 'package:flutter/material.dart';
import '../theme/app_typography.dart';
import '../theme/app_colors.dart';
import 'app_icon.dart';

/// Full-screen modal overlay shown once in-app when a category exceeds its
/// daily budget. Uses present-tense copy, crisp static contrast, and 140ms fade.
class BudgetAlertOverlay extends StatelessWidget {
  final String categoryName;
  final String categoryId;
  final int overspentMinutes;
  final int allocatedMinutes;
  final int spentMinutes;
  final String? packageId;
  final String? appName;
  final String suggestion;
  final VoidCallback onDismiss;
  final VoidCallback onViewBudget;

  const BudgetAlertOverlay({
    super.key,
    required this.categoryName,
    required this.categoryId,
    required this.overspentMinutes,
    this.allocatedMinutes = 0,
    this.spentMinutes = 0,
    this.packageId,
    this.appName,
    required this.suggestion,
    required this.onDismiss,
    required this.onViewBudget,
  });

  /// Show as a modal route over the current screen.
  static Future<void> show(
    BuildContext context, {
    required String categoryName,
    required String categoryId,
    required int overspentMinutes,
    int allocatedMinutes = 0,
    int spentMinutes = 0,
    String? packageId,
    String? appName,
    required String suggestion,
    required VoidCallback onViewBudget,
  }) {
    return showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Budget Alert',
      barrierColor: Colors.black87,
      transitionDuration: const Duration(milliseconds: 140),
      transitionBuilder: (ctx, anim, _, child) => FadeTransition(
        opacity: CurvedAnimation(parent: anim, curve: Curves.easeOut),
        child: child,
      ),
      pageBuilder: (ctx, anim1, anim2) => BudgetAlertOverlay(
        categoryName: categoryName,
        categoryId: categoryId,
        overspentMinutes: overspentMinutes,
        allocatedMinutes: allocatedMinutes,
        spentMinutes: spentMinutes,
        packageId: packageId,
        appName: appName,
        suggestion: suggestion,
        onDismiss: () => Navigator.of(ctx).pop(),
        onViewBudget: () {
          Navigator.of(ctx).pop();
          onViewBudget();
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final (icon, catColor) = _visuals(categoryId);
    final isLight = Theme.of(context).brightness == Brightness.light;
    final cardBg = isLight ? AppColors.lightSurface : AppColors.darkSurface;
    final borderCol = isLight ? AppColors.lightBorder : AppColors.darkBorder;
    final textPrimary =
        isLight ? AppColors.lightOnBackground : AppColors.darkOnBackground;
    final textSecondary =
        isLight ? AppColors.lightSubtext : AppColors.darkSubtext;
    final errFg = isLight ? const Color(0xFFB91C1C) : const Color(0xFFFCA5A5);
    final errBg = isLight ? const Color(0xFFFEE2E2) : const Color(0xFF3B1518);
    final aiBg = isLight ? const Color(0xFFFDF2FA) : const Color(0xFF281825);
    final aiAccentText =
        isLight ? const Color(0xFF831843) : const Color(0xFFFBCFE8);

    final summaryLine = allocatedMinutes > 0
        ? "You're ${overspentMinutes}m over your ${allocatedMinutes}m $categoryName budget."
        : "You've used ${spentMinutes > 0 ? spentMinutes : overspentMinutes}m on $categoryName today (0m limit).";

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: cardBg,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: borderCol, width: 2),
                  boxShadow: [
                    BoxShadow(
                      color: isLight
                          ? AppColors.lightShadow
                          : AppColors.darkShadow,
                      offset: const Offset(4, 4),
                    ),
                  ],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.primary,
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: AppColors.lightBorder, width: 1.5),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(icon, color: AppColors.lightOnPrimary, size: 16),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              '${categoryName.toUpperCase()} • BUDGET OVERDRAWN',
                              style: AppTypography.spaceGrotesk(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                color: AppColors.lightOnPrimary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    if (packageId != null && packageId!.trim().isNotEmpty) ...[
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          AppIcon(
                            packageId: packageId!,
                            appLabel: appName ?? packageId!,
                            categoryId: categoryId,
                            size: 36,
                          ),
                          if (appName != null && appName!.trim().isNotEmpty) ...[
                            const SizedBox(width: 10),
                            Flexible(
                              child: Text(
                                appName!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppTypography.spaceGrotesk(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w800,
                                  color: textPrimary,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 12),
                    ],
                    Text(
                      'Budget Overdrawn',
                      textAlign: TextAlign.center,
                      style: AppTypography.spaceGrotesk(
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        color: textPrimary,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      decoration: BoxDecoration(
                        color: errBg,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: errFg, width: 1.5),
                      ),
                      child: Text(
                        summaryLine,
                        textAlign: TextAlign.center,
                        style: AppTypography.spaceGrotesk(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: errFg,
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: aiBg,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: catColor, width: 1.5),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(Icons.psychology_outlined,
                                  color: aiAccentText, size: 18),
                              const SizedBox(width: 6),
                              Text(
                                'NEXT STEP',
                                style: AppTypography.spaceGrotesk(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 1.0,
                                  color: aiAccentText,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(
                            suggestion,
                            style: AppTypography.spaceGrotesk(
                              fontSize: 14,
                              height: 1.45,
                              color: textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),
                    Row(
                      children: [
                        Expanded(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 48),
                            child: OutlinedButton(
                              onPressed: onDismiss,
                              style: OutlinedButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 12,
                                ),
                                side: BorderSide(color: borderCol, width: 1.5),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                              child: Text(
                                'Got it',
                                style: AppTypography.spaceGrotesk(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                  color: textPrimary,
                                  height: 1.2,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(minHeight: 48),
                            child: ElevatedButton(
                              onPressed: onViewBudget,
                              style: ElevatedButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 12,
                                ),
                                backgroundColor: AppColors.primary,
                                foregroundColor: AppColors.lightOnPrimary,
                                side: const BorderSide(
                                  color: AppColors.lightBorder,
                                  width: 1.5,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                elevation: 0,
                              ),
                              child: Text(
                                'Edit Budget',
                                style: AppTypography.spaceGrotesk(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w800,
                                  color: AppColors.lightOnPrimary,
                                  height: 1.2,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  static (IconData, Color) _visuals(String catId) {
    return switch (catId) {
      'deep_work'     => (Icons.psychology_outlined,    AppColors.categoryDeepWork),
      'social'        => (Icons.chat_bubble_outline,    AppColors.categorySocial),
      'entertainment' => (Icons.play_circle_outline,    AppColors.categoryEntertainment),
      'learning'      => (Icons.school_outlined,        AppColors.categoryLearning),
      _               => (Icons.build_outlined,         AppColors.categoryUtility),
    };
  }
}
