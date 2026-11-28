import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../providers/budget_provider.dart';
import '../../providers/usage_provider.dart';
import '../../theme/app_colors.dart';
import '../../theme/neubrutalist_decorations.dart';
import '../../widgets/sub_page_header.dart';
import '../../widgets/category_icon.dart';
import '../../widgets/neubrutalist_button.dart';

/// Budget Planner screen — set daily time budgets per category.
///
/// Per implementation plan §5.8 (enhanced with merged Limits features):
/// - "Attention Budget" title + lens icon
/// - "DAILY INCOME: 1,440 min" + "REMAINING: Xm" (pink)
/// - Segmented donut ring chart showing allocated %
/// - Category cards with icon, name, allocated pill, "used/limit" display, slider
/// - Weekend Mode toggle (merged from Attention Limits screen)
/// - "Commit Budget" CTA
class BudgetPlannerScreen extends ConsumerStatefulWidget {
  const BudgetPlannerScreen({super.key});

  @override
  ConsumerState<BudgetPlannerScreen> createState() => _BudgetPlannerScreenState();
}

class _BudgetPlannerScreenState extends ConsumerState<BudgetPlannerScreen> {
  bool _weekendMode = false;
  late final AppLifecycleListener _lifecycleListener;

  // Local copy of budget allocations (minutes) — initialised from Riverpod in initState
  late final Map<String, double> _budgets;

  // Live used minutes from categoriesProvider (updated from UsageStatsManager)
  Map<String, int> get _usedLive {
    final cats = ref.read(categoriesProvider);
    return {
      for (final c in cats) _nameFor(c.id): c.spentMinutes,
    };
  }

  static const Map<String, Color> _catColors = {
    'Deep Work': AppColors.categoryDeepWork,
    'Social': AppColors.categorySocial,
    'Learning': AppColors.categoryLearning,
    'Entertainment': AppColors.categoryEntertainment,
    'Utility': AppColors.categoryUtility,
  };

  static const Map<String, IconData> _catIcons = {
    'Deep Work': Icons.psychology_outlined,
    'Social': Icons.chat_bubble_outline,
    'Learning': Icons.school_outlined,
    'Entertainment': Icons.play_circle_outline,
    'Utility': Icons.build_outlined,
  };

  static const _catIdMap = {
    'Deep Work': 'deep_work',
    'Social': 'social',
    'Learning': 'learning',
    'Entertainment': 'entertainment',
    'Utility': 'utility',
  };

  static const _dailyIncome = 1440; // 24h in minutes

  double get _totalAllocated => _budgets.values.fold(0, (s, v) => s + v);
  int get _remaining => _dailyIncome - _totalAllocated.toInt();
  double get _allocatedPct => _totalAllocated / _dailyIncome;

