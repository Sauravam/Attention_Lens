import 'package:flutter/material.dart';
import '../theme/app_typography.dart';
import '../theme/app_colors.dart';

/// 5-tab bottom navigation bar with a raised Timer FAB in the center.
/// 
/// Destinations: Dashboard, Statement, Timer (center FAB), Insights, Settings.
/// Active tab = pink text. Timer FAB is a raised circular button with pink ring.
class AppBottomNavBar extends StatelessWidget {
  final int currentIndex;
  final ValueChanged<int> onTap;

  const AppBottomNavBar({
    super.key,
    required this.currentIndex,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final isLight = brightness == Brightness.light;
    final bgColor = isLight ? AppColors.lightSurface : AppColors.darkSurface;
    final borderColor = isLight ? AppColors.lightBorder : AppColors.darkBorder;
    final inactiveColor = isLight ? AppColors.lightSubtext : AppColors.darkSubtext;

    return Container(
      decoration: BoxDecoration(
        color: bgColor,
        border: Border(
          top: BorderSide(color: borderColor, width: 1),
        ),
      ),
      child: SafeArea(
        child: SizedBox(
          height: 70,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final narrow = constraints.maxWidth < 320;
              return Row(
                children: [
                  Expanded(
                    child: _NavItem(
                      icon: Icons.grid_view_rounded,
                      label: narrow ? 'HOME' : 'DASHBOARD',
                      isActive: currentIndex == 0,
                      inactiveColor: inactiveColor,
                      compact: narrow,
                      onTap: () => onTap(0),
                    ),
                  ),
                  Expanded(
                    child: _NavItem(
                      icon: Icons.receipt_long_outlined,
                      label: narrow ? 'LEDGER' : 'STATEMENT',
                      isActive: currentIndex == 1,
                      inactiveColor: inactiveColor,
                      compact: narrow,
                      onTap: () => onTap(1),
                    ),
                  ),
                  _TimerFab(
                    isActive: currentIndex == 2,
                    onTap: () => onTap(2),
                    brightness: brightness,
                    compact: narrow,
                  ),
                  Expanded(
                    child: _NavItem(
                      icon: Icons.show_chart,
                      label: 'INSIGHTS',
                      isActive: currentIndex == 3,
                      inactiveColor: inactiveColor,
                      compact: narrow,
                      onTap: () => onTap(3),
                    ),
                  ),
                  Expanded(
                    child: _NavItem(
                      icon: Icons.settings_outlined,
                      label: narrow ? 'CONFIG' : 'SETTINGS',
                      isActive: currentIndex == 4,
                      inactiveColor: inactiveColor,
                      compact: narrow,
                      onTap: () => onTap(4),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool isActive;
  final Color inactiveColor;
  final bool compact;
  final VoidCallback onTap;

  const _NavItem({
    required this.icon,
    required this.label,
    required this.isActive,
    required this.inactiveColor,
    this.compact = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final color = isActive ? AppColors.accentText(brightness) : inactiveColor;
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 140),
              width: isActive ? 20 : 0,
              height: 3,
              margin: const EdgeInsets.only(bottom: 3),
              decoration: BoxDecoration(
                color: color,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            Icon(icon, color: color, size: compact ? 20 : 22),
            const SizedBox(height: 2),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                label,
                maxLines: 1,
                softWrap: false,
                style: AppTypography.spaceGrotesk(
                  fontSize: compact ? 10 : 12,
                  fontWeight: isActive ? FontWeight.w700 : FontWeight.w600,
                  color: color,
                  letterSpacing: compact ? 0.1 : 0.3,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TimerFab extends StatelessWidget {
  final bool isActive;
  final VoidCallback onTap;
  final Brightness brightness;
  final bool compact;

  const _TimerFab({
    required this.isActive,
    required this.onTap,
    required this.brightness,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final isLight = brightness == Brightness.light;
    final size = compact ? 46.0 : 56.0;
    return GestureDetector(
      onTap: onTap,
      child: Transform.translate(
        offset: Offset(0, compact ? -10 : -14),
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: isLight ? AppColors.lightOnBackground : AppColors.darkOnBackground,
            shape: BoxShape.circle,
            border: Border.all(
              color: AppColors.primary,
              width: 3,
            ),
            boxShadow: [
              BoxShadow(
                color: AppColors.primary.withValues(alpha: 0.3),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Icon(
            Icons.timer_outlined,
            color: isLight ? AppColors.lightSurface : AppColors.darkBackground,
            size: compact ? 22 : 26,
          ),
        ),
      ),
    );
  }
}
