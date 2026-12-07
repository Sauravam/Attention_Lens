import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../theme/app_colors.dart';
import '../theme/theme_provider.dart';
import 'app_logo.dart';
import 'profile_avatar_button.dart';

/// Shared header bar used on Dashboard, Statement, Insights, and Settings.
///
/// Layout: [Logo badge] [Title] ... [Moon/Sun toggle (>=48dp)] [ProfileAvatarButton (>=48dp)]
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
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(
        children: [
          const SizedBox(width: 4),
          // Logo badge
          const AppLogo.small(),
          const SizedBox(width: 10),

          // Title
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: textTheme.headlineSmall?.copyWith(
                fontWeight: FontWeight.w700,
              ),
            ),
          ),

          const SizedBox(width: 4),

          // Moon/Sun toggle (>= 48dp accessible hit target)
          Semantics(
            button: true,
            label: themeMode == ThemeMode.dark
                ? 'Switch to light theme'
                : 'Switch to dark theme',
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: () => themeNotifier.toggleTheme(),
              child: SizedBox(
                width: 48,
                height: 48,
                child: Center(
                  child: Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: isLight
                          ? AppColors.lightOnBackground
                          : AppColors.darkSurfaceElevated,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      themeMode == ThemeMode.dark
                          ? Icons.wb_sunny_outlined
                          : Icons.dark_mode_outlined,
                      color: isLight
                          ? AppColors.lightSurface
                          : AppColors.darkOnBackground,
                      size: 20,
                    ),
                  ),
                ),
              ),
            ),
          ),

          // Working profile avatar button (>= 48dp accessible hit target)
          ProfileAvatarButton(onTap: onAvatarTap),
        ],
      ),
    );
  }
}
