import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../theme/app_colors.dart';
import '../theme/theme_provider.dart';
import 'app_logo.dart';

/// Shared header bar used on Dashboard, Statement, Insights.
/// 
/// Layout: [Logo badge] [Title] ... [Moon/Sun toggle] [Avatar circle]
class AppHeader extends ConsumerWidget {
  final String title;
  final VoidCallback? onAvatarTap;

  const AppHeader({
    super.key,
    required this.title,
    this.onAvatarTap,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeMode = ref.watch(themeProvider);
    final themeNotifier = ref.read(themeProvider.notifier);
    final brightness = Theme.of(context).brightness;
    final isLight = brightness == Brightness.light;
    final textTheme = Theme.of(context).textTheme;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      child: Row(
        children: [
          // Logo badge
          const AppLogo.small(),
          const SizedBox(width: 10),

          // Title
          Text(
            title,
            style: textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),

          const Spacer(),

          // Moon/Sun toggle
          GestureDetector(
            onTap: () => themeNotifier.toggleTheme(),
            child: Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: isLight ? AppColors.lightOnBackground : AppColors.darkSurfaceElevated,
                shape: BoxShape.circle,
              ),
              child: Icon(
                themeMode == ThemeMode.dark
                    ? Icons.wb_sunny_outlined
                    : Icons.dark_mode_outlined,
                color: isLight ? AppColors.lightSurface : AppColors.darkOnBackground,
                size: 20,
              ),
            ),
          ),
          const SizedBox(width: 10),

          // Avatar circle
          GestureDetector(
            onTap: onAvatarTap,
            child: Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: AppColors.primary.withValues(alpha: 0.2),
                shape: BoxShape.circle,
                border: Border.all(
                  color: isLight ? AppColors.lightBorder : AppColors.darkBorder,
                  width: 2,
                ),
              ),
              child: Icon(
                Icons.person_outline,
                color: isLight ? AppColors.lightOnBackground : AppColors.darkOnBackground,
                size: 20,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
