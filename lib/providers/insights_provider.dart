import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../services/budget_rules_service.dart';
import '../services/local_db_service.dart';
import '../services/usage_aggregation_service.dart';
import 'notification_prefs_provider.dart';
import 'usage_provider.dart';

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
