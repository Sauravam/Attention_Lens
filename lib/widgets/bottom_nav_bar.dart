import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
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
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              _NavItem(
                icon: Icons.grid_view_rounded,
                label: 'DASHBOARD',
                isActive: currentIndex == 0,
                inactiveColor: inactiveColor,
                onTap: () => onTap(0),
              ),
              _NavItem(
                icon: Icons.receipt_long_outlined,
                label: 'STATEMENT',
                isActive: currentIndex == 1,
                inactiveColor: inactiveColor,
                onTap: () => onTap(1),
              ),
              // Center Timer FAB
              _TimerFab(
                isActive: currentIndex == 2,
                onTap: () => onTap(2),
                brightness: brightness,
              ),
              _NavItem(
                icon: Icons.show_chart,
                label: 'INSIGHTS',
                isActive: currentIndex == 3,
                inactiveColor: inactiveColor,
                onTap: () => onTap(3),
              ),
              _NavItem(
                icon: Icons.settings_outlined,
                label: 'SETTINGS',
                isActive: currentIndex == 4,
                inactiveColor: inactiveColor,
                onTap: () => onTap(4),
              ),
            ],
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
  final VoidCallback onTap;

  const _NavItem({
    required this.icon,
    required this.label,
    required this.isActive,
    required this.inactiveColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = isActive ? AppColors.primary : inactiveColor;
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: SizedBox(
        width: 64,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: color, size: 22),
            const SizedBox(height: 4),
            Text(
              label,
              style: GoogleFonts.spaceGrotesk(
                fontSize: 9,
                fontWeight: isActive ? FontWeight.w700 : FontWeight.w500,
                color: color,
                letterSpacing: 0.5,
              ),
              overflow: TextOverflow.ellipsis,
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

  const _TimerFab({
    required this.isActive,
    required this.onTap,
    required this.brightness,
  });

  @override
  Widget build(BuildContext context) {
    final isLight = brightness == Brightness.light;
    return GestureDetector(
      onTap: onTap,
      child: Transform.translate(
        offset: const Offset(0, -14),
        child: Container(
          width: 56,
          height: 56,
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
            size: 26,
          ),
        ),
      ),
    );
  }
}
