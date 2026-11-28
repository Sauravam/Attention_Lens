import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../providers/auth_provider.dart';
import '../../theme/app_colors.dart';
import '../../theme/neubrutalist_decorations.dart';
import '../../theme/theme_provider.dart';
import '../../widgets/app_header.dart';
import '../../widgets/app_logo.dart';

/// Settings screen — app configuration hub.
///
/// Sections: Profile, Preferences, Parental Controls, Account, About.
class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final brightness = Theme.of(context).brightness;
    final isLight = brightness == Brightness.light;
    final themeMode = ref.watch(themeProvider);
    final themeNotifier = ref.read(themeProvider.notifier);
    final profile = ref.watch(currentProfileProvider);

    return Scaffold(
      backgroundColor: isLight ? AppColors.lightBackground : AppColors.darkBackground,
      body: SafeArea(
        child: CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: AppHeader(title: 'Settings'),
            ),

            // ── Profile card ──
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
                child: GestureDetector(
                  onTap: () => context.push('/settings/account'),
                  child: Container(
                    padding: const EdgeInsets.all(20),
                    decoration: NeubrutalistDecorations.heroCard(brightness: brightness),
                    child: Row(
                      children: [
                        // Avatar
                        Container(
                          width: 56,
                          height: 56,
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
                            size: 28,
                          ),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                profile?.name ?? 'Attention Lens User',
                                style: GoogleFonts.spaceGrotesk(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w800,
                                  color: isLight
                                      ? AppColors.lightOnBackground
                                      : AppColors.darkOnBackground,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Row(
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: AppColors.nudgeYellow,
                                      borderRadius: BorderRadius.circular(4),
                                      border: Border.all(color: AppColors.lightBorder, width: 1),
                                    ),
                                    child: Text(
                                      'LVL 42',
                                      style: GoogleFonts.spaceGrotesk(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w800,
                                        color: AppColors.lightOnBackground,
                                        letterSpacing: 0.5,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: AppColors.primary.withValues(alpha: 0.2),
                                      borderRadius: BorderRadius.circular(4),
                                      border: Border.all(color: AppColors.primary, width: 1),
                                    ),
                                    child: Text(
                                      'PRO',
                                      style: GoogleFonts.spaceGrotesk(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w800,
                                        color: AppColors.primary,
                                        letterSpacing: 0.5,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        Icon(
                          Icons.chevron_right,
                          color: isLight ? AppColors.lightSubtext : AppColors.darkSubtext,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),

            // ── Preferences section ──
            _SectionHeader(label: 'PREFERENCES', isLight: isLight),

            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Container(
                  decoration: NeubrutalistDecorations.standardCard(brightness: brightness),
                  child: Column(
                    children: [
                      _SettingsTile(
                        icon: themeMode == ThemeMode.dark
                            ? Icons.wb_sunny_outlined
                            : Icons.dark_mode_outlined,
                        label: 'Dark Mode',
                        trailing: Switch(
                          value: themeMode == ThemeMode.dark,
                          onChanged: (_) => themeNotifier.toggleTheme(),
                        ),
                        isLight: isLight,
                        showDivider: true,
                      ),
                      _SettingsTile(
                        icon: Icons.notifications_outlined,
                        label: 'Notifications',
                        trailing: Icon(
                          Icons.chevron_right,
                          color: isLight ? AppColors.lightSubtext : AppColors.darkSubtext,
                        ),
                        onTap: () => context.push('/settings/notifications'),
                        isLight: isLight,
                        showDivider: true,
                      ),
                      _SettingsTile(
                        icon: Icons.timer_outlined,
                        label: 'Attention Limits',
                        trailing: Icon(
                          Icons.chevron_right,
                          color: isLight ? AppColors.lightSubtext : AppColors.darkSubtext,
                        ),
                        onTap: () => context.push('/budget/edit'),
                        isLight: isLight,
                        showDivider: false,
                      ),
                    ],
                  ),
                ),
              ),
            ),

            // ── Parental controls section ──
            _SectionHeader(label: 'FAMILY', isLight: isLight),

            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Container(
                  decoration: NeubrutalistDecorations.standardCard(brightness: brightness),
                  child: _SettingsTile(
                    icon: Icons.family_restroom_outlined,
                    label: 'Parental Controls',
                    trailing: Icon(
                      Icons.chevron_right,
                      color: isLight ? AppColors.lightSubtext : AppColors.darkSubtext,
                    ),
                    onTap: () => context.push('/settings/parental'),
                    isLight: isLight,
                    showDivider: false,
                  ),
                ),
              ),
            ),

            // ── Account section ──
            _SectionHeader(label: 'ACCOUNT', isLight: isLight),

            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Container(
                  decoration: NeubrutalistDecorations.standardCard(brightness: brightness),
                  child: Column(
                    children: [
                      _SettingsTile(
                        icon: Icons.person_outline,
                        label: 'Account Details',
                        trailing: Icon(
                          Icons.chevron_right,
                          color: isLight ? AppColors.lightSubtext : AppColors.darkSubtext,
                        ),
                        onTap: () => context.push('/settings/account'),
                        isLight: isLight,
                        showDivider: true,
                      ),
                       _SettingsTile(
                         icon: Icons.logout,
                         label: 'Sign Out',
                         labelColor: AppColors.error,
                         trailing: const SizedBox.shrink(),
                         onTap: () async {
                           await ref.read(authActionsProvider).signOut();
                           // GoRouter redirect guard will push to /login
                         },
                         isLight: isLight,
                         showDivider: false,
                       ),
                    ],
                  ),
                ),
              ),
            ),

            // ── About ──
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 32, 20, 0),
                child: Column(
                  children: [
                    const AppLogo.medium(),
                    const SizedBox(height: 8),
                    Text(
                      'Attention Lens',
                      style: GoogleFonts.spaceGrotesk(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: isLight ? AppColors.lightOnBackground : AppColors.darkOnBackground,
                      ),
                    ),
                    Text(
                      'v1.0.42 • Spend your time wisely',
                      style: GoogleFonts.spaceGrotesk(
                        fontSize: 12,
                        color: isLight ? AppColors.lightSubtext : AppColors.darkSubtext,
                      ),
                    ),
                  ],
                ),
              ),
            ),

            const SliverToBoxAdapter(child: SizedBox(height: 32)),
          ],
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String label;
  final bool isLight;

  const _SectionHeader({required this.label, required this.isLight});

  @override
  Widget build(BuildContext context) {
    return SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 24, 20, 8),
        child: Text(
          label,
          style: GoogleFonts.spaceGrotesk(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.5,
            color: isLight ? AppColors.lightSubtext : AppColors.darkSubtext,
          ),
        ),
      ),
    );
  }
}

class _SettingsTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color? labelColor;
  final Widget trailing;
  final VoidCallback? onTap;
  final bool isLight;
  final bool showDivider;

  const _SettingsTile({
    required this.icon,
    required this.label,
    this.labelColor,
    required this.trailing,
    this.onTap,
    required this.isLight,
    required this.showDivider,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            child: Row(
              children: [
                Icon(
                  icon,
                  color: labelColor ??
                      (isLight ? AppColors.lightOnBackground : AppColors.darkOnBackground),
                  size: 22,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(
                    label,
                    style: GoogleFonts.spaceGrotesk(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: labelColor ??
                          (isLight ? AppColors.lightOnBackground : AppColors.darkOnBackground),
                    ),
                  ),
                ),
                trailing,
              ],
            ),
          ),
        ),
        if (showDivider)
          Divider(
            height: 1,
            indent: 52,
            color: isLight ? AppColors.lightBorder : AppColors.darkBorder,
          ),
      ],
    );
  }
}
