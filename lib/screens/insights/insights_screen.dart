import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../providers/budget_provider.dart' show categoriesProvider;
import '../../providers/usage_provider.dart';
import '../../theme/app_colors.dart';
import '../../theme/neubrutalist_decorations.dart';
import '../../widgets/app_header.dart';
import '../../widgets/category_icon.dart';

/// Insights screen — live weekly and category-level analytics.
///
/// Data sources:
///  - 7-day bar chart: SQLite `daily_usage` via [weeklyDailyTotalsProvider]
///  - Category bars: SQLite weekly aggregates via [weeklyCategoryTotalsProvider]
///  - Top apps today: live [todayEntriesProvider] from UsageStatsManager
///  - Daily budget line: categoriesProvider total
class InsightsScreen extends ConsumerStatefulWidget {
  const InsightsScreen({super.key});

  @override
  ConsumerState<InsightsScreen> createState() => _InsightsScreenState();
}

class _InsightsScreenState extends ConsumerState<InsightsScreen> {
  late final AppLifecycleListener _lifecycleListener;

  static const _weekLabels = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

  static const _catConfig = [
    ('deep_work', 'Deep Work', AppColors.categoryDeepWork,
        Icons.psychology_outlined),
    ('social', 'Social', AppColors.categorySocial,
        Icons.chat_bubble_outline),
    ('entertainment', 'Entertainment', AppColors.categoryEntertainment,
        Icons.play_circle_outline),
    ('learning', 'Learning', AppColors.categoryLearning,
        Icons.school_outlined),
    ('utility', 'Utility', AppColors.categoryUtility,
        Icons.build_outlined),
  ];

  @override
  void initState() {
    super.initState();
    _lifecycleListener = AppLifecycleListener(onResume: _refresh);
  }

  @override
  void dispose() {
    _lifecycleListener.dispose();
    super.dispose();
  }

  void _refresh() {
    if (!mounted) return;
    ref.invalidate(weeklyDailyTotalsProvider);
    ref.invalidate(weeklyCategoryTotalsProvider);
    ref.invalidate(todayEntriesProvider);
  }

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final isLight = brightness == Brightness.light;

    final weeklyAsync = ref.watch(weeklyDailyTotalsProvider);
    final categoryAsync = ref.watch(weeklyCategoryTotalsProvider);
    final topAppsAsync = ref.watch(todayEntriesProvider);
    final categories = ref.watch(categoriesProvider);

    // Total daily budget in minutes
    final totalBudget =
        categories.fold<int>(0, (s, c) => s + c.allocatedMinutes);

