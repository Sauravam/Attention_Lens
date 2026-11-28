import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/weekly_insight.dart';
import 'budget_provider.dart';

/// Insights state — weekly breakdown derived from live category data.
///
/// Note: The Insights screen uses `weeklyDailyTotalsProvider` and
/// `weeklyCategoryTotalsProvider` from usage_provider.dart directly (they
/// read real SQLite data). This provider builds WeeklyInsight objects
/// from the live category state for supplementary use (e.g. donut chart
/// percentage calculations).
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
      final pct = totalSpent > 0
          ? (cat.spentMinutes / totalSpent) * 100.0
          : 0.0;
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
