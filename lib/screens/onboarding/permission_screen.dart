import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../theme/app_typography.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../providers/accessibility_provider.dart';
import '../../providers/auth_provider.dart';
import '../../providers/notification_prefs_provider.dart';
import '../../providers/onboarding_provider.dart';
import '../../providers/permission_provider.dart';
import '../../theme/app_colors.dart';
import '../../theme/neubrutalist_decorations.dart';
import '../../widgets/app_logo.dart';
import '../../widgets/neubrutalist_button.dart';
import '../../widgets/permission_tiles.dart';
import '../../services/accessibility_bridge_service.dart';
import '../../services/background_worker.dart';
import '../../services/budget_rules_service.dart';
import '../../services/permission_guidance.dart';

/// Onboarding Step 1 — Request permissions with clear on-device explanations.
///
/// Required: Usage Access + Notifications.
/// Recommended (gracefully degradable): Battery Exemption, Draw Over Other Apps,
/// Exact Alarms, and Accessibility Enforcement & Content Detection.
class PermissionScreen extends ConsumerStatefulWidget {
  const PermissionScreen({super.key});

  @override
  ConsumerState<PermissionScreen> createState() => _PermissionScreenState();
}

class _PermissionScreenState extends ConsumerState<PermissionScreen>
    with WidgetsBindingObserver {
  bool _usageGranted = false;
  bool _notificationsGranted = false;
  bool _batteryExempt = false;
  bool _overlayGranted = false;
  bool _exactAlarmsGranted = false;
  bool _accessibilityGranted = false;
  bool _accessibilityConsent = false;

  bool _batterySkipped = false;
  bool _overlaySkipped = false;
  bool _exactAlarmSkipped = false;
  bool _accessibilitySkipped = false;
  bool _restrictedSettingsLikely = false;
  OemVendor _oemVendor = OemVendor.generic;
  bool _userRequestedRequired = false;
  bool _didAutoAdvance = false;
  final DebouncedAction _resumeDebouncer = DebouncedAction();
  StreamSubscription<NativePermissionBundle>? _permSub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    try {
      _permSub = ref
          .read(accessibilityBridgeServiceProvider)
          .permissionEventStream
          .listen((bundle) {
        if (!mounted) return;
        setState(() {
          _usageGranted = bundle.usageGranted;
          _batteryExempt = bundle.batteryExempt;
          _overlayGranted = bundle.overlayGranted;
          _exactAlarmsGranted = bundle.exactAlarmsGranted;
          _accessibilityGranted = bundle.accessibilityEnabled;
          _restrictedSettingsLikely = bundle.restrictedSettingsLikely;
          _oemVendor = PermissionGuidanceCatalog.detectOemVendor(
            bundle.manufacturer,
            bundle.brand,
          );
        });
        _maybeAutoAdvance();
      }, onError: (_) {});
    } catch (_) {}
    _checkAll();
  }

  @override
  void dispose() {
    _resumeDebouncer.cancel();
    _permSub?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _resumeDebouncer.schedule(() => _checkAll(forceRefresh: true));
    }
  }

  Future<void> _checkAll({bool forceRefresh = false}) async {
    final bridge = ref.read(accessibilityBridgeServiceProvider);
    final bundle = await bridge.getPermissionBundle(forceRefresh: forceRefresh);
    final notifGranted =
        await ref.read(notificationPermissionCheckerProvider)();

    late final bool usageGranted;
    late final bool batteryExempt;
    late final bool overlayGranted;
    late final bool exactGranted;
    late final bool accEnabled;
    var restrictedLikely = false;
    var oemVendor = OemVendor.generic;

    if (bundle != null) {
      usageGranted = bundle.usageGranted;
      batteryExempt = bundle.batteryExempt;
      overlayGranted = bundle.overlayGranted;
      exactGranted = bundle.exactAlarmsGranted;
      accEnabled = bundle.accessibilityEnabled;
      restrictedLikely = bundle.restrictedSettingsLikely;
      oemVendor = PermissionGuidanceCatalog.detectOemVendor(
        bundle.manufacturer,
        bundle.brand,
      );
    } else {
      usageGranted = await _checkUsagePermission();
      batteryExempt = await bridge.isBatteryOptimizationExempt();
      overlayGranted = await bridge.hasOverlayPermission();
      exactGranted =
          await ref.read(alarmSchedulerServiceProvider).canScheduleExactAlarms();
      accEnabled = await bridge.isEnabled();
    }

    final prefs = await SharedPreferences.getInstance();
    final consent = prefs.getBool('accessibility_consent_given') ?? accEnabled;

    if (mounted) {
      setState(() {
        _usageGranted = usageGranted;
        _notificationsGranted = notifGranted;
        _batteryExempt = batteryExempt;
        _overlayGranted = overlayGranted;
        _exactAlarmsGranted = exactGranted;
        _accessibilityGranted = accEnabled;
        _accessibilityConsent = consent;
        _restrictedSettingsLikely = restrictedLikely;
        _oemVendor = oemVendor;
      });

      if (usageGranted) {
        await ref.read(usagePermissionNotifierProvider.notifier).recheck();
      }
      await ref.read(accessibilityEnabledProvider.notifier).recheck();
      await ref
          .read(permissionProtectionProvider.notifier)
          .recheck(forceRefresh: forceRefresh);
      _maybeAutoAdvance();
    }
  }

  void _maybeAutoAdvance() {
    if (!mounted || _didAutoAdvance) return;
    final currentLoc = GoRouter.maybeOf(context)
            ?.routeInformationProvider
            .value
            .uri
            .path ??
        '/onboarding/permission';
    final isStandaloneCheck = currentLoc == '/permission-check';
    if (!isStandaloneCheck && _userRequestedRequired && _canContinue) {
      _didAutoAdvance = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _continue();
        }
      });
    }
  }

  Future<bool> _checkUsagePermission() async {
    try {
      const channel = MethodChannel('com.attentionlens/usage_stats');
      return await channel.invokeMethod<bool>('hasUsagePermission') ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<void> _requestUsageAccess() async {
    _userRequestedRequired = true;
    await ref.read(accessibilityBridgeServiceProvider).openUsageSettings();
  }

  Future<void> _requestNotifications() async {
    _userRequestedRequired = true;
    final status = await Permission.notification.request();
    if (status.isPermanentlyDenied) {
      await ref.read(accessibilityBridgeServiceProvider).openAppInfoSettings();
    }
    if (mounted) {
      setState(() => _notificationsGranted = status.isGranted);
      _maybeAutoAdvance();
    }
  }

  Future<void> _requestBatteryExemption() async {
    await ref
        .read(accessibilityBridgeServiceProvider)
        .openBatteryOptimizationSettings();
    await _checkAll(forceRefresh: true);
  }

  Future<void> _requestOverlay() async {
    await ref.read(accessibilityBridgeServiceProvider).openOverlaySettings();
    await _checkAll(forceRefresh: true);
  }

  Future<void> _requestExactAlarms() async {
    await ref.read(alarmSchedulerServiceProvider).openExactAlarmSettings();
    await _checkAll();
  }

  Future<void> _toggleAccessibilityConsent(bool value) async {
    await ref.read(onboardingProvider.notifier).setConsent(value);
    if (mounted) {
      setState(() => _accessibilityConsent = value);
    }
  }

  Future<void> _requestAccessibility() async {
    if (!_accessibilityConsent) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppColors.warning,
          behavior: SnackBarBehavior.floating,
          content: Text(
            'Please turn on the consent toggle above first to review how Accessibility is used.',
            style: AppTypography.spaceGrotesk(
              fontWeight: FontWeight.w700,
              color: Colors.black,
            ),
          ),
        ),
      );
      return;
    }
    await ref.read(accessibilityBridgeServiceProvider).openSettings();
  }

  Future<void> _continue() async {
    await ref.read(usagePermissionNotifierProvider.notifier).recheck();
    final prefs = await SharedPreferences.getInstance();
    final uid = ref.read(currentUserProvider)?.uid;
    final committed =
        await BudgetRulesService.loadCommittedForBackground(prefs, uid: uid);
    await BackgroundWorker.schedulePeriodicSync(
      categoryBudgets: BudgetRulesService.toWorkerBudgetList(committed),
    );
    await ref.read(onboardingProvider.notifier).completePermissions();
    if (!mounted) return;

    final onboard = ref.read(onboardingProvider);
    if (!onboard.accessibilityDone) {
      context.go('/onboarding/accessibility');
    } else if (!onboard.categorizeDone) {
      context.go('/onboarding/categorize-apps');
    } else {
      context.go('/dashboard');
    }
  }

  bool get _canContinue => _usageGranted && _notificationsGranted;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final isLight = brightness == Brightness.light;
    final currentLoc = GoRouter.maybeOf(context)
            ?.routeInformationProvider
            .value
            .uri
            .path ??
        '/onboarding/permission';
    final isStandaloneCheck = currentLoc == '/permission-check';

    return PopScope(
      canPop: isStandaloneCheck,
      child: Scaffold(
      backgroundColor:
          isLight ? AppColors.lightBackground : AppColors.darkBackground,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 32),
              const Center(child: AppLogo.medium()),
              const SizedBox(height: 20),

              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(100),
                  border: Border.all(color: AppColors.primary, width: 1.5),
                ),
                child: Text(
                  isStandaloneCheck ? 'PERMISSION STATUS' : 'STEP 1 OF 4',
                  style: AppTypography.spaceGrotesk(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: AppColors.primary,
                    letterSpacing: 1.5,
                  ),
                ),
              ),
              const SizedBox(height: 20),

              Text(
                'Allow Attention\nLens to help you',
                style: AppTypography.spaceGrotesk(
                  fontSize: 32,
                  fontWeight: FontWeight.w900,
                  color: isLight
                      ? AppColors.lightOnBackground
                      : AppColors.darkOnBackground,
                  height: 1.15,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                isStandaloneCheck
                    ? 'Two required + four recommended permissions.'
                    : 'Two required + three recommended permissions. Accessibility Guard setup follows next.',
                style: AppTypography.spaceGrotesk(
                  fontSize: 15,
                  color:
                      isLight ? AppColors.lightSubtext : AppColors.darkSubtext,
                ),
              ),

              const SizedBox(height: 24),
              _sectionLabel('REQUIRED', AppColors.error, isLight),
              const SizedBox(height: 12),

              _PermissionCard(
                icon: Icons.bar_chart_rounded,
                iconColor: AppColors.info,
                title: 'Usage Access',
                description:
                    'Lets us read how long you spend in each app (including split-screen windows) to track your attention budget.',
                isGranted: _usageGranted,
                onRequest: _requestUsageAccess,
                brightness: brightness,
              ),
              const SizedBox(height: 12),

              _PermissionCard(
                icon: Icons.notifications_outlined,
                iconColor: AppColors.warning,
                title: 'Notifications',
                description:
                    'Sends 5-min pre-exhaustion alerts, habit prevention prompts, and supportive Deep Work/Learning coaching.',
                isGranted: _notificationsGranted,
                onRequest: _requestNotifications,
                brightness: brightness,
              ),

              const SizedBox(height: 24),
              _sectionLabel('RECOMMENDED', AppColors.info, isLight),
              const SizedBox(height: 4),
              Text(
                'Optional permissions. Skipping degrades smoothly to notifications & overlays without crashing.',
                style: AppTypography.spaceGrotesk(
                  fontSize: 12,
                  color:
                      isLight ? AppColors.lightSubtext : AppColors.darkSubtext,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 12),

              if (isStandaloneCheck) ...[
                // ── Accessibility Service (optional — Full vs Basic mode) ──
                _AccessibilityPermissionCard(
                  isGranted: _accessibilityGranted,
                  isSkipped: _accessibilitySkipped,
                  consentGiven: _accessibilityConsent,
                  onConsentChanged: _toggleAccessibilityConsent,
                  onRequest: _requestAccessibility,
                  onSkip: () => setState(() => _accessibilitySkipped = true),
                  brightness: brightness,
                ),
                const SizedBox(height: 12),
              ],

              _PermissionCard(
                icon: Icons.alarm_outlined,
                iconColor: AppColors.primary,
                title: 'Exact Alarms',
                description:
                    'Schedules 5-min pre-exhaustion and 10-min habit prevention alerts at exact minute precision (falls back to inexact if skipped).',
                isGranted: _exactAlarmsGranted,
                isOptional: true,
                isSkipped: _exactAlarmSkipped,
                onRequest: _requestExactAlarms,
                onSkip: () => setState(() => _exactAlarmSkipped = true),
                brightness: brightness,
              ),
              const SizedBox(height: 12),

              _PermissionCard(
                icon: Icons.battery_charging_full_outlined,
                iconColor: AppColors.success,
                title: 'Battery Exemption',
                description:
                    'Prevents Samsung / Xiaomi from killing the background tracker. Without this, usage syncing may pause after a few hours.',
                isGranted: _batteryExempt,
                isOptional: true,
                isSkipped: _batterySkipped,
                onRequest: _requestBatteryExemption,
                onSkip: () => setState(() => _batterySkipped = true),
                brightness: brightness,
              ),
              const SizedBox(height: 12),

              _PermissionCard(
                icon: Icons.picture_in_picture_alt_outlined,
                iconColor: AppColors.categoryEntertainment,
                title: 'Draw Over Other Apps',
                description:
                    'Backup screen-blocking overlay when Accessibility Guard is off (when neither is granted, high-priority overdrawn notifications are shown).',
                isGranted: _overlayGranted,
                isOptional: true,
                isSkipped: _overlaySkipped,
                onRequest: _requestOverlay,
                onSkip: () => setState(() => _overlaySkipped = true),
                brightness: brightness,
              ),
              const SizedBox(height: 16),

              if (isStandaloneCheck && _restrictedSettingsLikely && !_accessibilityGranted) ...[
                RestrictedSettingsCard(
                  brightness: brightness,
                  onOpenAppInfo: () => ref
                      .read(accessibilityBridgeServiceProvider)
                      .openAppInfoSettings(),
                ),
                const SizedBox(height: 12),
              ],

              CollapsibleOemHintCard(
                guidance: PermissionGuidanceCatalog.forVendor(_oemVendor),
                brightness: brightness,
                showAccessibilityHint: isStandaloneCheck,
              ),

              const SizedBox(height: 24),

              Row(
                children: [
                  Icon(
                    Icons.lock_outline,
                    size: 16,
                    color: isLight
                        ? AppColors.lightSubtext
                        : AppColors.darkSubtext,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'All data stays on your device. Password fields and incognito/private tabs are always skipped.',
                      style: AppTypography.spaceGrotesk(
                        fontSize: 12,
                        color: isLight
                            ? AppColors.lightSubtext
                            : AppColors.darkSubtext,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              NeubrutalistButton.accent(
                label: isStandaloneCheck
                    ? 'Done →'
                    : (_canContinue
                        ? 'Continue →'
                        : 'Grant Required Permissions First'),
                onPressed: isStandaloneCheck
                    ? () {
                        if (context.canPop()) {
                          context.pop();
                        } else {
                          context.go('/dashboard');
                        }
                      }
                    : (_canContinue ? _continue : null),
              ),
              const SizedBox(height: 32),
            ],
          ),
        ),
      ),
    ),
    );
  }

  Widget _sectionLabel(String label, Color color, bool isLight) {
    return Row(
      children: [
        Container(
          width: 4,
          height: 16,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          label,
          style: AppTypography.spaceGrotesk(
            fontSize: 11,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.5,
            color: color,
          ),
        ),
      ],
    );
  }
}

