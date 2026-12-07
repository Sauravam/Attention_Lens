import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../theme/app_typography.dart';
import '../../providers/budget_provider.dart' show categoriesProvider;
import '../../providers/insights_provider.dart';
import '../../providers/usage_provider.dart';
import '../../services/app_icon_service.dart';
import '../../services/local_db_service.dart';
import '../../services/usage_aggregation_service.dart';
import '../../theme/app_colors.dart';
import '../../theme/neubrutalist_decorations.dart';
import '../../widgets/app_header.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/category_icon.dart';

class _GuardStats {
  final int overlaysShown;
  final int totalBlockedSeconds;
  final int wentHome;
  final int startedFocus;
  final int paused;

  const _GuardStats({
    this.overlaysShown = 0,
    this.totalBlockedSeconds = 0,
    this.wentHome = 0,
    this.startedFocus = 0,
    this.paused = 0,
  });
}

final _guardInterventionStatsProvider = FutureProvider<_GuardStats>((ref) async {
  final db = ref.watch(localDbServiceProvider);
  final events = await db.getRecentNudgeEvents(limit: 250);
  int shown = 0;
  int blockedSecs = 0;
  int home = 0;
  int focus = 0;
  int paused = 0;
  for (final e in events) {
    if (e.trigger != 'overdrawn_overlay') continue;
    shown++;
    blockedSecs += e.durationSeconds ?? 0;
    switch (e.userAction) {
      case 'went_home':
        home++;
      case 'started_focus':
        focus++;
      case 'paused':
      case 'paused_5m':
        paused++;
      default:
        break;
    }
  }
  return _GuardStats(
    overlaysShown: shown,
    totalBlockedSeconds: blockedSecs,
    wentHome: home,
    startedFocus: focus,
    paused: paused,
  );
});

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
  String? _lastWarmedSig;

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
    ref.invalidate(todayAggregatedUsageProvider);
    ref.invalidate(contentInsightsProvider);
    ref.invalidate(_guardInterventionStatsProvider);
  }

  void _warmTopAppIcons(
    List<AggregatedAppGroup> apps,
    AppIconService iconService,
  ) {
    final pkgs =
        apps.map((e) => e.packageId).where((p) => p.contains('.')).toList();
    if (pkgs.isEmpty) return;
    final sig = pkgs.join(',');
    if (sig == _lastWarmedSig) return;
    _lastWarmedSig = sig;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 2.0;
      iconService.warmVisiblePackages(
        pkgs,
        sizePx: (40 * dpr).round().clamp(64, 144),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final isLight = brightness == Brightness.light;

    final weeklyAsync = ref.watch(weeklyDailyTotalsProvider);
    final categoryAsync = ref.watch(weeklyCategoryTotalsProvider);
    final contentInsightsAsync = ref.watch(contentInsightsProvider);
    final guardStatsAsync = ref.watch(_guardInterventionStatsProvider);
    final categories = ref.watch(categoriesProvider);
    final iconService = ref.watch(appIconServiceProvider);

    final topGroups = contentInsightsAsync.valueOrNull?.topApps ?? const [];
    _warmTopAppIcons(topGroups, iconService);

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
                              style: AppTypography.spaceGrotesk(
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
                          return RepaintBoundary(
                            child: CustomPaint(
                              size: const Size(double.infinity, 148),
                              painter: _BarChartPainter(
                                data: padded,
                                labels: _weekLabels,
                                budget: totalBudget > 0 ? totalBudget : 360,
                                isLight: isLight,
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // ── Guard Interventions (v1.3 Overdrawn Overlays) ──
            SliverToBoxAdapter(
              child: guardStatsAsync.when(
                loading: () => const SizedBox.shrink(),
                error: (_, _) => const SizedBox.shrink(),
                data: (stats) => Padding(
                  padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _SectionLabel('GUARD INTERVENTIONS', isLight: isLight),
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: NeubrutalistDecorations.standardCard(
                          brightness: brightness,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        '${stats.overlaysShown}',
                                        style: AppTypography.spaceGrotesk(
                                          fontSize: 22,
                                          fontWeight: FontWeight.w900,
                                          color: AppColors.accentText(brightness),
                                        ),
                                      ),
                                      Text(
                                        'Overdrawn Blocks',
                                        style: AppTypography.spaceGrotesk(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                          color: isLight
                                              ? AppColors.lightSubtext
                                              : AppColors.darkSubtext,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        stats.totalBlockedSeconds >= 60
                                            ? '${stats.totalBlockedSeconds ~/ 60}m ${stats.totalBlockedSeconds % 60}s'
                                            : '${stats.totalBlockedSeconds}s',
                                        style: AppTypography.spaceGrotesk(
                                          fontSize: 22,
                                          fontWeight: FontWeight.w900,
                                          color: AppColors.categoryTextColor(
                                            'deep_work',
                                            brightness,
                                          ),
                                        ),
                                      ),
                                      Text(
                                        'Time Guarded',
                                        style: AppTypography.spaceGrotesk(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                          color: isLight
                                              ? AppColors.lightSubtext
                                              : AppColors.darkSubtext,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              children: [
                                _MiniStatPill(
                                  label: 'Home: ${stats.wentHome}',
                                  isLight: isLight,
                                ),
                                _MiniStatPill(
                                  label: 'Focus: ${stats.startedFocus}',
                                  isLight: isLight,
                                ),
                                _MiniStatPill(
                                  label: 'Paused 5m: ${stats.paused}',
                                  isLight: isLight,
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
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
                          style: AppTypography.spaceGrotesk(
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
                                  SizedBox(
                                    width: double.infinity,
                                    child: Wrap(
                                      alignment: WrapAlignment.spaceBetween,
                                      crossAxisAlignment:
                                          WrapCrossAlignment.center,
                                      spacing: 8,
                                      runSpacing: 2,
                                      children: [
                                        Text(
                                          name,
                                          style: AppTypography.spaceGrotesk(
                                            fontSize: 14,
                                            fontWeight: FontWeight.w700,
                                            color: isLight
                                                ? AppColors.lightOnBackground
                                                : AppColors.darkOnBackground,
                                          ),
                                        ),
                                        Text(
                                          '${minutes ~/ 60}h ${minutes % 60}m  (${(pct * 100).round()}%)',
                                          style: AppTypography.spaceGrotesk(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w700,
                                            color: AppColors.categoryTextColor(
                                              id,
                                              brightness,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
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

            // ── Content Breakdown (YouTube & Browsers) ──
            SliverToBoxAdapter(
              child: contentInsightsAsync.when(
                loading: () => const SizedBox.shrink(),
                error: (_, _) => const SizedBox.shrink(),
                data: (data) => _buildContentBreakdownSection(
                  breakdown: data.breakdown,
                  brightness: brightness,
                  isLight: isLight,
                ),
              ),
            ),

            // ── Top apps today (with real icons + stacked category mini-bars) ──
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 24, 20, 10),
                child: _SectionLabel('TOP APPS THIS WEEK', isLight: isLight),
              ),
            ),

            contentInsightsAsync.when(
              loading: () => const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.all(12),
                  child: Center(child: CircularProgressIndicator()),
                ),
              ),
              error: (e, _) =>
                  const SliverToBoxAdapter(child: SizedBox.shrink()),
              data: (data) {
                final top = data.topApps;
                if (top.isEmpty) {
                  return SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 20, vertical: 12),
                      child: Text(
                        'No app usage data yet today.',
                        style: AppTypography.spaceGrotesk(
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
                      final group = top[i];
                      final fg = AppColors.primaryText(brightness);
                      final sub = AppColors.secondaryText(brightness);
                      final primaryCat = group.categoryBreakdown.entries
                              .fold<MapEntry<String, int>?>(
                                  null,
                                  (best, e) => best == null || e.value > best.value
                                      ? e
                                      : best)
                              ?.key ??
                          group.defaultCategory;
                      final primaryColor =
                          AppColors.categoryTextColor(primaryCat, brightness);

                      return RepaintBoundary(
                        child: Container(
                          margin: const EdgeInsets.symmetric(
                              horizontal: 20, vertical: 4),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 12),
                          decoration: NeubrutalistDecorations.standardCard(
                              brightness: brightness),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 26,
                                child: Text(
                                  '#${i + 1}',
                                  style: AppTypography.spaceGrotesk(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w900,
                                    color: sub,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              AppIcon(
                                packageId: group.packageId,
                                appLabel: group.appName,
                                categoryId: group.defaultCategory,
                                size: 40,
                                iconService: iconService,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      group.appName,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppTypography.spaceGrotesk(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w700,
                                        color: fg,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    _StackedCategoryMiniBar(
                                      breakdown: group.categoryBreakdown,
                                      brightness: brightness,
                                    ),
                                    if (group.categoryBreakdown.length > 1) ...[
                                      const SizedBox(height: 3),
                                      Text(
                                        group.categoryBreakdown.entries
                                            .where((e) => e.value > 0)
                                            .map((e) =>
                                                '${UsageAggregationService.categoryFriendlyName(e.key)} ${e.value}m')
                                            .join(' · '),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: AppTypography.spaceGrotesk(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                          color: sub,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                _formatMinutes(group.totalMinutes),
                                style: AppTypography.spaceGrotesk(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w800,
                                  color: primaryColor,
                                ),
                              ),
                            ],
                          ),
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

  Widget _buildContentBreakdownSection({
    required ContentBreakdownSummary breakdown,
    required Brightness brightness,
    required bool isLight,
  }) {
    if (!breakdown.hasAnyData) {
      return const SizedBox.shrink();
    }
    final fg = AppColors.primaryText(brightness);
    final sub = AppColors.secondaryText(brightness);

    Widget buildSourceBlock({
      required String title,
      required Map<String, int> todayMap,
      required Map<String, int> weekMap,
    }) {
      if (todayMap.isEmpty && weekMap.isEmpty) {
        return const SizedBox.shrink();
      }
      final weekTotal = weekMap.values.fold<int>(0, (s, v) => s + v);
      final todayTotal = todayMap.values.fold<int>(0, (s, v) => s + v);

      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 2,
              children: [
                Text(
                  title,
                  style: AppTypography.spaceGrotesk(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: fg,
                  ),
                ),
                Text(
                  'Today ${_formatMinutes(todayTotal)} · 7d ${_formatMinutes(weekTotal)}',
                  style: AppTypography.spaceGrotesk(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: sub,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          _StackedCategoryMiniBar(
            breakdown: weekMap.isNotEmpty ? weekMap : todayMap,
            brightness: brightness,
            height: 10,
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: (weekMap.isNotEmpty ? weekMap : todayMap)
                .entries
                .where((e) => e.value > 0)
                .map((e) {
              final catColor = AppColors.categoryTextColor(e.key, brightness);
              return Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: AppColors.categoryColor(e.key).withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '${UsageAggregationService.categoryFriendlyName(e.key)}: ${_formatMinutes(e.value)}',
                  style: AppTypography.spaceGrotesk(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: catColor,
                  ),
                ),
              );
            }).toList(),
          ),
        ],
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _SectionLabel('CONTENT BREAKDOWN (TODAY & 7D)', isLight: isLight),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: NeubrutalistDecorations.standardCard(
              brightness: brightness,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (breakdown.youtubeTodayByCategory.isNotEmpty ||
                    breakdown.youtube7dByCategory.isNotEmpty) ...[
                  buildSourceBlock(
                    title: 'YouTube',
                    todayMap: breakdown.youtubeTodayByCategory,
                    weekMap: breakdown.youtube7dByCategory,
                  ),
                  if (breakdown.browserTodayByCategory.isNotEmpty ||
                      breakdown.browser7dByCategory.isNotEmpty)
                    const Divider(height: 24),
                ],
                if (breakdown.browserTodayByCategory.isNotEmpty ||
                    breakdown.browser7dByCategory.isNotEmpty)
                  buildSourceBlock(
                    title: 'Web Browsers',
                    todayMap: breakdown.browserTodayByCategory,
                    weekMap: breakdown.browser7dByCategory,
                  ),
              ],
            ),
          ),
          if (breakdown.topDomainsByCategory.isNotEmpty) ...[
            const SizedBox(height: 20),
            _SectionLabel('TOP DOMAINS BY CATEGORY', isLight: isLight),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: NeubrutalistDecorations.standardCard(
                brightness: brightness,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: breakdown.topDomainsByCategory.entries.map((entry) {
                  final catColor =
                      AppColors.categoryTextColor(entry.key, brightness);
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          UsageAggregationService.categoryFriendlyName(entry.key),
                          style: AppTypography.spaceGrotesk(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: catColor,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          children: entry.value
                              .map((d) => Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 8, vertical: 3),
                                    decoration: BoxDecoration(
                                      border: Border.all(
                                        color: AppColors.outlineFor(brightness),
                                      ),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      '${d.domain} · ${_formatMinutes(d.minutes)}',
                                      style: AppTypography.spaceGrotesk(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                        color: fg,
                                      ),
                                    ),
                                  ))
                              .toList(),
                        ),
                      ],
                    ),
                  );
                }).toList(),
              ),
            ),
          ],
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
      style: AppTypography.spaceGrotesk(
        fontSize: 12,
        fontWeight: FontWeight.w700,
        letterSpacing: 1.2,
        color: isLight ? AppColors.lightSubtext : AppColors.darkSubtext,
      ),
    );
  }
}

class _StackedCategoryMiniBar extends StatelessWidget {
  final Map<String, int> breakdown;
  final Brightness brightness;
  final double height;

  const _StackedCategoryMiniBar({
    required this.breakdown,
    required this.brightness,
    this.height = 6,
  });

  @override
  Widget build(BuildContext context) {
    final entries = breakdown.entries.where((e) => e.value > 0).toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final total = entries.fold<int>(0, (s, e) => s + e.value);
    if (total <= 0 || entries.isEmpty) {
      return const SizedBox.shrink();
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(height / 2),
      child: SizedBox(
        height: height,
        child: Row(
          children: [
            for (final e in entries)
              Expanded(
                flex: e.value,
                child: Container(
                  color: AppColors.categoryColor(e.key),
                ),
              ),
          ],
        ),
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
            style: AppTypography.spaceGrotesk(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.8,
              color:
                  isLight ? AppColors.lightSubtext : AppColors.darkSubtext,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            value,
            style: AppTypography.spaceGrotesk(
              fontSize: 22,
              fontWeight: FontWeight.w900,
              color: AppColors.accessibleColorForRaw(color, brightness),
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
    final dataMax =
        data.isEmpty ? 0 : data.reduce((a, b) => a > b ? a : b);
    final maxVal =
        (dataMax * 1.2) > (budget * 1.1) ? (dataMax * 1.2) : (budget * 1.1);
    if (maxVal <= 0) return;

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

class _MiniStatPill extends StatelessWidget {
  final String label;
  final bool isLight;

  const _MiniStatPill({required this.label, required this.isLight});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: isLight ? AppColors.lightBackground : AppColors.darkBackground,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: isLight ? AppColors.lightBorder : AppColors.darkBorder,
          width: 1.5,
        ),
      ),
      child: Text(
        label,
        style: AppTypography.spaceGrotesk(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color:
              isLight ? AppColors.lightOnBackground : AppColors.darkOnBackground,
        ),
      ),
    );
  }
}
