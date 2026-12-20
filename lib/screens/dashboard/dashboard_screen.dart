import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../theme/app_typography.dart';
import '../../models/category.dart';
import '../../theme/app_colors.dart';
import '../../theme/neubrutalist_decorations.dart';
import '../../widgets/app_header.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/category_icon.dart';
import '../../widgets/neubrutalist_button.dart';
import '../../widgets/budget_alert_overlay.dart';
import '../../widgets/usage_permission_dialog.dart';
import '../../providers/accessibility_provider.dart';
import '../../providers/allowed_apps_provider.dart';
import '../../providers/budget_provider.dart';
import '../../providers/coaching_provider.dart';
import '../../providers/notification_prefs_provider.dart';
import '../../providers/nudge_provider.dart';
import '../../providers/permission_provider.dart';
import '../../providers/protection_mode_provider.dart';
import '../../providers/timer_provider.dart' show focusSessionRevisionProvider;
import '../../providers/usage_provider.dart'
    show
        categoryMinutesTodayProvider,
        hourlyUsageProvider,
        todayAppGroupsProvider;
import '../../providers/risk_prediction_provider.dart';
import '../../router/app_router.dart';
import '../../services/app_icon_service.dart';
import '../../services/budget_coach_service.dart';
import '../../services/overdrawn_presentation_coordinator.dart';
import '../../services/protection_mode_service.dart';
import '../../services/usage_aggregation_service.dart';

/// Dashboard screen — wired to Riverpod providers.
///
/// Per implementation plan §5.4:
/// - REMAINING BALANCE hero card with burn rate badge
/// - ⚡ Focus Now + + Budget action buttons
/// - Digital Wallets — category cards with used/total + progress bars
/// - Daily Spending — 24h area chart
class DashboardScreen extends ConsumerStatefulWidget {
  const DashboardScreen({super.key});

  @override
  ConsumerState<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends ConsumerState<DashboardScreen> {
  late final AppLifecycleListener _lifecycleListener;

  @override
  void initState() {
    super.initState();
    // Sync once immediately on first open
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncUsage());

    // Re-sync every time user returns from another app
    _lifecycleListener = AppLifecycleListener(
      onResume: _syncUsage,
    );
  }

  @override
  void dispose() {
    _lifecycleListener.dispose();
    super.dispose();
  }

  /// Fetch live usage → invalidate cached providers → push spentMinutes into wallets.
  /// Also checks if permission was revoked mid-session and shows the re-grant dialog.
  Future<void> _syncUsage() async {
    if (!mounted) return;
    try {
      // Sync native pause events, refresh daily lock, & re-check permissions in parallel
      await Future.wait([
        syncNativePauseEvents(ref),
        ref.read(budgetActionsProvider).refreshForDate(),
        ref.read(accessibilityEnabledProvider.notifier).recheck(),
        ref.read(usagePermissionNotifierProvider.notifier).recheck(),
        ref.read(protectionModeProvider.notifier).refreshFromNative(),
      ]);
      ref.invalidate(nativeEnforcementHealthProvider);
      final granted = ref.read(usagePermissionGrantedProvider) ?? false;
      if (!granted) {
        if (mounted) await UsagePermissionDialog.show(context);
        return;
      }

      // Invalidate so FutureProviders re-fetch fresh data
      ref.invalidate(categoryMinutesTodayProvider);
      ref.invalidate(hourlyUsageProvider);

      final categoryMinutes =
          await ref.read(categoryMinutesTodayProvider.future);
      if (mounted) {
        ref
            .read(categoriesProvider.notifier)
            .updateSpentMinutes(categoryMinutes);
        await ref.read(coachingCoordinatorProvider).syncSchedules();
      }
    } catch (_) {
      // Ignore if permission not granted
    }
  }

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final isLight = brightness == Brightness.light;

    final categories = ref.watch(categoriesProvider);
    final remaining = ref.watch(remainingMinutesProvider);
    final burnRate = ref.watch(burnRateProvider);
    final hourlyUsageAsync = ref.watch(hourlyUsageProvider);
    final highestRisk = ref.watch(highestRiskProvider);
    final outlierState = ref.watch(outlierNotifierProvider);
    final paceMap = ref.watch(coachPaceMapProvider);
    final accEnabledAsync = ref.watch(accessibilityEnabledProvider);
    final modeState = ref.watch(protectionModeProvider);
    final permState = ref.watch(permissionProtectionProvider);
    final notifPrefs = ref.watch(notificationPrefsProvider);
    final nativeHealth = ref.watch(nativeEnforcementHealthProvider).valueOrNull;
    final usageGranted = ref.watch(usagePermissionGrantedProvider);

