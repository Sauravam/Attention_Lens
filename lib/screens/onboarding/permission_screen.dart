import 'package:disable_battery_optimization/disable_battery_optimization.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:system_alert_window/system_alert_window.dart';
import '../../providers/permission_provider.dart';
import '../../theme/app_colors.dart';
import '../../theme/neubrutalist_decorations.dart';
import '../../widgets/app_logo.dart';
import '../../widgets/neubrutalist_button.dart';
import '../../services/background_worker.dart';

/// Onboarding Step 1 — Request all permissions needed for full functionality.
///
/// Required (blocks Continue button):
///   1. Usage Access      — UsageStatsManager (system settings dialog)
///   2. Notifications     — POST_NOTIFICATIONS (runtime prompt, Android 13+)
///
/// Recommended (does not block Continue, but shown with warning if skipped):
///   3. Battery Exemption — Prevents OEM from killing the background tracker
///   4. Overlay Window    — Draws hard nudge on top of Entertainment apps
class PermissionScreen extends ConsumerStatefulWidget {
  const PermissionScreen({super.key});

  @override
  ConsumerState<PermissionScreen> createState() => _PermissionScreenState();
}

class _PermissionScreenState extends ConsumerState<PermissionScreen>
    with WidgetsBindingObserver {
  // ── Permission states ───────────────────────────────────────────────────
  bool _usageGranted = false;
  bool _notificationsGranted = false;
  bool _batteryExempt = false;
  bool _overlayGranted = false;

  // Whether the user tapped "Skip" on the optional permissions
  bool _batterySkipped = false;
  bool _overlaySkipped = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _checkAll();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Re-check permissions when the user returns from a system settings screen.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _checkAll();
  }

  Future<void> _checkAll() async {
    final usageGranted = await _checkUsagePermission();
    final notifGranted = await Permission.notification.isGranted;
    final batteryExempt =
        await DisableBatteryOptimization.isBatteryOptimizationDisabled
            ?? false;
    final overlayGranted =
        await SystemAlertWindow.checkPermissions(prefMode: SystemWindowPrefMode.OVERLAY)
            ?? false;

    if (mounted) {
      setState(() {
        _usageGranted = usageGranted;
        _notificationsGranted = notifGranted;
        _batteryExempt = batteryExempt;
        _overlayGranted = overlayGranted;
      });

      // Notify the router guard so it can auto-advance when permission is granted
      if (usageGranted) {
        await ref
            .read(usagePermissionNotifierProvider.notifier)
            .recheck();
      }
    }
  }

  Future<bool> _checkUsagePermission() async {
    try {
      final channel = MethodChannel('com.attentionlens/usage_stats');
      return await channel.invokeMethod<bool>('hasUsagePermission') ?? false;
    } catch (_) {
      return false;
    }
  }

  // ── Permission request handlers ─────────────────────────────────────────

  Future<void> _requestUsageAccess() async {
    try {
      final channel = MethodChannel('com.attentionlens/usage_stats');
      await channel.invokeMethod('openUsageSettings');
    } catch (_) {
      await openAppSettings();
    }
  }

  Future<void> _requestNotifications() async {
    final status = await Permission.notification.request();
    setState(() => _notificationsGranted = status.isGranted);
  }

  Future<void> _requestBatteryExemption() async {
    // Step 1: Standard Android battery optimization dialog.
    await DisableBatteryOptimization.showDisableBatteryOptimizationSettings();

    // Step 2: Manufacturer-specific (Samsung "Sleeping apps", Xiaomi MIUI, etc.)
    // This is a no-op on stock Android — safe to call on all devices.
    await DisableBatteryOptimization
        .showDisableManufacturerBatteryOptimizationSettings(
      'Attention Lens needs to stay active in the background',
      'Go to: Battery > Background usage limits > Never sleeping apps, and add Attention Lens.',
    );

    await _checkAll();
  }

  Future<void> _requestOverlay() async {
    await SystemAlertWindow.requestPermissions(
      prefMode: SystemWindowPrefMode.OVERLAY,
    );
    await _checkAll();
  }

  // ── Navigation ───────────────────────────────────────────────────────

  Future<void> _continue() async {
    // Notify the router provider so the redirect guard can fire
    await ref.read(usagePermissionNotifierProvider.notifier).recheck();
    // Schedule the background sync
    await BackgroundWorker.schedulePeriodicSync();
    if (!mounted) return;

    // Check if onboarding is already complete (re-grant flow from Settings)
    final prefs = await SharedPreferences.getInstance();
    final onboardingDone = prefs.getBool('onboarding_complete') ?? false;
    if (!mounted) return;

    if (onboardingDone) {
      // User came here from Settings or from a permission-revoke redirect—
      // send them straight back to the dashboard.
      context.go('/dashboard');
    } else {
      // First-time onboarding — proceed to app categorization step.
      context.go('/onboarding/categorize-apps');
    }
  }

  bool get _canContinue => _usageGranted && _notificationsGranted;

  // ── Build ───────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final isLight = brightness == Brightness.light;

    return Scaffold(
      backgroundColor:
          isLight ? AppColors.lightBackground : AppColors.darkBackground,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 32),

              // ── Logo ─────────────────────────────────────────────────
              const Center(child: AppLogo.medium()),
              const SizedBox(height: 20),

              // ── Step indicator ────────────────────────────────────────
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(100),
                  border: Border.all(color: AppColors.primary, width: 1.5),
                ),
                child: Text(
                  'STEP 1 OF 2',
                  style: GoogleFonts.spaceGrotesk(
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
                style: GoogleFonts.spaceGrotesk(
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
                'Two required + two recommended permissions.',
                style: GoogleFonts.spaceGrotesk(
                  fontSize: 15,
                  color:
                      isLight ? AppColors.lightSubtext : AppColors.darkSubtext,
                ),
              ),

              const SizedBox(height: 24),
              _sectionLabel('REQUIRED', AppColors.error, isLight),
              const SizedBox(height: 12),

              // ── Usage Access ──────────────────────────────────────────
              _PermissionCard(
                icon: Icons.bar_chart_rounded,
                iconColor: AppColors.info,
                title: 'Usage Access',
                description:
                    'Lets us read how long you spend in each app to track your attention budget.',
                isGranted: _usageGranted,
                onRequest: _requestUsageAccess,
                brightness: brightness,
              ),
              const SizedBox(height: 12),

              // ── Notifications ─────────────────────────────────────────
              _PermissionCard(
                icon: Icons.notifications_outlined,
                iconColor: AppColors.warning,
                title: 'Notifications',
                description:
                    'Sends you AI-powered nudges when you\'re about to exceed a category limit.',
                isGranted: _notificationsGranted,
                onRequest: _requestNotifications,
                brightness: brightness,
              ),

              const SizedBox(height: 24),
              _sectionLabel('RECOMMENDED', AppColors.info, isLight),
              const SizedBox(height: 4),
              Text(
                'Skip these now, but the background tracker may stop working on Samsung / Xiaomi devices.',
                style: GoogleFonts.spaceGrotesk(
                  fontSize: 12,
                  color:
                      isLight ? AppColors.lightSubtext : AppColors.darkSubtext,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 12),

              // ── Battery Exemption ──────────────────────────────────────
              _PermissionCard(
                icon: Icons.battery_charging_full_outlined,
                iconColor: AppColors.success,
                title: 'Battery Exemption',
                description:
                    'Prevents Samsung / Xiaomi from killing the 15-min background tracker. Without this, usage syncing may stop after a few hours.',
                isGranted: _batteryExempt,
                isOptional: true,
                isSkipped: _batterySkipped,
                onRequest: _requestBatteryExemption,
                onSkip: () => setState(() => _batterySkipped = true),
                brightness: brightness,
              ),
              const SizedBox(height: 12),

              // ── System Overlay ─────────────────────────────────────────
              _PermissionCard(
                icon: Icons.picture_in_picture_alt_outlined,
                iconColor: AppColors.categoryEntertainment,
                title: 'Draw Over Other Apps',
                description:
                    'Allows the AI to show a hard nudge overlay directly on top of YouTube / Instagram when your budget is overdrawn.',
                isGranted: _overlayGranted,
                isOptional: true,
                isSkipped: _overlaySkipped,
                onRequest: _requestOverlay,
                onSkip: () => setState(() => _overlaySkipped = true),
                brightness: brightness,
              ),

              const SizedBox(height: 32),

              // ── Privacy note ──────────────────────────────────────────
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
                      'All data stays on your device. Nothing is shared with any server.',
                      style: GoogleFonts.spaceGrotesk(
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

              // ── Continue button ───────────────────────────────────────
              NeubrutalistButton.accent(
                label: _canContinue
                    ? 'Continue →'
                    : 'Grant Required Permissions First',
                onPressed: _canContinue ? _continue : null,
              ),
              const SizedBox(height: 32),
            ],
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
          style: GoogleFonts.spaceGrotesk(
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

// ── Permission Card ──────────────────────────────────────────────────────────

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
              // Icon box
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: iconColor.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: isLight
                        ? AppColors.lightBorder
                        : AppColors.darkBorder,
                    width: 1.5,
                  ),
                ),
                child: Icon(icon, color: iconColor, size: 22),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  title,
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: isLight
                        ? AppColors.lightOnBackground
                        : AppColors.darkOnBackground,
                  ),
                ),
              ),
              // Status / Allow button
              GestureDetector(
                onTap: isGranted ? null : onRequest,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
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
                    style: GoogleFonts.spaceGrotesk(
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
            ],
          ),
          const SizedBox(height: 10),
          Text(
            description,
            style: GoogleFonts.spaceGrotesk(
              fontSize: 12,
              color: isLight ? AppColors.lightSubtext : AppColors.darkSubtext,
              height: 1.4,
            ),
          ),
          // Skip option for optional permissions
          if (isOptional && !isGranted && !isSkipped && onSkip != null) ...[
            const SizedBox(height: 8),
            GestureDetector(
              onTap: onSkip,
              child: Text(
                'Skip for now',
                style: GoogleFonts.spaceGrotesk(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: isLight
                      ? AppColors.lightSubtext
                      : AppColors.darkSubtext,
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