    return Scaffold(
      backgroundColor:
          isLight ? AppColors.lightBackground : AppColors.darkBackground,
      body: SafeArea(
        child: RefreshIndicator(
          color: AppColors.primary,
          onRefresh: () async => _refresh(),
          child: CustomScrollView(
          slivers: [
            SliverToBoxAdapter(child: AppHeader(title: 'Insights')),

            // ── Weekly summary cards ──
            SliverToBoxAdapter(
              child: weeklyAsync.when(
                loading: () => const Padding(
                  padding: EdgeInsets.all(20),
                  child: Center(child: CircularProgressIndicator()),
                ),
                error: (e, _) => _summaryRow(
                    brightness: brightness, weekTotal: 0, days: 7),
                data: (data) {
                  final weekTotal = data.fold<int>(0, (s, v) => s + v);
                  return _summaryRow(
                      brightness: brightness,
                      weekTotal: weekTotal,
                      days: 7);
                },
              ),
            ),

            // ── 7-day bar chart ──
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _SectionLabel('7-DAY USAGE', isLight: isLight),
                    const SizedBox(height: 12),
                    Container(
                      height: 180,
                      padding: const EdgeInsets.all(16),
                      decoration: NeubrutalistDecorations.chartCard(
                          brightness: brightness),
                      child: weeklyAsync.when(
                        loading: () =>
                            const Center(child: CircularProgressIndicator()),
                        error: (e, _) => Center(
                          child: Text('No history yet',
                              style: GoogleFonts.spaceGrotesk(
                                  color: isLight
                                      ? AppColors.lightSubtext
                                      : AppColors.darkSubtext)),
                        ),
                        data: (data) {
                          // Fill to 7 entries, pad if DB has fewer days
                          final padded = List<int>.filled(7, 0);
                          for (int i = 0; i < data.length && i < 7; i++) {
                            padded[i] = data[i];
                          }
                          return CustomPaint(
                            size: const Size(double.infinity, 148),
                            painter: _BarChartPainter(
                              data: padded,
                              labels: _weekLabels,
                              budget: totalBudget > 0 ? totalBudget : 360,
                              isLight: isLight,
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // ── Category breakdown ──
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 24, 20, 0),
                child: _SectionLabel('CATEGORY BREAKDOWN (7 DAYS)',
                    isLight: isLight),
              ),
            ),

            categoryAsync.when(
              loading: () => const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.all(20),
                  child: Center(child: CircularProgressIndicator()),
                ),
              ),
              error: (e, _) =>
                  const SliverToBoxAdapter(child: SizedBox.shrink()),
              data: (catMap) {
                final total =
                    catMap.values.fold<int>(0, (s, v) => s + v);
                if (total == 0) {
                  return SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: Center(
                        child: Text(
                          'No category data yet.\nStart using your phone and check back tomorrow!',
                          textAlign: TextAlign.center,
                          style: GoogleFonts.spaceGrotesk(
                            fontSize: 13,
                            color: isLight
                                ? AppColors.lightSubtext
                                : AppColors.darkSubtext,
                          ),
                        ),
                      ),
                    ),
                  );
                }
                return SliverList(
                  delegate: SliverChildBuilderDelegate(
                    (ctx, i) {
                      final (id, name, color, icon) = _catConfig[i];
                      final minutes = catMap[id] ?? 0;
                      if (minutes == 0) return const SizedBox.shrink();
                      final pct = minutes / total;
                      return Container(
                        margin: const EdgeInsets.symmetric(
                            horizontal: 20, vertical: 5),
                        padding: const EdgeInsets.all(14),
                        decoration: NeubrutalistDecorations.standardCard(
                            brightness: brightness),
                        child: Row(
                          children: [
                            CategoryIcon(
                                icon: icon, color: color, size: 42),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment:
                                    CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: [
                                      Text(name,
                                          style: GoogleFonts.spaceGrotesk(
                                            fontSize: 14,
                                            fontWeight: FontWeight.w700,
                                            color: isLight
                                                ? AppColors
                                                    .lightOnBackground
                                                : AppColors
                                                    .darkOnBackground,
                                          )),
                                      Text(
                                        '${minutes ~/ 60}h ${minutes % 60}m  (${(pct * 100).round()}%)',
                                        style: GoogleFonts.spaceGrotesk(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                          color: color,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  ClipRRect(
                                    borderRadius:
                                        BorderRadius.circular(3),
                                    child: LinearProgressIndicator(
                                      value: pct,
                                      minHeight: 8,
                                      backgroundColor: isLight
                                          ? AppColors.lightBorder
                                          : AppColors.darkBorder,
                                      valueColor:
                                          AlwaysStoppedAnimation(color),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                    childCount: _catConfig.length,
                  ),
                );
              },
            ),

            // ── Top apps today (live) ──
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 24, 20, 10),
                child: _SectionLabel('TOP APPS THIS WEEK', isLight: isLight),
              ),
            ),

            topAppsAsync.when(
              loading: () => const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.all(12),
                  child: Center(child: CircularProgressIndicator()),
                ),
              ),
              error: (e, _) =>
                  const SliverToBoxAdapter(child: SizedBox.shrink()),
              data: (entries) {
                final top = entries.take(8).toList();
                if (top.isEmpty) {
                  return SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 20, vertical: 12),
                      child: Text(
                        'No app usage data yet today.',
                        style: GoogleFonts.spaceGrotesk(
                          fontSize: 13,
                          color: isLight
                              ? AppColors.lightSubtext
                              : AppColors.darkSubtext,
                        ),
                      ),
                    ),
                  );
                }
                return SliverList(
                  delegate: SliverChildBuilderDelegate(
                    (ctx, i) {
                      final entry = top[i];
                      final (icon, color) = _categoryVisuals(
                          entry.categoryId);
                      return Container(
                        margin: const EdgeInsets.symmetric(
                            horizontal: 20, vertical: 4),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 12),
                        decoration: NeubrutalistDecorations.standardCard(
                            brightness: brightness),
                        child: Row(
                          children: [
                            Text(
                              '#${i + 1}',
                              style: GoogleFonts.spaceGrotesk(
                                fontSize: 14,
                                fontWeight: FontWeight.w900,
                                color: isLight
                                    ? AppColors.lightSubtext
                                    : AppColors.darkSubtext,
                              ),
                            ),
                            const SizedBox(width: 12),
                            CategoryIcon(
                                icon: icon, color: color, size: 38),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                entry.appName,
                                style: GoogleFonts.spaceGrotesk(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                  color: isLight
                                      ? AppColors.lightOnBackground
                                      : AppColors.darkOnBackground,
                                ),
                              ),
                            ),
                            Text(
                              _formatMinutes(entry.minutesSpent),
                              style: GoogleFonts.spaceGrotesk(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: color,
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                    childCount: top.length,
                  ),
                );
              },
            ),

            const SliverToBoxAdapter(child: SizedBox(height: 24)),
          ],
        ),
        ), // RefreshIndicator child
      ),
    );
  }

  // ── Helpers ─────────────────────────────────────────────────────────────────

  Widget _summaryRow(
      {required Brightness brightness,
      required int weekTotal,
      required int days}) {
    final avgPerDay = days > 0 ? weekTotal ~/ days : 0;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Row(
        children: [
          Expanded(
            child: _SummaryCard(
              label: 'Week Total',
              value:
                  '${weekTotal ~/ 60}h ${weekTotal % 60}m',
              color: AppColors.info,
              brightness: brightness,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: _SummaryCard(
              label: 'Daily Avg',
              value: '${avgPerDay ~/ 60}h ${avgPerDay % 60}m',
              color: AppColors.success,
              brightness: brightness,
            ),
          ),
        ],
      ),
    );
  }

  static String _formatMinutes(int m) {
    if (m < 60) return '${m}m';
    final h = m ~/ 60;
    final min = m % 60;
    return min == 0 ? '${h}h' : '${h}h ${min}m';
  }

  static (IconData, Color) _categoryVisuals(String catId) {
    return switch (catId) {
      'deep_work' =>
        (Icons.psychology_outlined, AppColors.categoryDeepWork),
      'social' =>
        (Icons.chat_bubble_outline, AppColors.categorySocial),
      'entertainment' =>
        (Icons.play_circle_outline, AppColors.categoryEntertainment),
      'learning' =>
        (Icons.school_outlined, AppColors.categoryLearning),
      _ => (Icons.build_outlined, AppColors.categoryUtility),
    };
  }
}

// ── Sub-widgets ───────────────────────────────────────────────────────────────

class _SectionLabel extends StatelessWidget {
  final String text;
  final bool isLight;

