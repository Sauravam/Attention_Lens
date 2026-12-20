import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../providers/accessibility_provider.dart';
import '../../providers/allowed_apps_provider.dart';
import '../../providers/budget_provider.dart' show budgetLockProvider;
import '../../providers/notification_prefs_provider.dart';
import '../../providers/permission_provider.dart';
import '../../providers/protection_mode_provider.dart';
import '../../providers/timer_provider.dart' show sharedPreferencesProvider;
import '../../router/app_router.dart';
import '../../services/enforcement_snapshot_service.dart';
import '../../services/local_db_service.dart';
import '../../services/permission_guidance.dart';
import '../../services/protection_mode_service.dart';
import '../../services/protection_policy.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_typography.dart';
import '../../widgets/permission_tiles.dart';
import '../../widgets/sub_page_header.dart';

/// Shared anti-bypass feature toggle handler used by both
/// `PermissionsProtectionScreen` and `SettingsScreen`.
Future<void> toggleProtectionFeatureWithGuard(
  BuildContext context,
  WidgetRef ref, {
  required ProtectionFeature feature,
  required bool desiredEnabled,
}) async {
  final notifier = ref.read(permissionProtectionProvider.notifier);
  if (desiredEnabled) {
    await notifier.applyFeatureState(
      feature: feature,
      enabled: true,
      source: 'user_toggle',
    );
    return;
  }

  final committedToday =
      ref.read(budgetLockProvider).isLockedToday;
  final needsCooldown = ProtectionPolicy.requiresCooldownToDisable(
    feature: feature,
    turningOff: true,
    isBudgetCommittedToday: committedToday,
  );

  if (!needsCooldown) {
    await notifier.applyFeatureState(
      feature: feature,
      enabled: false,
      source: 'user_toggle',
    );
    return;
  }

  final prefs = ref.read(sharedPreferencesProvider);
  final today =
      '${DateTime.now().year}-${DateTime.now().month.toString().padLeft(2, '0')}-${DateTime.now().day.toString().padLeft(2, '0')}';
  final usedToday =
      prefs.getInt('${EnforcementSnapshotService.kPauseCountPrefix}$today') ??
          0;
  final rem = (ProtectionPolicy.maxQuickPausesPerDay - usedToday)
      .clamp(0, ProtectionPolicy.maxQuickPausesPerDay);

  if (!context.mounted) return;
  final action = await showHoldToConfirmDisableSheet(
    context,
    featureLabel: feature.label,
    remainingQuickPauses: rem,
    maxQuickPauses: ProtectionPolicy.maxQuickPausesPerDay,
  );

  switch (action) {
    case HoldToConfirmDisableAction.cancelled:
      return;
    case HoldToConfirmDisableAction.startCooldown:
      await notifier.startFeatureCooldown(feature);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '10-minute cool-down started for ${feature.label}. You can cancel anytime before it finishes.',
            ),
          ),
        );
      }
    case HoldToConfirmDisableAction.pause15m:
    case HoldToConfirmDisableAction.pause60m:
      final dur = action == HoldToConfirmDisableAction.pause15m
          ? const Duration(minutes: 15)
          : const Duration(hours: 1);
      final res = await ProtectionPolicy.applyQuickPause(
        prefs,
        duration: dur,
      );
      if (res.applied) {
        await ref.read(localDbServiceProvider).saveProtectionEvent(
              date: today,
              feature: feature.storageKey,
              fromState: 'on',
              toState: 'paused',
              source: 'quick_pause',
              note: res.message,
            );
        await EnforcementSnapshotService.buildAndSyncSnapshot(
          prefs: prefs,
          db: ref.read(localDbServiceProvider),
          bridge: ref.read(accessibilityBridgeServiceProvider),
        );
      }
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(res.message)),
        );
      }
  }
}

/// Two-section Permissions & Protection screen:
/// - Top summary card ("Protection: Full / Partial / Off" + degraded reasons)
/// - Live cool-down countdown banner (when an anti-bypass cool-down is running)
/// - Section A: OS Permissions (6 real system switches)
/// - Section B: In-App Protection Features (6 app switches with dependencies)
class PermissionsProtectionScreen extends ConsumerStatefulWidget {
  const PermissionsProtectionScreen({super.key});

  @override
  ConsumerState<PermissionsProtectionScreen> createState() =>
      _PermissionsProtectionScreenState();
}

