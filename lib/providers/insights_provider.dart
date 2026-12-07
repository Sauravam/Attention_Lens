import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/weekly_insight.dart';
import '../services/budget_rules_service.dart';
import '../services/local_db_service.dart';
import '../services/usage_aggregation_service.dart';
import 'budget_provider.dart';
import 'notification_prefs_provider.dart';
import 'usage_provider.dart';

/// Insights state — weekly breakdown derived from live category data.
class InsightsState {
  final List<WeeklyInsight> weeklyInsights;
  final bool isLoading;

  const InsightsState({
    this.weeklyInsights = const [],
    this.isLoading = false,
  });
}

class InsightsNotifier extends StateNotifier<InsightsState> {
  final Ref _ref;

  InsightsNotifier(this._ref) : super(const InsightsState()) {
    _buildFromCurrentData();
  }

  void _buildFromCurrentData() {
    final cats = _ref.read(categoriesProvider);
    final totalSpent = cats.fold<int>(0, (t, c) => t + c.spentMinutes);

    final insights = cats.map((cat) {
      final pct =
          totalSpent > 0 ? (cat.spentMinutes / totalSpent) * 100.0 : 0.0;
      return WeeklyInsight(
        categoryId: cat.id,
        percentage: pct,
        durationMinutes: cat.spentMinutes,
        weekOverWeekGrowthPercent: 0.0,
        weekStartDate: _startOfWeek(),
      );
    }).toList();

    state = InsightsState(weeklyInsights: insights);
  }

  void refresh() => _buildFromCurrentData();

  DateTime _startOfWeek() {
    final now = DateTime.now();
    return now.subtract(Duration(days: now.weekday - 1));
  }
}

final insightsProvider =
    StateNotifierProvider<InsightsNotifier, InsightsState>(
        (ref) => InsightsNotifier(ref));

class ContentInsightsData {
  final ContentBreakdownSummary breakdown;
  final List<AggregatedAppGroup> topApps;

  const ContentInsightsData({
    this.breakdown = const ContentBreakdownSummary(),
    this.topApps = const [],
  });
}

/// Content-aware Insights payload: YouTube & Browsers today + 7d split,
/// Top Domains by category (domain-only), and grouped Top Apps with stacked splits.
final contentInsightsProvider =
    FutureProvider<ContentInsightsData>((ref) async {
  final db = ref.watch(localDbServiceProvider);
  final notifPrefs = ref.watch(notificationPrefsProvider);
  final agg = await ref.watch(todayAggregatedUsageProvider.future);

  if (!notifPrefs.contentDetectionEnabled) {
    return ContentInsightsData(
      breakdown: const ContentBreakdownSummary(),
      topApps: agg.appGroups.take(8).toList(),
    );
  }

  final now = DateTime.now();
  final todayStr = BudgetRulesService.dateKey(now);
  final startStr = BudgetRulesService.dateKey(
    now.subtract(const Duration(days: 6)),
  );
  final rawWeekSessions = await db.getContentSessionsForRange(
    startDate: startStr,
    endDate: todayStr,
  );
  final weekSessions = [
    for (final r in rawWeekSessions) StoredContentSession.fromDbRow(r),
  ];

  final summary = UsageAggregationService.computeContentBreakdown(
    weekSessions: weekSessions,
    todayDate: todayStr,
  );

  return ContentInsightsData(
    breakdown: summary,
    topApps: agg.appGroups.take(8).toList(),
  );
});
