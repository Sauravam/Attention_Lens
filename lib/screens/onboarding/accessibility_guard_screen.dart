import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../theme/app_typography.dart';
import '../../providers/accessibility_provider.dart';
import '../../providers/onboarding_provider.dart';
import '../../providers/permission_provider.dart';
import '../../providers/protection_mode_provider.dart';
import '../../services/accessibility_bridge_service.dart';
import '../../services/permission_guidance.dart';
import '../../services/protection_mode_service.dart';
import '../../theme/app_colors.dart';
import '../../theme/neubrutalist_decorations.dart';
import '../../widgets/app_logo.dart';
import '../../widgets/neubrutalist_button.dart';
import '../../widgets/permission_tiles.dart';

/// Accessibility Guard onboarding screen (2 persisted steps):
/// - Step 1: On-device disclosure + explicit consent switch
/// - Step 2: Enable in Android Accessibility Settings (or explicit
///   "Skip for now (overlay-only mode)" inherited from the existing card)
class AccessibilityGuardScreen extends ConsumerStatefulWidget {
  const AccessibilityGuardScreen({super.key});

  @override
  ConsumerState<AccessibilityGuardScreen> createState() =>
      _AccessibilityGuardScreenState();
}

class _AccessibilityGuardScreenState
    extends ConsumerState<AccessibilityGuardScreen>
    with WidgetsBindingObserver {
  bool _accessibilityGranted = false;
  bool _didAutoAdvance = false;
  final DebouncedAction _resumeDebouncer = DebouncedAction();
  StreamSubscription<NativePermissionBundle>? _permSub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _subscribeEvents();
    _checkService();
  }

  @override
  void dispose() {
    _resumeDebouncer.cancel();
    _permSub?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _subscribeEvents() {
    try {
      _permSub = ref
          .read(accessibilityBridgeServiceProvider)
          .permissionEventStream
          .listen((bundle) {
        _applyAccessibilityState(bundle.accessibilityEnabled);
      }, onError: (_) {});
    } catch (_) {}
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _resumeDebouncer.schedule(() => _checkService(forceRefresh: true));
    }
  }

  Future<void> _checkService({bool forceRefresh = false}) async {
    final enabled =
        await ref.read(accessibilityBridgeServiceProvider).isEnabled();
    if (!mounted) return;
    _applyAccessibilityState(enabled);
    await ref.read(accessibilityEnabledProvider.notifier).recheck();
    await ref
        .read(permissionProtectionProvider.notifier)
        .recheck(forceRefresh: forceRefresh);
  }

  void _applyAccessibilityState(bool enabled) {
    if (!mounted) return;
    final step = ref.read(onboardingProvider).accessibilityStep;
    setState(() => _accessibilityGranted = enabled);
    if (enabled && step == 2 && !_didAutoAdvance) {
      _didAutoAdvance = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _complete(skipped: false);
        }
      });
    }
  }

  Future<void> _openSettings(bool consentGiven) async {
    if (!consentGiven) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppColors.warning,
          behavior: SnackBarBehavior.floating,
          content: Text(
            'Please turn on the consent toggle first to review how Accessibility is used.',
            style: AppTypography.spaceGrotesk(
              fontWeight: FontWeight.w700,
              color: Colors.black,
            ),
          ),
        ),
      );
      await ref.read(onboardingProvider.notifier).setAccessibilityStep(1);
      return;
    }
    await ref.read(accessibilityBridgeServiceProvider).openSettings();
  }

  Future<void> _continueFromStep1() async {
    await ref.read(onboardingProvider.notifier).setAccessibilityStep(2);
  }

  Future<void> _complete({required bool skipped}) async {
    await ref
        .read(onboardingProvider.notifier)
        .completeAccessibility(skipped: skipped);
    unawaited(
      ref.read(protectionModeProvider.notifier).setOperatingMode(
            skipped ? OperatingMode.basic : OperatingMode.full,
            source: 'onboarding',
          ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final isLight = brightness == Brightness.light;
    final onboardState = ref.watch(onboardingProvider);
    final step = onboardState.accessibilityStep;
    final consentGiven = onboardState.consentGiven;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && step == 2) {
          ref.read(onboardingProvider.notifier).setAccessibilityStep(1);
        }
      },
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
                    'ACCESSIBILITY GUARD · STEP $step OF 2',
                    style: AppTypography.spaceGrotesk(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: AppColors.primary,
                      letterSpacing: 1.2,
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                Text(
                  step == 1
                      ? 'Protect focus &\ncontent limits'
                      : 'Enable Accessibility\nGuard in Settings',
                  style: AppTypography.spaceGrotesk(
                    fontSize: 30,
                    fontWeight: FontWeight.w900,
                    color: isLight
                        ? AppColors.lightOnBackground
                        : AppColors.darkOnBackground,
                    height: 1.15,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  step == 1
                      ? 'Optional: Review Full Protection vs Basic Mode (no Accessibility, recommended if your banking apps check Accessibility) before continuing.'
                      : 'Open Android Accessibility Settings for Full Protection, or choose Basic Mode below — both track budgets accurately.',
                  style: AppTypography.spaceGrotesk(
                    fontSize: 14,
                    color:
                        isLight ? AppColors.lightSubtext : AppColors.darkSubtext,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 24),

                if (step == 1)
                  _buildStep1Card(
                    brightness: brightness,
                    isLight: isLight,
                    consentGiven: consentGiven,
                  )
                else ...[
                  _buildStep2Card(
                    brightness: brightness,
                    isLight: isLight,
                    consentGiven: consentGiven,
                  ),
                  if (ref
                          .watch(permissionProtectionProvider)
                          .restrictedSettingsLikely &&
                      !_accessibilityGranted) ...[
                    const SizedBox(height: 16),
                    RestrictedSettingsCard(
                      brightness: brightness,
                      onOpenAppInfo: () => ref
                          .read(accessibilityBridgeServiceProvider)
                          .openAppInfoSettings(),
                    ),
                  ],
                  const SizedBox(height: 16),
                  CollapsibleOemHintCard(
                    guidance: PermissionGuidanceCatalog.forVendor(
                      ref.watch(permissionProtectionProvider).oemVendor,
                    ),
                    brightness: brightness,
                    showBatteryHint: false,
                  ),
                ],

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
                        'All data stays on your device. Raw video titles & full URLs are never saved; incognito and password/payment fields are always skipped.',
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
                const SizedBox(height: 24),

                if (step == 1) ...[
                  NeubrutalistButton.accent(
                    label: 'Continue to Step 2 →',
                    onPressed: _continueFromStep1,
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: () => _complete(skipped: true),
                      icon: const Icon(Icons.account_balance_outlined, size: 18),
                      label: Text(
                        'Use Basic Mode (Banking-Safe, Skip Accessibility)',
                        textAlign: TextAlign.center,
                        style: AppTypography.spaceGrotesk(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ] else ...[
                  NeubrutalistButton.accent(
                    label: _accessibilityGranted
                        ? 'Continue with Full Mode →'
                        : 'Enable Accessibility Service First',
                    onPressed: _accessibilityGranted
                        ? () => _complete(skipped: false)
                        : null,
                  ),
                  const SizedBox(height: 14),
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    runSpacing: 8,
                    spacing: 12,
                    children: [
                      GestureDetector(
                        onTap: () => ref
                            .read(onboardingProvider.notifier)
                            .setAccessibilityStep(1),
                        child: Text(
                          '← Back to Step 1',
                          style: AppTypography.spaceGrotesk(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: isLight
                                ? AppColors.lightOnBackground
                                : AppColors.darkOnBackground,
                          ),
                        ),
                      ),
                      if (!_accessibilityGranted)
                        TextButton(
                          onPressed: () => _complete(skipped: true),
                          child: Text(
                            'Skip for now (overlay-only mode)',
                            style: AppTypography.spaceGrotesk(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: isLight
                                  ? AppColors.lightSubtext
                                  : AppColors.darkSubtext,
                              decoration: TextDecoration.underline,
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 32),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildStep1Card({
    required Brightness brightness,
    required bool isLight,
    required bool consentGiven,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: NeubrutalistDecorations.standardCard(
        brightness: brightness,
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
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: isLight
                        ? AppColors.lightOnBackground
                        : AppColors.darkOnBackground,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            'Needed to (1) close Social/Entertainment apps at 100% budget, (2) block only the over-budget half in split-screen, and (3) keep educational YouTube lectures or GitHub/LeetCode tabs unblocked. Raw titles & full URLs are never saved; incognito and password fields are ignored.',
            style: AppTypography.spaceGrotesk(
              fontSize: 13,
              color: isLight ? AppColors.lightSubtext : AppColors.darkSubtext,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: AppColors.primary.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: isLight ? AppColors.lightBorder : AppColors.darkBorder,
                width: 1.5,
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'I consent to on-device window & content checks',
                    style: AppTypography.spaceGrotesk(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: isLight
                          ? AppColors.lightOnBackground
                          : AppColors.darkOnBackground,
                    ),
                  ),
                ),
                Switch(
                  value: consentGiven,
                  onChanged: (v) =>
                      ref.read(onboardingProvider.notifier).setConsent(v),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStep2Card({
    required Brightness brightness,
    required bool isLight,
    required bool consentGiven,
  }) {
    final bgColor = _accessibilityGranted
        ? (isLight ? const Color(0xFFDCFCE7) : const Color(0xFF0E2A1B))
        : (isLight ? AppColors.lightSurface : AppColors.darkSurface);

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
                child: const Icon(Icons.settings_accessibility_outlined,
                    color: AppColors.primary, size: 22),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'System Accessibility Service',
                      style: AppTypography.spaceGrotesk(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: isLight
                            ? AppColors.lightOnBackground
                            : AppColors.darkOnBackground,
                      ),
                    ),
                    Text(
                      _accessibilityGranted
                          ? 'Active & protecting budgets'
                          : 'Find "Attention Lens" under Installed services',
                      style: AppTypography.spaceGrotesk(
                        fontSize: 12,
                        color: isLight
                            ? AppColors.lightSubtext
                            : AppColors.darkSubtext,
                      ),
                    ),
                  ],
                ),
              ),
              GestureDetector(
                onTap: _accessibilityGranted
                    ? null
                    : () => _openSettings(consentGiven),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: _accessibilityGranted
                        ? AppColors.success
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
                    _accessibilityGranted ? '✓' : 'Open Settings',
                    style: AppTypography.spaceGrotesk(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: _accessibilityGranted
                          ? Colors.white
                          : AppColors.lightOnPrimary,
                    ),
                  ),
                ),
              ),
            ],
          ),
          if (!consentGiven && !_accessibilityGranted) ...[
            const SizedBox(height: 12),
            Text(
              'Consent is currently off. Turn on consent in Step 1 to open Accessibility Settings, or skip below for overlay-only mode.',
              style: AppTypography.spaceGrotesk(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: AppColors.warning,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