class _PermissionsProtectionScreenState
    extends ConsumerState<PermissionsProtectionScreen>
    with WidgetsBindingObserver {
  final DebouncedAction _resumeDebouncer = DebouncedAction();
  Timer? _cooldownTicker;
  bool _manualRefreshing = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _recheckAll(force: true);
    });
  }

  @override
  void dispose() {
    _resumeDebouncer.cancel();
    _cooldownTicker?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _resumeDebouncer.schedule(() => _recheckAll(force: true));
    }
  }

  void _syncCooldownTicker(bool active) {
    if (active && _cooldownTicker == null) {
      _cooldownTicker = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        final st = ref.read(permissionProtectionProvider);
        final nowMs = DateTime.now().millisecondsSinceEpoch;
        if (st.cooldownTargetFeature != null &&
            st.cooldownUntilMs > 0 &&
            nowMs >= st.cooldownUntilMs) {
          _cooldownTicker?.cancel();
          _cooldownTicker = null;
          _recheckAll(force: true);
        } else {
          setState(() {});
        }
      });
    } else if (!active && _cooldownTicker != null) {
      _cooldownTicker?.cancel();
      _cooldownTicker = null;
    }
  }

  Future<void> _recheckAll({bool force = true}) async {
    if (!mounted) return;
    setState(() => _manualRefreshing = true);
    try {
      await Future.wait([
        ref.read(permissionProtectionProvider.notifier).recheck(
              forceRefresh: force,
            ),
        ref.read(usagePermissionNotifierProvider.notifier).recheck(),
        ref.read(accessibilityEnabledProvider.notifier).recheck(),
      ]);
    } finally {
      if (mounted) {
        setState(() => _manualRefreshing = false);
      }
    }
  }

  Future<void> _explainOsRevokeDialog({
    required String permissionName,
    required String revokeImpact,
    required Future<void> Function() openSettings,
  }) async {
    if (!mounted) return;
    final brightness = Theme.of(context).brightness;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surfaceFor(brightness),
        title: Text('Manage $permissionName in System Settings'),
        content: Text(
          'Android only lets you turn $permissionName off inside System Settings.\n\n'
          'Impact if disabled: $revokeImpact',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Keep Enabled'),
          ),
          ElevatedButton(
            onPressed: () async {
              Navigator.of(ctx).pop();
              await openSettings();
            },
            child: const Text('Open Settings'),
          ),
        ],
      ),
    );
  }

  Future<void> _handleOsPermissionSwitch({
    required String name,
    required bool currentlyGranted,
    required bool desiredOn,
    required String revokeImpact,
    required Future<void> Function() openSettings,
  }) async {
    if (!currentlyGranted && desiredOn) {
      await openSettings();
      return;
    }
    if (currentlyGranted && !desiredOn) {
      await _explainOsRevokeDialog(
        permissionName: name,
        revokeImpact: revokeImpact,
        openSettings: openSettings,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final isLight = brightness == Brightness.light;
    final state = ref.watch(permissionProtectionProvider);
    final notifPrefs = ref.watch(notificationPrefsProvider);
    final modeState = ref.watch(protectionModeProvider);
    final nativeHealth = ref.watch(nativeEnforcementHealthProvider).valueOrNull;
    final guidance = PermissionGuidanceCatalog.forVendor(state.oemVendor);

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final cooldown = ProtectionCooldownState(
      targetFeatureKey: state.cooldownTargetFeature,
      untilMs: state.cooldownUntilMs,
    );
    final cooldownActive = cooldown.isActiveAt(nowMs);
    _syncCooldownTicker(cooldownActive);

    final health = ProtectionHealthSummary.evaluate(
      os: state,
      prefs: notifPrefs,
      cooldown: cooldown,
      mode: modeState.mode,
      missedEnforcementReason: nativeHealth?.missedEnforcementReason,
      nowMs: nowMs,
    );
    final modeStyle = _modeBannerStyle(health.level, isLight);
    final subBg = isLight ? AppColors.lightBackground : AppColors.darkBackground;

    final bridge = ref.read(accessibilityBridgeServiceProvider);
    final alarms = ref.read(alarmSchedulerServiceProvider);

    final depBudgetAlerts = ProtectionPolicy.dependencyBlocker(
      ProtectionFeature.budgetAlerts,
      state,
      notifPrefs,
    );
    final depHabit = ProtectionPolicy.dependencyBlocker(
      ProtectionFeature.habitPrevention,
      state,
      notifPrefs,
    );
    final depCoach = ProtectionPolicy.dependencyBlocker(
      ProtectionFeature.coachEnabled,
      state,
      notifPrefs,
    );
    final depContent = ProtectionPolicy.dependencyBlocker(
      ProtectionFeature.contentDetection,
      state,
      notifPrefs,
    );
    final depLive = ProtectionPolicy.dependencyBlocker(
      ProtectionFeature.liveTracking,
      state,
      notifPrefs,
    );

    return Scaffold(
      backgroundColor: subBg,
      body: SafeArea(
        child: Column(
          children: [
            const SubPageHeader(pageTitle: 'PERMISSIONS & PROTECTION'),
            Expanded(
              child: RefreshIndicator(
                onRefresh: () => _recheckAll(force: true),
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 32),
                  children: [
                    // Live Protection Health Card
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: modeStyle.background,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: modeStyle.border, width: 2),
                        boxShadow: [
                          BoxShadow(
                            color: isLight
                                ? AppColors.lightShadow
                                : AppColors.darkShadow,
                            offset: const Offset(3, 3),
                          ),
                        ],
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(modeStyle.icon, color: modeStyle.border, size: 22),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  health.headline,
                                  style: AppTypography.spaceGrotesk(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w800,
                                    color: modeStyle.titleColor,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  '${state.grantedCount} of 6 OS permissions active',
                                  style: AppTypography.spaceGrotesk(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: modeStyle.bodyColor,
                                  ),
                                ),
                                if (health.degradedReasons.isNotEmpty) ...[
                                  const SizedBox(height: 6),
                                  for (final r in health.degradedReasons)
                                    Padding(
                                      padding: const EdgeInsets.only(bottom: 2),
                                      child: Text(
                                        '• $r',
                                        style: AppTypography.spaceGrotesk(
                                          fontSize: 13,
                                          color: modeStyle.bodyColor,
                                          height: 1.35,
                                        ),
                                      ),
                                    ),
                                ] else ...[
                                  const SizedBox(height: 4),
                                  Text(
                                    'All core blocking, content detection, alerts, and background reliability are running.',
                                    style: AppTypography.spaceGrotesk(
                                      fontSize: 13,
                                      color: modeStyle.bodyColor,
                                      height: 1.35,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),

                    if (cooldownActive) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: AppColors.surfaceWarning(brightness),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: AppColors.borderWarning(brightness),
                            width: 2,
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.hourglass_top_rounded,
                              color: AppColors.onSurfaceWarning(brightness),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '10m Cool-down Active (${cooldown.formattedRemaining(nowMs)})',
                                    style: AppTypography.spaceGrotesk(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w800,
                                      color:
                                          AppColors.onSurfaceWarning(brightness),
                                    ),
                                  ),
                                  Text(
                                    '${cooldown.targetFeature?.label ?? 'Protection'} stays ON until the timer finishes.',
                                    style: AppTypography.spaceGrotesk(
                                      fontSize: 12,
                                      color:
                                          AppColors.onSurfaceWarning(brightness),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            SizedBox(
                              height: 44,
                              child: OutlinedButton(
                                onPressed: () => ref
                                    .read(permissionProtectionProvider.notifier)
                                    .cancelFeatureCooldown(),
                                child: const Text('Cancel'),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],

                    const SizedBox(height: 12),
                    Align(
                      alignment: Alignment.centerRight,
                      child: SizedBox(
                        height: 48,
                        child: OutlinedButton.icon(
                          onPressed: _manualRefreshing
                              ? null
                              : () => _recheckAll(force: true),
                          icon: Icon(
                            _manualRefreshing
                                ? Icons.sync
                                : Icons.refresh_rounded,
                            size: 18,
                          ),
                          label: Text(
                            _manualRefreshing
                                ? 'Checking...'
                                : 'Recheck Status',
                            style: AppTypography.spaceGrotesk(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: AppColors.primaryText(brightness),
                            ),
                          ),
                        ),
                      ),
                    ),

                    if (state.restrictedSettingsLikely &&
                        modeState.mode == OperatingMode.full) ...[
                      const SizedBox(height: 12),
                      RestrictedSettingsCard(
                        brightness: brightness,
                        onOpenAppInfo: bridge.openAppInfoSettings,
                      ),
                    ],

                    const SizedBox(height: 12),
                    InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () => context.push(AppRoutes.overlayDoctor),
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.surfaceInfo(brightness),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: AppColors.borderInfo(brightness),
                            width: 1.5,
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.medical_services_outlined,
                              color: AppColors.onSurfaceInfo(brightness),
                              size: 20,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                "Why isn't the overlay showing? (Overlay Doctor)",
                                style: AppTypography.spaceGrotesk(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w800,
                                  color: AppColors.onSurfaceInfo(brightness),
                                ),
                              ),
                            ),
                            Icon(
                              Icons.chevron_right_rounded,
                              color: AppColors.onSurfaceInfo(brightness),
                            ),
                          ],
                        ),
                      ),
                    ),

                    const SizedBox(height: 12),
                    if (state.accessibilityEnabled || state.overlayGranted) ...[
                      InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () => context.push(AppRoutes.allowedApps),
                        child: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.surfaceSuccess(brightness),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: AppColors.borderSuccess(brightness),
                              width: 1.5,
                            ),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.verified_user_rounded,
                                color: AppColors.onSurfaceSuccess(brightness),
                                size: 20,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  'Manage Allowed Apps (${ref.watch(allowedAppsProvider.select((s) => s.allowedCount))})',
                                  style: AppTypography.spaceGrotesk(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w800,
                                    color: AppColors.onSurfaceSuccess(brightness),
                                  ),
                                ),
                              ),
                              Icon(
                                Icons.chevron_right_rounded,
                                color: AppColors.onSurfaceSuccess(brightness),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
                    CollapsibleOemHintCard(
                      guidance: guidance,
                      brightness: brightness,
                    ),

                    const SizedBox(height: 16),
                    _OperatingModeSectionCard(
                      brightness: brightness,
                      modeState: ref.watch(protectionModeProvider),
                      onSelectMode: (target) async {
                        final res = await ref
                            .read(protectionModeProvider.notifier)
                            .setOperatingMode(target, source: 'permissions_screen');
                        if (!res.allowed && context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                res.denialReason ??
                                    'Daily Payment mode limit reached',
                              ),
                            ),
                          );
                        }
                        await _recheckAll(force: true);
                      },
                      onEnablePayment15m: () async {
                        final n = ref.read(protectionModeProvider.notifier);
                        final st = ref.read(protectionModeProvider);
                        final res = st.isPaymentModeActive
                            ? await n.disablePaymentMode(source: 'permissions_screen')
                            : await n.enablePaymentMode(
                                durationMinutes: 15,
                                source: 'permissions_screen',
                              );
                        if (!res.allowed && context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                res.denialReason ??
                                    'Daily Payment mode limit reached',
                              ),
                            ),
                          );
                        }
                        await _recheckAll(force: true);
                      },
                      onOpenTroubleshooter: () =>
                          context.push(AppRoutes.compatibilityHelp),
                    ),

                    // ── SECTION A: OS PERMISSIONS (6 switches) ───────────────
                    const SizedBox(height: 22),
                    _sectionHeader(
                      'SECTION A · OS PERMISSIONS',
                      isLight,
                    ),
                    const SizedBox(height: 10),

                    OsPermissionSwitchCard(
                      icon: Icons.bar_chart_rounded,
                      iconColor: AppColors.info,
                      title: 'Usage Access',
                      description:
                          'Measures time spent across apps and split-screen panes accurately.',
                      isGranted: state.usageGranted,
                      brightness: brightness,
                      onSwitchChanged: (v) => _handleOsPermissionSwitch(
                        name: 'Usage Access',
                        currentlyGranted: state.usageGranted,
                        desiredOn: v,
                        revokeImpact:
                            'Attention Lens cannot measure daily app time or trigger limits.',
                        openSettings: bridge.openUsageSettings,
                      ),
                    ),
                    const SizedBox(height: 10),

                    OsPermissionSwitchCard(
                      icon: Icons.accessibility_new_rounded,
                      iconColor: AppColors.categoryDeepWork,
                      title: 'Accessibility Guard',
                      description:
                          'Enables instant overdrawn blocks and on-device YouTube & browser content detection.',
                      isGranted: state.accessibilityEnabled,
                      isOptional: true,
                      brightness: brightness,
                      onSwitchChanged: (v) => _handleOsPermissionSwitch(
                        name: 'Accessibility Guard',
                        currentlyGranted: state.accessibilityEnabled,
                        desiredOn: v,
                        revokeImpact:
                            'App blocking falls back to slower overlay polling and content splits pause.',
                        openSettings: bridge.openSettings,
                      ),
                    ),
                    const SizedBox(height: 10),

                    OsPermissionSwitchCard(
                      icon: Icons.picture_in_picture_alt_outlined,
                      iconColor: AppColors.categoryEntertainment,
                      title: 'Draw Over Other Apps',
                      description:
                          'Shows the crisp "Budget Overdrawn" screen cleanly on top of overdrawn apps.',
                      isGranted: state.overlayGranted,
                      isOptional: true,
                      brightness: brightness,
                      onSwitchChanged: (v) => _handleOsPermissionSwitch(
                        name: 'Draw Over Other Apps',
                        currentlyGranted: state.overlayGranted,
                        desiredOn: v,
                        revokeImpact:
                            'Overdrawn warnings fall back to high-priority notifications instead of a blocking card.',
                        openSettings: bridge.openOverlaySettings,
                      ),
                    ),
                    const SizedBox(height: 10),

                    OsPermissionSwitchCard(
                      icon: Icons.notifications_outlined,
                      iconColor: AppColors.warning,
                      title: 'Notifications',
                      description:
                          'Delivers pre-exhaustion warnings, habit alerts, coach reminders, and cool-down notices.',
                      isGranted: state.notificationsGranted,
                      brightness: brightness,
                      onSwitchChanged: (v) => _handleOsPermissionSwitch(
                        name: 'Notifications',
                        currentlyGranted: state.notificationsGranted,
                        desiredOn: v,
                        revokeImpact:
                            'All alerts, timer chimes, and fallback overdrawn warnings stop.',
                        openSettings: () => ref
                            .read(permissionProtectionProvider.notifier)
                            .requestNotificationsOrOpenSettings(),
                      ),
                    ),
                    const SizedBox(height: 10),

                    OsPermissionSwitchCard(
                      icon: Icons.alarm_outlined,
                      iconColor: AppColors.primary,
                      title: 'Exact Alarms',
                      description:
                          'Triggers minute-accurate coach checks and midnight budget rollovers.',
                      isGranted: state.exactAlarmsGranted,
                      isOptional: true,
                      brightness: brightness,
                      onSwitchChanged: (v) => _handleOsPermissionSwitch(
                        name: 'Exact Alarms',
                        currentlyGranted: state.exactAlarmsGranted,
                        desiredOn: v,
                        revokeImpact:
                            'Scheduled reminders and cool-down completions may be delayed by the OS.',
                        openSettings: alarms.openExactAlarmSettings,
                      ),
                    ),
                    const SizedBox(height: 10),

                    OsPermissionSwitchCard(
                      icon: Icons.battery_charging_full_outlined,
                      iconColor: AppColors.success,
                      title: 'Battery Exemption',
                      description:
                          'Keeps background usage & budget guard active without aggressive OEM sleep.',
                      isGranted: state.batteryExempt,
                      isOptional: true,
                      brightness: brightness,
                      onSwitchChanged: (v) => _handleOsPermissionSwitch(
                        name: 'Battery Exemption',
                        currentlyGranted: state.batteryExempt,
                        desiredOn: v,
                        revokeImpact:
                            'Your phone may suspend Attention Lens background tracking when locked.',
                        openSettings: bridge.openBatteryOptimizationSettings,
                      ),
                    ),

                    // ── SECTION B: IN-APP PROTECTION FEATURES (6 switches) ───
                    const SizedBox(height: 24),
                    _sectionHeader(
                      'SECTION B · IN-APP PROTECTION FEATURES',
                      isLight,
                    ),
                    const SizedBox(height: 10),

                    FeatureToggleSwitchCard(
                      icon: Icons.shield_outlined,
                      iconColor: AppColors.primary,
                      title: 'Master Protection',
                      description:
                          'Master switch for app blocking overlays, content splitting, and active guard enforcement.',
                      value: notifPrefs.protectionEnabled,
                      brightness: brightness,
                      dependencyBlocker: ProtectionPolicy.dependencyBlocker(
                        ProtectionFeature.protectionEnabled,
                        state,
                        notifPrefs,
                      ),
                      onFixDependency: bridge.openUsageSettings,
                      onChanged: (v) => toggleProtectionFeatureWithGuard(
                        context,
                        ref,
                        feature: ProtectionFeature.protectionEnabled,
                        desiredEnabled: v,
                      ),
                    ),
                    const SizedBox(height: 10),

                    FeatureToggleSwitchCard(
                      icon: Icons.warning_amber_rounded,
                      iconColor: AppColors.warning,
                      title: 'Pre-exhaustion alerts',
                      description:
                          'Warns 5 minutes before Social or Entertainment budget runs out.',
                      value: notifPrefs.budgetAlerts,
                      brightness: brightness,
                      dependencyBlocker: depBudgetAlerts,
                      onFixDependency: () => ref
                          .read(permissionProtectionProvider.notifier)
                          .requestNotificationsOrOpenSettings(),
                      onChanged: (v) => toggleProtectionFeatureWithGuard(
                        context,
                        ref,
                        feature: ProtectionFeature.budgetAlerts,
                        desiredEnabled: v,
                      ),
                    ),
                    const SizedBox(height: 10),

                    FeatureToggleSwitchCard(
                      icon: Icons.psychology_alt_outlined,
                      iconColor: AppColors.categorySocial,
                      title: 'Prevention alerts',
                      description:
                          'Predictive nudges 10 minutes before your usual distraction window.',
                      value: notifPrefs.habitPreventionEnabled,
                      brightness: brightness,
                      dependencyBlocker: depHabit,
                      onFixDependency: () => ref
                          .read(permissionProtectionProvider.notifier)
                          .requestNotificationsOrOpenSettings(),
                      onChanged: (v) => toggleProtectionFeatureWithGuard(
                        context,
                        ref,
                        feature: ProtectionFeature.habitPrevention,
                        desiredEnabled: v,
                      ),
                    ),
                    const SizedBox(height: 10),

                    FeatureToggleSwitchCard(
                      icon: Icons.auto_awesome_outlined,
                      iconColor: AppColors.categoryDeepWork,
                      title: 'Coach reminders',
                      description:
                          'Supportive pace check-ins to help hit daily Deep Work & Learning goals.',
                      value: notifPrefs.coachEnabled,
                      brightness: brightness,
                      dependencyBlocker: depCoach,
                      onFixDependency: () => ref
                          .read(permissionProtectionProvider.notifier)
                          .requestNotificationsOrOpenSettings(),
                      onChanged: (v) => toggleProtectionFeatureWithGuard(
                        context,
                        ref,
                        feature: ProtectionFeature.coachEnabled,
                        desiredEnabled: v,
                      ),
                    ),
                    const SizedBox(height: 10),

                    FeatureToggleSwitchCard(
                      icon: Icons.youtube_searched_for_rounded,
                      iconColor: AppColors.categoryLearning,
                      title: 'Content detection',
                      description:
                          'Classifies YouTube videos, Shorts, and browser websites on-device without storing titles or URLs.',
                      value: !notifPrefs.contentDetectionPaused,
                      brightness: brightness,
                      dependencyBlocker: depContent,
                      onFixDependency: () async {
                        if (!notifPrefs.protectionEnabled) {
                          await toggleProtectionFeatureWithGuard(
                            context,
                            ref,
                            feature: ProtectionFeature.protectionEnabled,
                            desiredEnabled: true,
                          );
                        } else {
                          await bridge.openSettings();
                        }
                      },
                      onChanged: (v) => toggleProtectionFeatureWithGuard(
                        context,
                        ref,
                        feature: ProtectionFeature.contentDetection,
                        desiredEnabled: v,
                      ),
                    ),
                    const SizedBox(height: 10),

                    FeatureToggleSwitchCard(
                      icon: Icons.sensors_rounded,
                      iconColor: AppColors.info,
                      title: 'Live tracking service',
                      description:
                          'Foreground service keeping usage burn-rate and budget lock reliable between screen unlocks.',
                      value: notifPrefs.foregroundMonitorEnabled,
                      brightness: brightness,
                      dependencyBlocker: depLive,
                      onFixDependency: () async {
                        if (!notifPrefs.protectionEnabled) {
                          await toggleProtectionFeatureWithGuard(
                            context,
                            ref,
                            feature: ProtectionFeature.protectionEnabled,
                            desiredEnabled: true,
                          );
                        } else {
                          await bridge.openUsageSettings();
                        }
                      },
                      advisoryNote: state.batteryExempt
                          ? null
                          : 'Battery optimization is enabled — grant Battery Exemption above for maximum reliability.',
                      onChanged: (v) => toggleProtectionFeatureWithGuard(
                        context,
                        ref,
                        feature: ProtectionFeature.liveTracking,
                        desiredEnabled: v,
                      ),
                    ),

                    const SizedBox(height: 24),
                    _OverlayAppearanceSectionCard(
                      brightness: brightness,
                      backgroundStyle: notifPrefs.overlayBackgroundStyle,
                      pauseAudio: notifPrefs.pauseAudioOnOverlay,
                      onStyleSelected: (style) => ref
                          .read(notificationPrefsProvider.notifier)
                          .update(
                            notifPrefs.copyWith(overlayBackgroundStyle: style),
                          ),
                      onPauseAudioChanged: (enabled) => ref
                          .read(notificationPrefsProvider.notifier)
                          .update(
                            notifPrefs.copyWith(pauseAudioOnOverlay: enabled),
                          ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sectionHeader(String title, bool isLight) {
    return Text(
      title,
      style: AppTypography.spaceGrotesk(
        fontSize: 12,
        fontWeight: FontWeight.w800,
        letterSpacing: 0.7,
        color: isLight ? AppColors.lightSubtext : AppColors.darkSubtext,
      ),
    );
  }

  _BannerStyle _modeBannerStyle(
    ProtectionStatusLevel level,
    bool isLight,
  ) {
    switch (level) {
      case ProtectionStatusLevel.off:
        return _BannerStyle(
          background:
              isLight ? const Color(0xFFFEE2E2) : const Color(0xFF3B1518),
          border:
              isLight ? const Color(0xFFB91C1C) : const Color(0xFFF87171),
          titleColor:
              isLight ? const Color(0xFF7F1D1D) : const Color(0xFFFEE2E2),
          bodyColor:
              isLight ? const Color(0xFF991B1B) : const Color(0xFFFCA5A5),
          icon: Icons.error_outline_rounded,
        );
      case ProtectionStatusLevel.full:
        return _BannerStyle(
          background:
              isLight ? const Color(0xFFDCFCE7) : const Color(0xFF0E2A1B),
          border:
              isLight ? const Color(0xFF15803D) : const Color(0xFF22C55E),
          titleColor:
              isLight ? const Color(0xFF14532D) : const Color(0xFFDCFCE7),
          bodyColor:
              isLight ? const Color(0xFF166534) : const Color(0xFF86EFAC),
          icon: Icons.verified_user_rounded,
        );
      case ProtectionStatusLevel.partial:
        return _BannerStyle(
          background:
              isLight ? const Color(0xFFFEF3C7) : const Color(0xFF3B2806),
          border:
              isLight ? const Color(0xFFD97706) : const Color(0xFFF59E0B),
          titleColor:
              isLight ? const Color(0xFF451A03) : const Color(0xFFFEF3C7),
          bodyColor:
              isLight ? const Color(0xFF78350F) : const Color(0xFFFDE68A),
          icon: Icons.warning_amber_rounded,
        );
    }
  }
}

class _BannerStyle {
  final Color background;
  final Color border;
  final Color titleColor;
  final Color bodyColor;
  final IconData icon;

  const _BannerStyle({
    required this.background,
    required this.border,
    required this.titleColor,
    required this.bodyColor,
    required this.icon,
  });
}

class _OperatingModeSectionCard extends StatelessWidget {
  final Brightness brightness;
  final ProtectionModeState modeState;
  final ValueChanged<OperatingMode> onSelectMode;
  final VoidCallback onEnablePayment15m;
  final VoidCallback onOpenTroubleshooter;

  const _OperatingModeSectionCard({
    required this.brightness,
    required this.modeState,
    required this.onSelectMode,
    required this.onEnablePayment15m,
    required this.onOpenTroubleshooter,
  });

  @override
  Widget build(BuildContext context) {
    final isLight = brightness == Brightness.light;
    final fg = AppColors.primaryText(brightness);
    final sub = AppColors.secondaryText(brightness);
    final border = isLight ? AppColors.lightBorder : AppColors.darkBorder;
    final bg = isLight ? AppColors.lightSurface : AppColors.darkSurface;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'OPERATING MODE & BANKING COMPATIBILITY',
          style: AppTypography.spaceGrotesk(
            fontSize: 12,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.7,
            color: sub,
          ),
        ),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: border, width: 2),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final mode in OperatingMode.values)
                InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => onSelectMode(mode),
                  child: Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: modeState.mode == mode
                          ? AppColors.surfaceAccent(brightness)
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: modeState.mode == mode
                            ? AppColors.borderAccent(brightness)
                            : border.withValues(alpha: 0.5),
                        width: modeState.mode == mode ? 1.8 : 1.0,
                      ),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          modeState.mode == mode
                              ? Icons.radio_button_checked
                              : Icons.radio_button_unchecked,
                          size: 20,
                          color: modeState.mode == mode
                              ? AppColors.accentText(brightness)
                              : sub,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                mode.label,
                                style: AppTypography.spaceGrotesk(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w800,
                                  color: fg,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                mode.description,
                                style: AppTypography.spaceGrotesk(
                                  fontSize: 12,
                                  color: sub,
                                  height: 1.35,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    onPressed: onEnablePayment15m,
                    icon: Icon(
                      modeState.isPaymentModeActive
                          ? Icons.shield_rounded
                          : Icons.payments_outlined,
                      size: 18,
                    ),
                    label: Text(
                      modeState.isPaymentModeActive
                          ? 'Resume ${modeState.previousBaseMode.shortLabel} Mode'
                          : 'Payment Mode 15m (${modeState.paymentRemainingToday}/6 left)',
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: onOpenTroubleshooter,
                    icon: const Icon(Icons.help_outline_rounded, size: 18),
                    label: const Text('Trouble opening banking/UPI apps?'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _OverlayAppearanceSectionCard extends StatelessWidget {
  final Brightness brightness;
  final String backgroundStyle;
  final bool pauseAudio;
  final ValueChanged<String> onStyleSelected;
  final ValueChanged<bool> onPauseAudioChanged;

  const _OverlayAppearanceSectionCard({
    required this.brightness,
    required this.backgroundStyle,
    required this.pauseAudio,
    required this.onStyleSelected,
    required this.onPauseAudioChanged,
  });

  static const _styles = [
    (id: 'light_dim', label: 'Light dim (default)'),
    (id: 'no_dim', label: 'No dim'),
    (id: 'dark', label: 'Dark'),
  ];

  @override
  Widget build(BuildContext context) {
    final isLight = brightness == Brightness.light;
    final fg = AppColors.primaryText(brightness);
    final sub = AppColors.secondaryText(brightness);
    final border = isLight ? AppColors.lightBorder : AppColors.darkBorder;
    final bg = isLight ? AppColors.lightSurface : AppColors.darkSurface;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'OVERLAY APPEARANCE & SOUND',
          style: AppTypography.spaceGrotesk(
            fontSize: 12,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.7,
            color: sub,
          ),
        ),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: border, width: 2),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Overlay background',
                style: AppTypography.spaceGrotesk(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  color: fg,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final opt in _styles)
                    ChoiceChip(
                      key: Key('overlay_bg_${opt.id}'),
                      label: Text(
                        opt.label,
                        style: AppTypography.spaceGrotesk(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: backgroundStyle == opt.id
                              ? AppColors.accentText(brightness)
                              : fg,
                        ),
                      ),
                      selected: backgroundStyle == opt.id,
                      onSelected: (_) => onStyleSelected(opt.id),
                      selectedColor: AppColors.surfaceAccent(brightness),
                      backgroundColor: bg,
                      side: BorderSide(
                        color: backgroundStyle == opt.id
                            ? AppColors.borderAccent(brightness)
                            : border.withValues(alpha: 0.6),
                        width: backgroundStyle == opt.id ? 1.8 : 1.0,
                      ),
                      materialTapTargetSize: MaterialTapTargetSize.padded,
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                'The overlay covers the blocked app edge-to-edge; in every style, the app underneath is not usable.',
                style: AppTypography.spaceGrotesk(
                  fontSize: 12,
                  color: sub,
                  height: 1.35,
                ),
              ),
              const Divider(height: 22),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Pause sound while the overlay is shown',
                          style: AppTypography.spaceGrotesk(
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                            color: fg,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Requests temporary audio focus so videos and music pause until you leave.',
                          style: AppTypography.spaceGrotesk(
                            fontSize: 12,
                            color: sub,
                            height: 1.35,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Switch(
                    key: const Key('overlay_pause_audio_switch'),
                    value: pauseAudio,
                    onChanged: onPauseAudioChanged,
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}