  const _SectionLabel(this.text, {required this.isLight});

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: GoogleFonts.spaceGrotesk(
        fontSize: 11,
        fontWeight: FontWeight.w700,
        letterSpacing: 1.5,
        color: isLight ? AppColors.lightSubtext : AppColors.darkSubtext,
      ),
    );
  }
}

class _SummaryCard extends StatelessWidget {
  final String label;
  final String value;
  final Color color;
  final Brightness brightness;

  const _SummaryCard(
      {required this.label,
      required this.value,
      required this.color,
      required this.brightness});

  @override
  Widget build(BuildContext context) {
    final isLight = brightness == Brightness.light;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration:
          NeubrutalistDecorations.standardCard(brightness: brightness),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label.toUpperCase(),
            style: GoogleFonts.spaceGrotesk(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              letterSpacing: 1.0,
              color:
                  isLight ? AppColors.lightSubtext : AppColors.darkSubtext,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            value,
            style: GoogleFonts.spaceGrotesk(
              fontSize: 22,
              fontWeight: FontWeight.w900,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

// ── Bar chart painter (accepts real data) ────────────────────────────────────

class _BarChartPainter extends CustomPainter {
  final List<int> data;
  final List<String> labels;
  final int budget;
  final bool isLight;

  _BarChartPainter(
      {required this.data,
      required this.labels,
      required this.budget,
      required this.isLight});

  @override
  void paint(Canvas canvas, Size size) {
    final maxVal = data.isEmpty
        ? budget.toDouble()
        : (data.reduce((a, b) => a > b ? a : b) * 1.2).toDouble();
    if (maxVal == 0) return;

    final barWidth = (size.width - 32) / data.length;
    final chartHeight = size.height - 28;

    final bgPaint = Paint()
      ..color = (isLight ? AppColors.lightBorder : AppColors.darkBorder)
          .withValues(alpha: 0.5);
    final barPaint = Paint()..style = PaintingStyle.fill;
    final budgetPaint = Paint()
      ..color = AppColors.primary
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke;

    for (int i = 0; i < data.length; i++) {
      final x = i * barWidth + barWidth * 0.2;
      final bw = barWidth * 0.6;
      final barH = (data[i] / maxVal) * chartHeight;

      canvas.drawRRect(
        RRect.fromRectAndRadius(
            Rect.fromLTWH(x, 0, bw, chartHeight),
            const Radius.circular(4)),
        bgPaint,
      );

      barPaint.color = (data[i] > budget && budget > 0)
          ? AppColors.warning
          : AppColors.categoryDeepWork;
      if (barH > 0) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
              Rect.fromLTWH(x, chartHeight - barH, bw, barH),
              const Radius.circular(4)),
          barPaint,
        );
      }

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
      tp.paint(canvas, Offset(x + bw / 2 - tp.width / 2, chartHeight + 4));
    }

    // Budget line
    if (budget > 0) {
      final budgetY = chartHeight - (budget / maxVal) * chartHeight;
      if (budgetY >= 0 && budgetY <= chartHeight) {
        canvas.drawLine(
            Offset(0, budgetY), Offset(size.width, budgetY), budgetPaint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _BarChartPainter old) =>
      old.data != data || old.budget != budget;
}
