import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../theme/app_typography.dart';
import '../../providers/accessibility_provider.dart';
import '../../providers/allowed_apps_provider.dart';
import '../../providers/auth_provider.dart';
import '../../providers/insights_provider.dart';
import '../../providers/notification_prefs_provider.dart';
import '../../providers/protection_mode_provider.dart';
import '../../providers/timer_provider.dart' show sharedPreferencesProvider;
import '../../providers/usage_provider.dart';
import '../../router/app_router.dart';
import '../../services/budget_rules_service.dart';
import '../../services/enforcement_snapshot_service.dart';
import '../../services/local_db_service.dart';
import '../../services/protection_policy.dart';
import '../../theme/app_colors.dart';
import '../../theme/neubrutalist_decorations.dart';
import '../../theme/theme_provider.dart';
import '../../widgets/app_header.dart';
import '../../widgets/app_logo.dart';
import '../../widgets/export_import_dialogs.dart';
import '../../widgets/profile_avatar_button.dart';
import 'permissions_protection_screen.dart'
    show toggleProtectionFeatureWithGuard;

/// Settings screen — app configuration hub.
///
/// Sections: Profile, Preferences, Account, About.
class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final brightness = Theme.of(context).brightness;
    final isLight = brightness == Brightness.light;
    final themeMode = ref.watch(themeProvider);
    final themeNotifier = ref.read(themeProvider.notifier);
    final profile = ref.watch(currentProfileProvider);
    final notifPrefs = ref.watch(notificationPrefsProvider);
    final accAsync = ref.watch(accessibilityEnabledProvider);
    final accEnabled = accAsync.valueOrNull ?? false;
    final modeState = ref.watch(protectionModeProvider);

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
                        ProfileAvatarGraphic(
                          profile: profile,
                          size: 56,
                          brightness: brightness,
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                profile?.name ?? 'Attention Lens User',
                                style: AppTypography.spaceGrotesk(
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
                                      style: AppTypography.spaceGrotesk(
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
                                      color: AppColors.surfaceAccent(brightness),
                                      borderRadius: BorderRadius.circular(4),
                                      border: Border.all(
                                        color: AppColors.borderAccent(brightness),
                                        width: 1,
                                      ),
                                    ),
                                    child: Text(
                                      'PRO',
                                      style: AppTypography.spaceGrotesk(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w800,
                                        color: AppColors.accentText(brightness),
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
                        showDivider: true,
                      ),
                      _SettingsTile(
                        icon: Icons.security_rounded,
                        label: 'Permissions & Protection (${modeState.isPaymentModeActive ? 'Payment Mode' : (modeState.mode.shortLabel == 'Basic' ? 'Basic Mode' : (accEnabled ? 'Active' : 'Action Needed'))})',
                        trailing: Icon(
                          Icons.chevron_right,
                          color: isLight ? AppColors.lightSubtext : AppColors.darkSubtext,
                        ),
                        onTap: () => context.push('/settings/permissions-protection'),
                        isLight: isLight,
                        showDivider: true,
                      ),
                      _SettingsTile(
                        icon: Icons.layers_outlined,
                        label: 'Overlay background & sound',
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              notifPrefs.overlayBackgroundStyle == 'no_dim'
                                  ? 'No dim'
                                  : (notifPrefs.overlayBackgroundStyle == 'dark'
                                      ? 'Dark'
                                      : 'Light dim'),
                              style: AppTypography.spaceGrotesk(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: isLight
                                    ? AppColors.lightSubtext
                                    : AppColors.darkSubtext,
                              ),
                            ),
                            const SizedBox(width: 4),
                            Icon(
                              Icons.chevron_right,
                              color: isLight
                                  ? AppColors.lightSubtext
                                  : AppColors.darkSubtext,
                            ),
                          ],
                        ),
                        onTap: () => context.push('/settings/permissions-protection'),
                        isLight: isLight,
                        showDivider: true,
                      ),
                      _SettingsTile(
                        icon: Icons.account_balance_outlined,
                        label: 'Banking & UPI Compatibility',
                        trailing: Icon(
                          Icons.chevron_right,
                          color: isLight ? AppColors.lightSubtext : AppColors.darkSubtext,
                        ),
                        onTap: () => context.push(AppRoutes.compatibilityHelp),
                        isLight: isLight,
                        showDivider: true,
                      ),
                      _SettingsTile(
                        icon: Icons.verified_user_outlined,
                        label: 'Allowed Apps (Never Blocked)',
                        trailing: Builder(
                          builder: (ctx) {
                            final st = ref.watch(allowedAppsProvider);
                            final count = st.allEntries.isNotEmpty
                                ? st.allowedCount
                                : EnforcementSnapshotService.loadAllowlist(
                                    ref.read(sharedPreferencesProvider),
                                  ).length;
                            return Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (count > 0)
                                  Padding(
                                    padding: const EdgeInsets.only(right: 6),
                                    child: Text(
                                      '$count',
                                      style: AppTypography.spaceGrotesk(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w800,
                                        color: AppColors.primary,
                                      ),
                                    ),
                                  ),
                                Icon(
                                  Icons.chevron_right,
                                  color: isLight
                                      ? AppColors.lightSubtext
                                      : AppColors.darkSubtext,
                                ),
                              ],
                            );
                          },
                        ),
                        onTap: () => context.push('/settings/allowed-apps'),
                        isLight: isLight,
                        showDivider: true,
                      ),
                      _SettingsTile(
                        icon: Icons.visibility_outlined,
                        label: 'Content Detection',
                        trailing: Switch(
                          value: !notifPrefs.contentDetectionPaused &&
                              notifPrefs.protectionEnabled,
                          onChanged: (v) async {
                            await toggleProtectionFeatureWithGuard(
                              context,
                              ref,
                              feature: ProtectionFeature.contentDetection,
                              desiredEnabled: v,
                            );
                            ref.invalidate(todayAggregatedUsageProvider);
                            ref.invalidate(categoryMinutesTodayProvider);
                            ref.invalidate(contentInsightsProvider);
                          },
                        ),
                        isLight: isLight,
                        showDivider: true,
                      ),
                      _SettingsTile(
                        icon: Icons.headphones_outlined,
                        label: 'Treat focus/study music as Deep Work',
                        trailing: Switch(
                          value: notifPrefs.treatFocusMusicAsDeepWork,
                          onChanged: (v) async {
                            await ref
                                .read(notificationPrefsProvider.notifier)
                                .update(notifPrefs.copyWith(
                                    treatFocusMusicAsDeepWork: v));
                            await ref
                                .read(contentCoordinatorProvider)
                                .syncNativeRules();
                            ref.invalidate(todayAggregatedUsageProvider);
                            ref.invalidate(categoryMinutesTodayProvider);
                          },
                        ),
                        isLight: isLight,
                        showDivider: true,
                      ),
                      _SettingsTile(
                        icon: Icons.tune_outlined,
                        label: 'Manage content overrides',
                        trailing: Icon(
                          Icons.chevron_right,
                          color: isLight
                              ? AppColors.lightSubtext
                              : AppColors.darkSubtext,
                        ),
                        onTap: () => _showManageOverridesSheet(context, ref),
                        isLight: isLight,
                        showDivider: false,
                      ),
                    ],
                  ),
                ),
              ),
            ),

            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
                child: Text(
                  'Privacy: Content classification runs 100% on-device. Raw video titles & full URLs are never saved; incognito tabs and password/payment fields are skipped.',
                  style: AppTypography.spaceGrotesk(
                    fontSize: 12,
                    color: isLight ? AppColors.lightSubtext : AppColors.darkSubtext,
                    height: 1.4,
                  ),
                ),
              ),
            ),

            // ── Data & AI Export section ──
            _SectionHeader(label: 'DATA & LOCAL AI EXPORT', isLight: isLight),

            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Container(
                  decoration:
                      NeubrutalistDecorations.standardCard(brightness: brightness),
                  child: Column(
                    children: [
                      _SettingsTile(
                        icon: Icons.upload_file_outlined,
                        label: 'Export Data (Downloads)',
                        trailing: Icon(
                          Icons.chevron_right,
                          color: isLight
                              ? AppColors.lightSubtext
                              : AppColors.darkSubtext,
                        ),
                        onTap: () => ExportImportFlow.runExport(context, ref),
                        isLight: isLight,
                        showDivider: true,
                      ),
                      _SettingsTile(
                        icon: Icons.download_outlined,
                        label: 'Import Backup (SAF)',
                        trailing: Icon(
                          Icons.chevron_right,
                          color: isLight
                              ? AppColors.lightSubtext
                              : AppColors.darkSubtext,
                        ),
                        onTap: () => ExportImportFlow.runImport(context, ref),
                        isLight: isLight,
                        showDivider: false,
                      ),
                    ],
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
                      style: AppTypography.spaceGrotesk(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: isLight ? AppColors.lightOnBackground : AppColors.darkOnBackground,
                      ),
                    ),
                    Text(
                      'v1.0.42 • Spend your time wisely',
                      style: AppTypography.spaceGrotesk(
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

  static Future<void> _showManageOverridesSheet(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final brightness = Theme.of(context).brightness;
    final fg = AppColors.primaryText(brightness);
    final sub = AppColors.secondaryText(brightness);
    final coordinator = ref.read(contentCoordinatorProvider);
    final db = ref.read(localDbServiceProvider);

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.surfaceFor(brightness),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => FutureBuilder<Map<String, String>>(
          future: db.getContentOverrides(),
          builder: (_, snap) {
            final map = snap.data ?? const <String, String>{};
            final entries = map.entries.toList()
              ..sort((a, b) => a.key.compareTo(b.key));
            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Saved Content Overrides',
                      style: AppTypography.spaceGrotesk(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        color: fg,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Channel overrides use irreversible SHA-256 keys on-device and are excluded from backups unless opted in.',
                      style: AppTypography.spaceGrotesk(
                        fontSize: 12,
                        color: sub,
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (!snap.hasData)
                      const Center(child: CircularProgressIndicator())
                    else if (entries.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        child: Text(
                          'No custom domain or channel overrides yet. Use "Not right? Change" on any Statement entry to add one.',
                          style: AppTypography.spaceGrotesk(
                            fontSize: 13,
                            color: sub,
                          ),
                        ),
                      )
                    else
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 320),
                        child: ListView.separated(
                          shrinkWrap: true,
                          itemCount: entries.length,
                          separatorBuilder: (_, _) =>
                              const SizedBox(height: 8),
                          itemBuilder: (_, idx) {
                            final ov = entries[idx];
                            final displayKey = ov.key.startsWith('domain:')
                                ? ov.key.replaceFirst('domain:', '')
                                : 'Channel #${ov.key.replaceFirst('channel:', '').substring(0, ov.key.length > 16 ? 8 : ov.key.replaceFirst('channel:', '').length)}';
                            final catLabel =
                                BudgetRulesService.categoryNames[ov.value] ??
                                    ov.value;
                            return Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        displayKey,
                                        style: AppTypography.spaceGrotesk(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w700,
                                          color: fg,
                                        ),
                                      ),
                                      Text(
                                        'Classified as $catLabel',
                                        style: AppTypography.spaceGrotesk(
                                          fontSize: 12,
                                          color: AppColors.categoryTextColor(
                                            ov.value,
                                            brightness,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                IconButton(
                                  tooltip: 'Remove override',
                                  icon: Icon(
                                    Icons.delete_outline,
                                    color: AppColors.error,
                                  ),
                                  onPressed: () async {
                                    await coordinator
                                        .deletePersistentOverride(ov.key);
                                    ref.invalidate(todayAggregatedUsageProvider);
                                    ref.invalidate(categoryMinutesTodayProvider);
                                    ref.invalidate(contentInsightsProvider);
                                    setSheetState(() {});
                                  },
                                ),
                              ],
                            );
                          },
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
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
          style: AppTypography.spaceGrotesk(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.2,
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
                    style: AppTypography.spaceGrotesk(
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