    String? protectionInactiveReason;
    if (!notifPrefs.protectionEnabled) {
      protectionInactiveReason = 'Master Protection is turned off';
    } else if (usageGranted == false) {
      protectionInactiveReason = 'Usage Access permission is off';
    } else if (nativeHealth?.missedEnforcementReason != null &&
        nativeHealth!.missedEnforcementReason!.isNotEmpty) {
      protectionInactiveReason = nativeHealth.missedEnforcementReason!;
    } else if (modeState.mode == OperatingMode.basic &&
        !permState.isLoading &&
        !permState.overlayGranted &&
        usageGranted != null) {
      protectionInactiveReason = 'Draw Over Other Apps permission is off';
    }
    final showProtectionBanner = protectionInactiveReason != null;
    final showAccBanner = !showProtectionBanner &&
        modeState.mode == OperatingMode.full &&
        accEnabledAsync.hasValue &&
        accEnabledAsync.value == false;

    // Refresh spent totals when a Focus Timer session finishes
    ref.listen<int>(focusSessionRevisionProvider, (_, _) => _syncUsage());

    // ── Hard budget alert (100% exceeded) — single-source idempotent presentation ──
    ref.listen<AsyncValue<OverBudgetAlert?>>(overBudgetAlertProvider,
        (_, next) {
      final alert = next.valueOrNull;
      if (alert == null || !mounted) return;

      final lifecycle = WidgetsBinding.instance.lifecycleState;
      final isForeground = lifecycle == null || lifecycle == AppLifecycleState.resumed;
      final currentPath = GoRouterState.of(context).uri.path;
      final coordinator = ref.read(overdrawnPresentationCoordinatorProvider);
      final shouldPresent = coordinator.tryBeginPresentation(
        OverdrawnPresentationEvent(
          dateKey: OverdrawnPresentationCoordinator.todayKey(),
          categoryId: alert.category.id,
          eventId: 'in_app_${alert.category.id}_${alert.overspentMinutes}',
          source: 'in_app_dialog',
        ),
        isAppInForeground: isForeground,
        currentRoute: currentPath,
      );
      if (!shouldPresent) return;

      // Mark immediately so repeat syncs don't re-trigger this session
      markCategoryAlerted(ref, alert.category.id);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) {
          coordinator.markDismissed();
          return;
        }
        BudgetAlertOverlay.show(
          context,
          categoryName: alert.category.name,
          categoryId: alert.category.id,
          overspentMinutes: alert.overspentMinutes,
          allocatedMinutes: alert.category.allocatedMinutes,
          spentMinutes: alert.category.spentMinutes,
          packageId: alert.packageId,
          appName: alert.appName,
          suggestion: alert.suggestion,
          onViewBudget: () {
            if (alert.suggestionId != null) {
              ref.read(suggestionEngineProvider).recordFeedback(
                    categoryId: alert.category.id,
                    suggestionId: alert.suggestionId!,
                    userAction: 'accepted',
                  );
            }
            context.push('/budget/edit');
          },
        ).whenComplete(() => coordinator.markDismissed());
      });
    });

    // ── Soft nudge (80% approaching) — shows SnackBar ──
    ref.listen<Category?>(approachingLimitProvider, (_, cat) {
      if (cat == null || !mounted) return;
      markSoftAlerted(ref, cat.id);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AppColors.warning,
            behavior: SnackBarBehavior.floating,
            margin: const EdgeInsets.all(16),
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12)),
            content: Text(
              '⏰ Approaching ${cat.name} limit — ${cat.allocatedMinutes - cat.spentMinutes}m remaining',
              style: AppTypography.spaceGrotesk(
                  fontWeight: FontWeight.w600,
                  color: Colors.black87),
            ),
            duration: const Duration(seconds: 4),
          ),
        );
      });
    });

    final totalAllocated = ref.watch(totalAllocatedProvider);

    Color balanceColor = AppColors.success;
    if (remaining <= 0) {
      balanceColor = AppColors.error;
    } else if (remaining < 60) {
      balanceColor = AppColors.warning;
    }

    final totalSpent = ref.watch(totalSpentProvider);

    return Scaffold(
      backgroundColor: isLight ? AppColors.lightBackground : AppColors.darkBackground,
      body: SafeArea(
        child: CustomScrollView(
          slivers: [
            // ── Header ──
            SliverToBoxAdapter(
              child: AppHeader(title: 'Dashboard'),
            ),

            // ── Non-blocking Protection Not Active / Accessibility Guard banner ──
            if (showProtectionBanner || showAccBanner)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                  child: Material(
                    color: Colors.transparent,
                    child: InkWell(
                      onTap: () =>
                          context.push('/settings/permissions-protection'),
                      borderRadius: BorderRadius.circular(14),
                      child: Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: isLight
                              ? const Color(0xFFFEF3C7)
                              : const Color(0xFF3B2806),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: isLight
                                ? const Color(0xFFB45309)
                                : const Color(0xFFF59E0B),
                            width: 2,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: isLight
                                  ? AppColors.lightShadow
                                  : AppColors.darkShadow,
                              offset: const Offset(3, 3),
                            ),
                          ],
                        ),
                        child: LayoutBuilder(
                          builder: (context, constraints) {
                            final narrow = constraints.maxWidth < 250;
                            final iconBadge = Container(
                              width: 38,
                              height: 38,
                              decoration: BoxDecoration(
                                color: isLight
                                    ? const Color(0xFFFDE68A)
                                    : const Color(0xFF5A3E0A),
                                borderRadius: BorderRadius.circular(9),
                                border: Border.all(
                                  color: isLight
                                      ? const Color(0xFFB45309)
                                      : const Color(0xFFF59E0B),
                                  width: 1.5,
                                ),
                              ),
                              child: Icon(
                                showProtectionBanner
                                    ? Icons.warning_amber_rounded
                                    : Icons.accessibility_new_outlined,
                                color: isLight
                                    ? const Color(0xFF78350F)
                                    : const Color(0xFFFDE68A),
                                size: 20,
                              ),
                            );
                            final textCol = Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  showProtectionBanner
                                      ? 'Protection is not active: $protectionInactiveReason'
                                      : 'Accessibility Guard is off',
                                  style: AppTypography.spaceGrotesk(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w800,
                                    color: isLight
                                        ? const Color(0xFF451A03)
                                        : const Color(0xFFFEF3C7),
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  showProtectionBanner
                                      ? 'Tap Fix to review permissions, battery settings, or Overlay Doctor.'
                                      : 'Overlay-only mode active. Tap to enable app blocking & YouTube/browser detection.',
                                  style: AppTypography.spaceGrotesk(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w500,
                                    color: isLight
                                        ? const Color(0xFF78350F)
                                        : const Color(0xFFFDE68A),
                                    height: 1.35,
                                  ),
                                ),
                              ],
                            );
                            final ctaBadge = Container(
                              constraints: const BoxConstraints(minHeight: 48),
                              alignment: Alignment.center,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 8,
                              ),
                              decoration: NeubrutalistDecorations.pillBadge(
                                color: AppColors.primary,
                                borderColor: AppColors.lightBorder,
                              ),
                              child: Text(
                                showProtectionBanner ? 'Fix' : 'Re-enable',
                                style: AppTypography.spaceGrotesk(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                  color: AppColors.lightOnPrimary,
                                ),
                              ),
                            );
                            if (narrow) {
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Row(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      iconBadge,
                                      const SizedBox(width: 10),
                                      Expanded(child: textCol),
                                    ],
                                  ),
                                  const SizedBox(height: 10),
                                  ctaBadge,
                                ],
                              );
                            }
                            return Row(
                              children: [
                                iconBadge,
                                const SizedBox(width: 12),
                                Expanded(child: textCol),
                                const SizedBox(width: 8),
                                ctaBadge,
                              ],
                            );
                          },
                        ),
                      ),
                    ),
                  ),
                ),
              )
            else if (accEnabledAsync.valueOrNull == true)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: () => context.push(AppRoutes.allowedApps),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 11,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.surfaceSuccess(brightness),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: AppColors.borderSuccess(brightness),
                          width: 1.8,
                        ),
                      ),
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final narrow = constraints.maxWidth < 250;
                          if (narrow) {
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Icon(
                                      Icons.verified_user_rounded,
                                      color: AppColors.onSurfaceSuccess(
                                        brightness,
                                      ),
                                      size: 20,
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Text(
                                        'Protection active · ${ref.watch(allowedAppsProvider.select((s) => s.allowedCount))} Allowed Apps protected',
                                        style: AppTypography.spaceGrotesk(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w800,
                                          color: AppColors.onSurfaceSuccess(
                                            brightness,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                Align(
                                  alignment: Alignment.centerRight,
                                  child: Text(
                                    'Manage →',
                                    style: AppTypography.spaceGrotesk(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w800,
                                      color: AppColors.onSurfaceSuccess(
                                        brightness,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            );
                          }
                          return Row(
                            children: [
                              Icon(
                                Icons.verified_user_rounded,
                                color: AppColors.onSurfaceSuccess(brightness),
                                size: 20,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  'Protection active · ${ref.watch(allowedAppsProvider.select((s) => s.allowedCount))} Allowed Apps protected',
                                  style: AppTypography.spaceGrotesk(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w800,
                                    color: AppColors.onSurfaceSuccess(brightness),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                'Manage →',
                                style: AppTypography.spaceGrotesk(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                  color: AppColors.onSurfaceSuccess(brightness),
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                  ),
                ),
              ),

            if (!ref.watch(
                  allowedAppsProvider.select((s) => s.newAppPrompt),
                ).isEmpty)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: Builder(
                    builder: (context) {
                      final prompt = ref.watch(
                        allowedAppsProvider.select((s) => s.newAppPrompt),
                      );
                      final first = prompt.apps.first;
                      final title = prompt.apps.length == 1
                          ? 'New app: ${first.appLabel}. Pick a category / allow it?'
                          : '${prompt.apps.length} new apps installed (${first.appLabel}, ...). Review them?';
                      return Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: AppColors.surfaceInfo(brightness),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: AppColors.borderInfo(brightness),
                            width: 1.8,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              title,
                              style: AppTypography.spaceGrotesk(
                                fontSize: 13,
                                fontWeight: FontWeight.w800,
                                color: AppColors.onSurfaceInfo(brightness),
                              ),
                            ),
                            const SizedBox(height: 6),
                            Row(
                              children: [
                                FilledButton(
                                  onPressed: () =>
                                      context.push(AppRoutes.allowedApps),
                                  child: const Text('Review'),
                                ),
                                const SizedBox(width: 8),
                                TextButton(
                                  onPressed: () => ref
                                      .read(allowedAppsProvider.notifier)
                                      .dismissNewAppPrompt(),
                                  child: Text(
                                    'Dismiss',
                                    style: AppTypography.spaceGrotesk(
                                      fontWeight: FontWeight.w700,
                                      color:
                                          AppColors.onSurfaceInfo(brightness),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ),

            // ── One-tap Payment Mode / Operating Mode bar ──
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 2, 20, 8),
                child: _DashboardPaymentModeCard(
                  brightness: brightness,
                  modeState: modeState,
                  onTogglePayment: () async {
                    final notifier = ref.read(protectionModeProvider.notifier);
                    if (modeState.isPaymentModeActive) {
                      await notifier.disablePaymentMode(
                        source: 'dashboard_toggle',
                      );
                    } else {
                      final res = await notifier.enablePaymentMode(
                        durationMinutes:
                            ProtectionModePolicy.defaultPaymentDurationMinutes,
                        source: 'dashboard_toggle',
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
                    }
                  },
                  onOpenCompatibility: () =>
                      context.push(AppRoutes.compatibilityHelp),
                ),
              ),
            ),

            // ── REMAINING BALANCE hero card ──
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
                child: Container(
                  padding: const EdgeInsets.all(20),
                  decoration: NeubrutalistDecorations.heroCard(brightness: brightness),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'REMAINING BALANCE',
                        style: AppTypography.spaceGrotesk(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.2,
                          color: isLight ? AppColors.lightSubtext : AppColors.darkSubtext,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        crossAxisAlignment: WrapCrossAlignment.end,
                        spacing: 10,
                        runSpacing: 8,
                        children: [
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Text(
                              '${remaining}m',
                              style: AppTypography.spaceGrotesk(
                                fontSize: 56,
                                fontWeight: FontWeight.w900,
                                color: AppColors.accessibleColorForRaw(
                                  balanceColor,
                                  brightness,
                                ),
                                height: 1.0,
                              ),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                              decoration: NeubrutalistDecorations.pillBadge(
                                color: isLight
                                    ? AppColors.lightOnBackground
                                    : AppColors.darkSurfaceElevated,
                                borderColor: isLight ? AppColors.lightBorder : AppColors.darkBorder,
                              ),
                              child: Text(
                                '🔥 ${burnRate.minutesPerHour.toStringAsFixed(1)}m/hr',
                                style: AppTypography.spaceGrotesk(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: isLight
                                      ? AppColors.lightSurface
                                      : AppColors.darkOnBackground,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: totalAllocated > 0
                              ? (totalSpent / totalAllocated).clamp(0.0, 1.0)
                              : 0.0,
                          minHeight: 10,
                          backgroundColor: isLight
                              ? AppColors.lightBorder.withValues(alpha: 0.3)
                              : AppColors.darkBorder,
                          valueColor: AlwaysStoppedAnimation<Color>(balanceColor),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Flexible(
                            child: Text(
                              '${totalSpent}m used',
                              overflow: TextOverflow.ellipsis,
                              style: AppTypography.spaceGrotesk(
                                fontSize: 11,
                                color: isLight ? AppColors.lightSubtext : AppColors.darkSubtext,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              '${totalAllocated ~/ 60}h ${totalAllocated % 60}m budget',
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.right,
                              style: AppTypography.spaceGrotesk(
                                fontSize: 11,
                                color: isLight ? AppColors.lightSubtext : AppColors.darkSubtext,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),

            // ── Action buttons ──
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: NeubrutalistButton.accent(
                        label: '⚡ Focus Now',
                        onPressed: () => context.go('/timer'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: NeubrutalistButton.secondary(
                        label: '+ Budget',
                        onPressed: () => context.push('/budget/edit'),
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // ── AI Insight card ──────────────────────────────────────────────
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
                child: highestRisk.when(
                  loading: () => const SizedBox.shrink(),
                  error: (e, _) => const SizedBox.shrink(),
                  data: (prediction) {
                    if (prediction == null) return const SizedBox.shrink();

                    final riskColor = prediction.riskLevel == 'high'
                        ? AppColors.error
                        : prediction.riskLevel == 'medium'
                            ? AppColors.warning
                            : AppColors.info;

                    final riskEmoji = prediction.riskLevel == 'high'
                        ? '⚠️'
                        : prediction.riskLevel == 'medium'
                            ? '🔔'
                            : '📊';

                    return Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: riskColor.withValues(
                            alpha: isLight ? 0.07 : 0.12),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: riskColor.withValues(alpha: 0.5),
                          width: 1.5,
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // ── Header row ──
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                  color: riskColor.withValues(alpha: 0.15),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      '$riskEmoji AI INSIGHT',
                                      style: AppTypography.spaceGrotesk(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: 1.2,
                                        color: riskColor,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const Spacer(),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(
                                  color: riskColor,
                                  borderRadius: BorderRadius.circular(20),
                                ),
                                child: Text(
                                  prediction.riskLevel.toUpperCase(),
                                  style: AppTypography.spaceGrotesk(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w800,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          // ── Reasoning text ──
                          Text(
                            prediction.reasoning,
                            style: AppTypography.spaceGrotesk(
                              fontSize: 13,
                              color: isLight
                                  ? AppColors.lightOnBackground
                                  : AppColors.darkOnBackground,
                              height: 1.5,
                            ),
                          ),
                          // ── Suggestion chip ──
                          if (prediction.suggestion != null) ...
                          [
                            const SizedBox(height: 10),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 6),
                              decoration: BoxDecoration(
                                color: riskColor.withValues(alpha: 0.1),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color:
                                      riskColor.withValues(alpha: 0.3),
                                  width: 1,
                                ),
                              ),
                              child: Row(
                                children: [
                                  Icon(Icons.lightbulb_outline,
                                      size: 14, color: riskColor),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      prediction.suggestion!,
                                      style: AppTypography.spaceGrotesk(
                                        fontSize: 12,
                                        color: riskColor,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                          // ── EMA baseline footer ──
                          if (prediction.baselineMinutes != null &&
                              prediction.projectedMinutes != null) ...
                          [
                            const SizedBox(height: 8),
                            Text(
                              '${prediction.timeWindow}  ·  Typical: ${prediction.baselineMinutes}m  ·  Projected: ${prediction.projectedMinutes}m',
                              style: AppTypography.spaceGrotesk(
                                fontSize: 10,
                                color: isLight
                                    ? AppColors.lightSubtext
                                    : AppColors.darkSubtext,
                              ),
                            ),
                          ],
                        ],
                      ),
                    );
                  },
                ),
              ),
            ),

            // ── Outlier Day toggle ───────────────────────────────────────────
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
                child: outlierState.when(
                  loading: () => const SizedBox.shrink(),
                  error: (e, _) => const SizedBox.shrink(),
                  data: (isOutlier) => Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                      color: isOutlier
                          ? AppColors.warning.withValues(alpha: 0.08)
                          : (isLight
                              ? AppColors.lightSurface
                              : AppColors.darkSurface),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: isOutlier
                            ? AppColors.warning.withValues(alpha: 0.4)
                            : (isLight
                                ? AppColors.lightBorder
                                : AppColors.darkBorder),
                        width: 1.5,
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          isOutlier
                              ? Icons.event_busy_outlined
                              : Icons.event_available_outlined,
                          size: 18,
                          color: isOutlier
                              ? AppColors.warning
                              : (isLight
                                  ? AppColors.lightSubtext
                                  : AppColors.darkSubtext),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                isOutlier
                                    ? 'Outlier Day — AI ignoring today'
                                    : 'Mark as Outlier Day',
                                style: AppTypography.spaceGrotesk(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: isOutlier
                                      ? AppColors.warning
                                      : (isLight
                                          ? AppColors.lightOnBackground
                                          : AppColors.darkOnBackground),
                                ),
                              ),
                              Text(
                                isOutlier
                                    ? 'Sick day / travel / holiday excluded from your baseline'
                                    : 'Sick day, travel or holiday? Exclude from AI baseline.',
                                style: AppTypography.spaceGrotesk(
                                  fontSize: 11,
                                  color: isLight
                                      ? AppColors.lightSubtext
                                      : AppColors.darkSubtext,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Switch.adaptive(
                          value: isOutlier,
                          activeThumbColor: AppColors.warning,
                          onChanged: (_) => ref
                              .read(outlierNotifierProvider.notifier)
                              .toggle(),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),

            // ── Digital Wallets label ──
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 24, 20, 10),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Flexible(
                      child: Text(
                        'DIGITAL WALLETS',
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.spaceGrotesk(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.2,
                          color: isLight ? AppColors.lightSubtext : AppColors.darkSubtext,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    GestureDetector(
                      onTap: () => context.push('/budget/edit'),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Text(
                          'EDIT →',
                          style: AppTypography.spaceGrotesk(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: AppColors.accentText(brightness),
                            letterSpacing: 1.0,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // ── Wallet cards ──
            SliverList(
              delegate: SliverChildBuilderDelegate(
                (context, i) {
                  final cat = categories[i];
                  final pct = cat.usagePct;
                  Color statusColor = AppColors.success;
                  if (pct >= 1.0) {
                    statusColor = AppColors.error;
                  } else if (pct >= 0.8) {
                    statusColor = AppColors.warning;
                  }

                  final iconData = _iconForCategory(cat.id);
                  final color = Color(cat.colorValue);
                  final pace = paceMap[cat.id];

                  return GestureDetector(
                    onTap: () => _showWalletDetailSheet(context, cat),
                    child: Container(
                      margin: const EdgeInsets.symmetric(horizontal: 20, vertical: 5),
                      padding: const EdgeInsets.all(14),
                      decoration: NeubrutalistDecorations.standardCard(brightness: brightness),
                      child: Row(
                        children: [
                          CategoryIcon(icon: iconData, color: color, size: 42),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                LayoutBuilder(
                                  builder: (context, constraints) {
                                    final titleText = Text(
                                      cat.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppTypography.spaceGrotesk(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w700,
                                        color: isLight
                                            ? AppColors.lightOnBackground
                                            : AppColors.darkOnBackground,
                                      ),
                                    );
                                    final statCluster = Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Flexible(
                                          child: Text(
                                            '${cat.spentMinutes}m / ${cat.allocatedMinutes}m',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: AppTypography.spaceGrotesk(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w700,
                                              color:
                                                  AppColors.accessibleColorForRaw(
                                                statusColor,
                                                brightness,
                                              ),
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 4),
                                        Icon(
                                          Icons.chevron_right_rounded,
                                          size: 16,
                                          color: AppColors.secondaryText(
                                            brightness,
                                          ),
                                        ),
                                      ],
                                    );
                                    if (constraints.maxWidth < 155) {
                                      return Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          titleText,
                                          const SizedBox(height: 2),
                                          statCluster,
                                        ],
                                      );
                                    }
                                    return Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.spaceBetween,
                                      children: [
                                        Flexible(child: titleText),
                                        const SizedBox(width: 8),
                                        statCluster,
                                      ],
                                    );
                                  },
                                ),
                                const SizedBox(height: 8),
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(3),
                                  child: LinearProgressIndicator(
                                    value: pct,
                                    minHeight: 8,
                                    backgroundColor: isLight
                                        ? AppColors.lightBorder.withValues(alpha: 0.3)
                                        : AppColors.darkBorder,
                                    valueColor: AlwaysStoppedAnimation<Color>(statusColor),
                                  ),
                                ),
                                if (pace != null) ...[
                                  const SizedBox(height: 6),
                                  Text(
                                    pace.dashboardPaceLine,
                                    style: AppTypography.spaceGrotesk(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                      color: pace.feasibility ==
                                              CoachFeasibility.impossible
                                          ? AppColors.error
                                          : pace.feasibility ==
                                                  CoachFeasibility.completed
                                              ? AppColors.categoryTextColor(
                                                  'deep_work',
                                                  brightness,
                                                )
                                              : (isLight
                                                  ? AppColors.lightSubtext
                                                  : AppColors.darkSubtext),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
                childCount: categories.length,
              ),
            ),

            // ── Daily Spending label ──
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 24, 20, 10),
                child: Text(
                  'DAILY SPENDING',
                  style: AppTypography.spaceGrotesk(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.2,
                    color: isLight ? AppColors.lightSubtext : AppColors.darkSubtext,
                  ),
                ),
              ),
            ),

            // ── 24h area chart ──
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Container(
                  height: 160,
                  padding: const EdgeInsets.all(16),
                  decoration: NeubrutalistDecorations.chartCard(brightness: brightness),
                  child: RepaintBoundary(
                    child: CustomPaint(
                      size: const Size(double.infinity, 128),
                      painter: _AreaChartPainter(
                        data: hourlyUsageAsync.when(
                          data: (d) => d,
                          loading: () => List<int>.filled(24, 0),
                          error: (_, _) => List<int>.filled(24, 0),
                        ),
                        isLight: isLight,
                      ),
                    ),
                  ),
                ),
              ),
            ),

            const SliverToBoxAdapter(child: SizedBox(height: 24)),
          ],
        ),
      ),
    );
  }

  void _showWalletDetailSheet(BuildContext context, Category cat) {
    final brightness = Theme.of(context).brightness;
    final fg = AppColors.primaryText(brightness);
    final sub = AppColors.secondaryText(brightness);
    final groups = ref.read(todayAppGroupsProvider).valueOrNull ?? const [];
    final iconService = ref.read(appIconServiceProvider);

    final contributors = <({AggregatedAppGroup group, int mins})>[];
    for (final g in groups) {
      final mins = g.categoryBreakdown[cat.id] ?? 0;
      if (mins > 0) {
        contributors.add((group: g, mins: mins));
      }
    }
    contributors.sort((a, b) => b.mins.compareTo(a.mins));
    if (contributors.isNotEmpty) {
      iconService.warmVisiblePackages(
        contributors.take(12).map((c) => c.group.packageId).toList(),
      );
    }

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.surfaceFor(brightness),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    '${cat.name} Breakdown',
                    style: AppTypography.spaceGrotesk(
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                      color: fg,
                    ),
                  ),
                  Text(
                    '${cat.spentMinutes}m / ${cat.allocatedMinutes}m',
                    style: AppTypography.spaceGrotesk(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      color: AppColors.categoryTextColor(cat.id, brightness),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (contributors.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Text(
                    'No apps recorded in ${cat.name} today.',
                    style: AppTypography.spaceGrotesk(fontSize: 14, color: sub),
                  ),
                )
              else
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 320),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: contributors.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (_, idx) {
                      final item = contributors[idx];
                      return Row(
                        children: [
                          AppIcon(
                            packageId: item.group.packageId,
                            appLabel: item.group.appName,
                            categoryId: cat.id,
                            size: 38,
                            iconService: iconService,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  item.group.appName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppTypography.spaceGrotesk(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                    color: fg,
                                  ),
                                ),
                                if (item.group.hasContentSplits)
                                  Text(
                                    'Content-aware attribution',
                                    style: AppTypography.spaceGrotesk(
                                      fontSize: 12,
                                      color: sub,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          Text(
                            '${item.mins}m',
                            style: AppTypography.spaceGrotesk(
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                              color: AppColors.categoryTextColor(
                                  cat.id, brightness),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  IconData _iconForCategory(String id) {
    switch (id) {
      case 'deep_work':    return Icons.psychology_outlined;
      case 'social':       return Icons.chat_bubble_outline;
      case 'learning':     return Icons.school_outlined;
      case 'entertainment':return Icons.play_circle_outline;
      case 'utility':      return Icons.build_outlined;
      default:             return Icons.circle_outlined;
    }
  }
}

class _AreaChartPainter extends CustomPainter {
  final List<int> data;
  final bool isLight;

  _AreaChartPainter({required this.data, required this.isLight});

  @override
  void paint(Canvas canvas, Size size) {
    if (data.length < 2) return;
    final maxVal = data.reduce((a, b) => a > b ? a : b).toDouble();
    if (maxVal == 0) return;

    final chartH = size.height - 20;
    final step = size.width / (data.length - 1);

    final points = <Offset>[];
    for (int i = 0; i < data.length; i++) {
      points.add(Offset(i * step, chartH - (data[i] / maxVal) * chartH));
    }

    // Area fill
    final areaPath = Path()..moveTo(0, chartH);
    for (final p in points) { areaPath.lineTo(p.dx, p.dy); }
    areaPath.lineTo(size.width, chartH);
    areaPath.close();

    canvas.drawPath(
      areaPath,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            AppColors.primary.withValues(alpha: 0.5),
            AppColors.primary.withValues(alpha: 0.05),
          ],
        ).createShader(Rect.fromLTWH(0, 0, size.width, chartH)),
    );

    // Line
    final linePath = Path();
    for (int i = 0; i < points.length; i++) {
      i == 0 ? linePath.moveTo(points[i].dx, points[i].dy)
              : linePath.lineTo(points[i].dx, points[i].dy);
    }
    canvas.drawPath(
      linePath,
      Paint()
        ..color = AppColors.primary
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5
        ..strokeJoin = StrokeJoin.round,
    );

    // X-axis labels
    final labels = ['12AM', '6AM', '12PM', '6PM', 'NOW'];
    for (int i = 0; i < labels.length; i++) {
      final x = i * size.width / (labels.length - 1);
      final tp = TextPainter(
        text: TextSpan(
          text: labels[i],
          style: TextStyle(
            fontSize: 9,
            fontWeight: FontWeight.w600,
            color: isLight ? AppColors.lightSubtext : AppColors.darkSubtext,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(x - tp.width / 2, chartH + 4));
    }
  }

  @override
  bool shouldRepaint(covariant _AreaChartPainter old) =>
      old.data != data || old.isLight != isLight;
}

class _DashboardPaymentModeCard extends StatelessWidget {
  final Brightness brightness;
  final ProtectionModeState modeState;
  final VoidCallback onTogglePayment;
  final VoidCallback onOpenCompatibility;

  const _DashboardPaymentModeCard({
    required this.brightness,
    required this.modeState,
    required this.onTogglePayment,
    required this.onOpenCompatibility,
  });

  @override
  Widget build(BuildContext context) {
    final isPayment = modeState.isPaymentModeActive;
    final isBasic = modeState.mode == OperatingMode.basic;
    final bg = isPayment
        ? AppColors.surfaceWarning(brightness)
        : (isBasic
            ? AppColors.surfaceInfo(brightness)
            : (brightness == Brightness.light
                ? AppColors.lightSurface
                : AppColors.darkSurface));
    final border = isPayment
        ? AppColors.borderWarning(brightness)
        : (isBasic
            ? AppColors.borderInfo(brightness)
            : (brightness == Brightness.light
                ? AppColors.lightBorder
                : AppColors.darkBorder));
    final fg = isPayment
        ? AppColors.onSurfaceWarning(brightness)
        : (isBasic
            ? AppColors.onSurfaceInfo(brightness)
            : AppColors.primaryText(brightness));
    final sub = isPayment || isBasic
        ? fg.withValues(alpha: 0.88)
        : AppColors.secondaryText(brightness);

    final rem = modeState.remainingPaymentDuration(DateTime.now());
    final remMins = rem.inMinutes;
    final subtitle = isPayment
        ? (modeState.isTimedPaymentMode
            ? 'Overlay is off in Payment-safe mode · ~${remMins > 0 ? remMins : 1}m left (${modeState.paymentUsedToday}/${modeState.maxPaymentPerDay} used today)'
            : 'Overlay is off in Payment-safe mode · Banking & UPI uninterrupted')
        : (isBasic
            ? 'Basic Mode active · UsageStats protection (No Accessibility)'
            : 'Quick 15m pause for UPI & banking (${modeState.paymentRemainingToday}/${modeState.maxPaymentPerDay} left today)');

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: border, width: 1.6),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final narrow = constraints.maxWidth < 290;
          final header = Row(
            children: [
              Icon(
                isPayment
                    ? Icons.payments_rounded
                    : (isBasic
                        ? Icons.account_balance_outlined
                        : Icons.shield_outlined),
                size: 18,
                color: fg,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isPayment
                          ? 'Payment Mode Active'
                          : (isBasic
                              ? 'Banking-Safe Basic Mode'
                              : 'Banking / UPI Payment Mode'),
                      style: AppTypography.spaceGrotesk(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: fg,
                      ),
                    ),
                    Text(
                      subtitle,
                      style: AppTypography.spaceGrotesk(
                        fontSize: 12,
                        color: sub,
                        height: 1.3,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );

          final actions = Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FilledButton(
                onPressed: onTogglePayment,
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  foregroundColor: AppColors.lightOnPrimary,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  minimumSize: const Size(0, 36),
                ),
                child: Text(
                  isPayment ? 'Resume' : 'Pause 15m',
                  style: AppTypography.spaceGrotesk(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: AppColors.lightOnPrimary,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Banking & UPI Compatibility Help',
                onPressed: onOpenCompatibility,
                icon: Icon(Icons.help_outline_rounded, size: 18, color: fg),
                visualDensity: VisualDensity.compact,
              ),
            ],
          );

          if (narrow) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                header,
                const SizedBox(height: 8),
                actions,
              ],
            );
          }
          return Row(
            children: [
              Expanded(child: header),
              const SizedBox(width: 8),
              actions,
            ],
          );
        },
      ),
    );
  }
}