  @override
  void initState() {
    super.initState();
    // Seed local state from Riverpod provider
    final categories = ref.read(categoriesProvider);
    _budgets = {
      for (final cat in categories)
        _nameFor(cat.id): cat.allocatedMinutes.toDouble(),
    };
    _weekendMode = ref.read(activeBudgetProvider).isWeekendMode;

    // Sync live usage so "used/limit" shows real data
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncUsage());
    _lifecycleListener = AppLifecycleListener(onResume: _syncUsage);
  }

  @override
  void dispose() {
    _lifecycleListener.dispose();
    super.dispose();
  }

  Future<void> _syncUsage() async {
    if (!mounted) return;
    try {
      ref.invalidate(categoryMinutesTodayProvider);
      final categoryMinutes =
          await ref.read(categoryMinutesTodayProvider.future);
      if (mounted) {
        ref.read(categoriesProvider.notifier).updateSpentMinutes(categoryMinutes);
      }
    } catch (_) {}
  }

  String _nameFor(String id) {
    const names = {
      'deep_work': 'Deep Work',
      'social': 'Social',
      'learning': 'Learning',
      'entertainment': 'Entertainment',
      'utility': 'Utility',
    };
    return names[id] ?? id;
  }

  void _save(BuildContext context) {
    // Persist slider changes to the shared Riverpod providers (persisted to SharedPreferences)
    final actions = ref.read(budgetActionsProvider);
    for (final entry in _budgets.entries) {
      final id = _catIdMap[entry.key];
      if (id != null) {
        actions.updateAllocation(id, entry.value.round());
      }
    }
    actions.toggleWeekendMode(_weekendMode);
    // Explicit commit — flushes to SharedPreferences
    actions.commitBudget();
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final isLight = brightness == Brightness.light;

    return Scaffold(
      backgroundColor: isLight ? AppColors.lightBackground : AppColors.darkBackground,
      body: SafeArea(
        child: Column(
          children: [
            SubPageHeader(pageTitle: 'Budget'),
            Expanded(
              child: CustomScrollView(
                slivers: [
                  // ── Hero card: donut + stats ──
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
                      child: Container(
                        padding: const EdgeInsets.all(20),
                        decoration: NeubrutalistDecorations.heroCard(brightness: brightness),
                        child: Row(
                          children: [
                            // Donut ring
                            SizedBox(
                              width: 90,
                              height: 90,
                              child: Stack(
                                alignment: Alignment.center,
                                children: [
                                  CustomPaint(
                                    size: const Size(90, 90),
                                    painter: _DonutPainter(budgets: _budgets),
                                  ),
                                  Text(
                                    '${(_allocatedPct * 100).round()}%',
                                    style: GoogleFonts.spaceGrotesk(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w900,
                                      color: isLight
                                          ? AppColors.lightOnBackground
                                          : AppColors.darkOnBackground,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 20),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'DAILY INCOME',
                                    style: GoogleFonts.spaceGrotesk(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: 1.5,
                                      color: isLight
                                          ? AppColors.lightSubtext
                                          : AppColors.darkSubtext,
                                    ),
                                  ),
                                  Text(
                                    '1,440 min',
                                    style: GoogleFonts.spaceGrotesk(
                                      fontSize: 22,
                                      fontWeight: FontWeight.w900,
                                      color: isLight
                                          ? AppColors.lightOnBackground
                                          : AppColors.darkOnBackground,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    'REMAINING',
                                    style: GoogleFonts.spaceGrotesk(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: 1.5,
                                      color: isLight
                                          ? AppColors.lightSubtext
                                          : AppColors.darkSubtext,
                                    ),
                                  ),
                                  Text(
                                    '$_remaining min',
                                    style: GoogleFonts.spaceGrotesk(
                                      fontSize: 22,
                                      fontWeight: FontWeight.w900,
                                      color: AppColors.primary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),

                  // ── Section label ──
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 24, 20, 8),
                      child: Text(
                        'SPENDING CATEGORIES',
                        style: GoogleFonts.spaceGrotesk(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.5,
                          color: isLight ? AppColors.lightSubtext : AppColors.darkSubtext,
                        ),
                      ),
                    ),
                  ),

                  // ── Category slider cards ──
                  SliverList(
                    delegate: SliverChildBuilderDelegate(
                      (context, i) {
                        final cat = _budgets.keys.toList()[i];
                        final allocated = _budgets[cat]!;
                        final usedMap = _usedLive;
                        final used = usedMap[cat] ?? 0;
                        final color = _catColors[cat]!;
                        final h = allocated ~/ 60;
                        final m = allocated.toInt() % 60;

                        return Container(
                          margin: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
                          padding: const EdgeInsets.all(16),
                          decoration: NeubrutalistDecorations.standardCard(brightness: brightness),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  CategoryIcon(
                                    icon: _catIcons[cat]!,
                                    color: color,
                                    size: 38,
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          cat,
                                          style: GoogleFonts.spaceGrotesk(
                                            fontSize: 15,
                                            fontWeight: FontWeight.w700,
                                            color: isLight
                                                ? AppColors.lightOnBackground
                                                : AppColors.darkOnBackground,
                                          ),
                                        ),
                                        // used/limit display (merged from Attention Limits)
                                        Text(
                                          '${used}m / ${allocated.toInt()}m used',
                                          style: GoogleFonts.spaceGrotesk(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w500,
                                            color: used > allocated
                                                ? AppColors.error
                                                : isLight
                                                    ? AppColors.lightSubtext
                                                    : AppColors.darkSubtext,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  // Allocated pill
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 10, vertical: 4),
                                    decoration: NeubrutalistDecorations.pillBadge(
                                      color: color.withValues(alpha: 0.15),
                                      borderColor: color,
                                    ),
                                    child: Text(
                                      h > 0 ? '${h}h ${m}m' : '${m}m',
                                      style: GoogleFonts.spaceGrotesk(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w800,
                                        color: color,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              SliderTheme(
                                data: SliderTheme.of(context).copyWith(
                                  activeTrackColor: color,
                                  thumbColor: color,
                                  inactiveTrackColor: isLight
                                      ? AppColors.lightBorder.withValues(alpha: 0.3)
                                      : AppColors.darkBorder,
                                  overlayColor: color.withValues(alpha: 0.15),
                                  trackHeight: 6,
                                ),
                                child: Slider(
                                  value: allocated,
                                  min: 5,
                                  max: 240,
                                  divisions: 47,
                                  onChanged: (v) =>
                                      setState(() => _budgets[cat] = v),
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                      childCount: _budgets.length,
                    ),
                  ),

                  // ── Weekend Mode toggle (merged from Attention Limits) ──
                  SliverToBoxAdapter(
                    child: Container(
                      margin: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                      padding: const EdgeInsets.all(16),
                      decoration: NeubrutalistDecorations.sectionCard(
                        brightness: brightness,
                        backgroundColor: isLight
                            ? AppColors.primary.withValues(alpha: 0.1)
                            : AppColors.primary.withValues(alpha: 0.08),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 42,
                            height: 42,
                            decoration: BoxDecoration(
                              color: AppColors.primary.withValues(alpha: 0.2),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: const Icon(
                              Icons.weekend_outlined,
                              color: AppColors.primary,
                              size: 22,
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'WEEKEND MODE',
                                  style: GoogleFonts.spaceGrotesk(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                    color: isLight
                                        ? AppColors.lightOnBackground
                                        : AppColors.darkOnBackground,
                                  ),
                                ),
                                Text(
                                  'Relaxed limits on Saturdays & Sundays.',
                                  style: GoogleFonts.spaceGrotesk(
                                    fontSize: 12,
                                    color: isLight
                                        ? AppColors.lightSubtext
                                        : AppColors.darkSubtext,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Switch(
                            value: _weekendMode,
                            onChanged: (v) => setState(() => _weekendMode = v),
                          ),
                        ],
                      ),
                    ),
                  ),

                  const SliverToBoxAdapter(child: SizedBox(height: 16)),
                ],
              ),
            ),

            // ── Commit Budget CTA ──
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
              child: NeubrutalistButton.primary(
                label: 'Commit Budget',
                onPressed: () => _save(context),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DonutPainter extends CustomPainter {
  final Map<String, double> budgets;

  static const Map<String, Color> _catColors = {
    'Deep Work': AppColors.categoryDeepWork,
    'Social': AppColors.categorySocial,
    'Learning': AppColors.categoryLearning,
    'Entertainment': AppColors.categoryEntertainment,
    'Utility': AppColors.categoryUtility,
  };

  _DonutPainter({required this.budgets});

  @override
  void paint(Canvas canvas, Size size) {
    final total = budgets.values.fold(0.0, (s, v) => s + v);
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2 - 6;

    double startAngle = -pi / 2;
    const strokeW = 14.0;

    for (final entry in budgets.entries) {
      final sweep = (entry.value / total) * 2 * pi;
      final paint = Paint()
        ..color = _catColors[entry.key] ?? Colors.grey
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeW
        ..strokeCap = StrokeCap.butt;

      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        startAngle,
        sweep - 0.06,
        false,
        paint,
      );
      startAngle += sweep;
    }
  }

  @override
  bool shouldRepaint(covariant _DonutPainter old) => true;
}
