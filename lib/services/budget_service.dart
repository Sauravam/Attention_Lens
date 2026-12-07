import '../models/category.dart';
import '../models/usage_log.dart';
import '../models/burn_rate.dart';

/// Core budget computation logic — pure functions, no Flutter dependencies.
///
/// Converts raw [UsageLog] records to per-category spent minutes,
/// computes the burn rate, and evaluates overspend/near-limit thresholds.
class BudgetService {
  const BudgetService();

  /// Attribute [logs] to categories using the [packageToCategoryId] map.
  ///
  /// Returns a map: categoryId → totalMinutesSpent.
  Map<String, int> attributeLogs(
    List<UsageLog> logs,
    Map<String, String> packageToCategoryId,
  ) {
    final totals = <String, int>{};
    for (final log in logs) {
      final catId = packageToCategoryId[log.packageId] ?? 'utility';
      totals[catId] = (totals[catId] ?? 0) + log.durationMinutes;
    }
    return totals;
  }

  /// Apply spent minutes from [attributedTotals] to [categories].
  List<Category> applySpend(
    List<Category> categories,
    Map<String, int> attributedTotals,
  ) {
    return categories
        .map((cat) => cat.copyWith(
              spentMinutes: attributedTotals[cat.id] ?? cat.spentMinutes,
            ))
        .toList();
  }

  /// Compute current burn rate from total spent minutes and elapsed hours.
  BurnRate computeBurnRate(int totalSpentMinutes) {
    final hour = DateTime.now().hour;
    final elapsed = hour < 1 ? 1.0 : hour.toDouble();
    return BurnRate(
      minutesPerHour: totalSpentMinutes / elapsed,
      computedAt: DateTime.now(),
    );
  }

  /// Check if a category is overdrawn (spent >= allocated).
  bool isOverspent(Category cat) => cat.spentMinutes >= cat.allocatedMinutes;

  /// Check if a category is near its limit (80–99% spent).
  bool isNearLimit(Category cat) {
    if (cat.allocatedMinutes <= 0) return false;
    final pct = cat.spentMinutes / cat.allocatedMinutes;
    return pct >= 0.8 && pct < 1.0;
  }

  /// Remaining attention budget across all categories (minutes).
  int totalRemaining(List<Category> cats) =>
      cats.fold(0, (t, c) => t + c.remainingMinutes);
}
