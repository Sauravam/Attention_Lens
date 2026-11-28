import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../models/category.dart';
import '../../theme/app_colors.dart';
import '../../theme/neubrutalist_decorations.dart';
import '../../widgets/app_header.dart';
import '../../widgets/category_icon.dart';
import '../../widgets/neubrutalist_button.dart';
import '../../widgets/budget_alert_overlay.dart';
import '../../widgets/usage_permission_dialog.dart';
import '../../providers/budget_provider.dart';
import '../../providers/nudge_provider.dart';
import '../../providers/permission_provider.dart';
import '../../providers/usage_provider.dart'
    show categoryMinutesTodayProvider, hourlyUsageProvider;
import '../../providers/risk_prediction_provider.dart';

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
      // Re-check permission on every resume (handles mid-session revocation)
      await ref.read(usagePermissionNotifierProvider.notifier).recheck();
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

    // ── Hard budget alert (100% exceeded) — shows full-screen overlay ──
    ref.listen<OverBudgetAlert?>(overBudgetAlertProvider, (_, alert) {
      if (alert == null || !mounted) return;
      // Mark immediately so repeat syncs don't re-trigger this session
      markCategoryAlerted(ref, alert.category.id);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        BudgetAlertOverlay.show(
          context,
          categoryName: alert.category.name,
          categoryId: alert.category.id,
          overspentMinutes: alert.overspentMinutes,
          suggestion: alert.suggestion,
          onViewBudget: () => context.push('/budget/edit'),
        );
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
              style: GoogleFonts.spaceGrotesk(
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
              child: AppHeader(
                title: 'Dashboard',
                onAvatarTap: () => context.go('/settings'),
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
                        style: GoogleFonts.spaceGrotesk(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.5,
                          color: isLight ? AppColors.lightSubtext : AppColors.darkSubtext,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text(
                            '${remaining}m',
                            style: GoogleFonts.spaceGrotesk(
                              fontSize: 56,
                              fontWeight: FontWeight.w900,
                              color: balanceColor,
                              height: 1.0,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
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
                                style: GoogleFonts.spaceGrotesk(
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
                          Text(
                            '${totalSpent}m used',
                            style: GoogleFonts.spaceGrotesk(
                              fontSize: 11,
                              color: isLight ? AppColors.lightSubtext : AppColors.darkSubtext,
                            ),
                          ),
                          Text(
                            '${totalAllocated ~/ 60}h ${totalAllocated % 60}m budget',
                            style: GoogleFonts.spaceGrotesk(
                              fontSize: 11,
                              color: isLight ? AppColors.lightSubtext : AppColors.darkSubtext,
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
                                      style: GoogleFonts.spaceGrotesk(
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
                                  style: GoogleFonts.spaceGrotesk(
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
                            style: GoogleFonts.spaceGrotesk(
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
                                      style: GoogleFonts.spaceGrotesk(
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
                              style: GoogleFonts.spaceGrotesk(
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
                                style: GoogleFonts.spaceGrotesk(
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
                                style: GoogleFonts.spaceGrotesk(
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
                    Text(
                      'DIGITAL WALLETS',
                      style: GoogleFonts.spaceGrotesk(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.5,
                        color: isLight ? AppColors.lightSubtext : AppColors.darkSubtext,
                      ),
                    ),
                    GestureDetector(
                      onTap: () => context.push('/budget/edit'),
                      child: Text(
                        'EDIT →',
                        style: GoogleFonts.spaceGrotesk(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: AppColors.primary,
                          letterSpacing: 1.0,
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

                  return Container(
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
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    cat.name,
                                    style: GoogleFonts.spaceGrotesk(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w700,
                                      color: isLight
                                          ? AppColors.lightOnBackground
                                          : AppColors.darkOnBackground,
                                    ),
                                  ),
                                  Text(
                                    '${cat.spentMinutes}m / ${cat.allocatedMinutes}m',
                                    style: GoogleFonts.spaceGrotesk(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                      color: statusColor,
                                    ),
                                  ),
                                ],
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
                            ],
                          ),
                        ),
                      ],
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
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.5,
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

            const SliverToBoxAdapter(child: SizedBox(height: 24)),
          ],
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