class _AccessibilityPermissionCard extends StatelessWidget {
  final bool isGranted;
  final bool isSkipped;
  final bool consentGiven;
  final ValueChanged<bool> onConsentChanged;
  final VoidCallback onRequest;
  final VoidCallback onSkip;
  final Brightness brightness;

  const _AccessibilityPermissionCard({
    required this.isGranted,
    required this.isSkipped,
    required this.consentGiven,
    required this.onConsentChanged,
    required this.onRequest,
    required this.onSkip,
    required this.brightness,
  });

  @override
  Widget build(BuildContext context) {
    final isLight = brightness == Brightness.light;
    Color bgColor = Colors.transparent;
    if (isGranted) {
      bgColor = AppColors.success.withValues(alpha: isLight ? 0.08 : 0.12);
    } else if (isSkipped) {
      bgColor = AppColors.warning.withValues(alpha: 0.06);
    }

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: NeubrutalistDecorations.standardCard(
        brightness: brightness,
        backgroundColor: bgColor,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color:
                        isLight ? AppColors.lightBorder : AppColors.darkBorder,
                    width: 1.5,
                  ),
                ),
                child: const Icon(Icons.accessibility_new_outlined,
                    color: AppColors.primary, size: 22),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  'Accessibility Guard',
                  style: AppTypography.spaceGrotesk(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: isLight
                        ? AppColors.lightOnBackground
                        : AppColors.darkOnBackground,
                  ),
                ),
              ),
              GestureDetector(
                onTap: isGranted ? null : onRequest,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Container(
                    alignment: Alignment.center,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: isGranted
                        ? AppColors.success
                        : isSkipped
                            ? AppColors.warning.withValues(alpha: 0.2)
                            : AppColors.primary,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(
                      color: isLight
                          ? AppColors.lightBorder
                          : AppColors.darkBorder,
                      width: 2,
                    ),
                  ),
                  child: Text(
                    isGranted
                        ? '✓'
                        : isSkipped
                            ? 'Skipped'
                            : 'Open Settings',
                    style: AppTypography.spaceGrotesk(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: isGranted
                          ? Colors.white
                          : isSkipped
                              ? AppColors.warning
                              : AppColors.lightOnPrimary,
                    ),
                  ),
                ),
              ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            'Needed to (1) close Social/Entertainment apps at 100% budget, (2) block only the over-budget half in split-screen, and (3) keep educational YouTube lectures or GitHub/LeetCode tabs unblocked. Raw titles & full URLs are never saved; incognito and password fields are ignored.',
            style: AppTypography.spaceGrotesk(
              fontSize: 12,
              color: isLight ? AppColors.lightSubtext : AppColors.darkSubtext,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Text(
                  'I consent to on-device window & content checks',
                  style: AppTypography.spaceGrotesk(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: isLight
                        ? AppColors.lightOnBackground
                        : AppColors.darkOnBackground,
                  ),
                ),
              ),
              Switch(
                value: consentGiven,
                onChanged: onConsentChanged,
              ),
            ],
          ),
          if (!isGranted && !isSkipped) ...[
            const SizedBox(height: 4),
            GestureDetector(
              onTap: onSkip,
              child: Text(
                'Skip for now (overlay-only mode)',
                style: AppTypography.spaceGrotesk(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color:
                      isLight ? AppColors.lightSubtext : AppColors.darkSubtext,
                  decoration: TextDecoration.underline,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _PermissionCard extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String title;
  final String description;
  final bool isGranted;
  final bool isOptional;
  final bool isSkipped;
  final VoidCallback onRequest;
  final VoidCallback? onSkip;
  final Brightness brightness;

  const _PermissionCard({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.description,
    required this.isGranted,
    required this.onRequest,
    required this.brightness,
    this.isOptional = false,
    this.isSkipped = false,
    this.onSkip,
  });

  @override
  Widget build(BuildContext context) {
    final isLight = brightness == Brightness.light;

    Color bgColor = Colors.transparent;
    if (isGranted) {
      bgColor = AppColors.success.withValues(alpha: isLight ? 0.08 : 0.12);
    } else if (isSkipped) {
      bgColor = AppColors.warning.withValues(alpha: 0.06);
    }

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: NeubrutalistDecorations.standardCard(
        brightness: brightness,
        backgroundColor: bgColor,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: iconColor.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color:
                        isLight ? AppColors.lightBorder : AppColors.darkBorder,
                    width: 1.5,
                  ),
                ),
                child: Icon(icon, color: iconColor, size: 22),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  title,
                  style: AppTypography.spaceGrotesk(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: isLight
                        ? AppColors.lightOnBackground
                        : AppColors.darkOnBackground,
                  ),
                ),
              ),
              GestureDetector(
                onTap: isGranted ? null : onRequest,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Container(
                    alignment: Alignment.center,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: isGranted
                        ? AppColors.success
                        : isSkipped
                            ? AppColors.warning.withValues(alpha: 0.2)
                            : AppColors.primary,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(
                      color: isLight
                          ? AppColors.lightBorder
                          : AppColors.darkBorder,
                      width: 2,
                    ),
                  ),
                  child: Text(
                    isGranted
                        ? '✓'
                        : isSkipped
                            ? 'Skipped'
                            : 'Allow',
                    style: AppTypography.spaceGrotesk(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: isGranted
                          ? Colors.white
                          : isSkipped
                              ? AppColors.warning
                              : AppColors.lightOnPrimary,
                    ),
                  ),
                ),
              ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            description,
            style: AppTypography.spaceGrotesk(
              fontSize: 12,
              color: isLight ? AppColors.lightSubtext : AppColors.darkSubtext,
              height: 1.4,
            ),
          ),
          if (isOptional && !isGranted && !isSkipped && onSkip != null) ...[
            const SizedBox(height: 8),
            InkWell(
              onTap: onSkip,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    'Skip for now',
                    style: AppTypography.spaceGrotesk(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: isLight
                          ? AppColors.lightSubtext
                          : AppColors.darkSubtext,
                      decoration: TextDecoration.underline,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
