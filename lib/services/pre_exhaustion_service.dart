import 'package:shared_preferences/shared_preferences.dart';
import '../models/category.dart';
import '../models/notification_preferences.dart';
import 'budget_rules_service.dart';

class PreExhaustionAlertPlan {
  final String categoryId;
  final String categoryName;
  final DateTime projectedExhaustionTime;
  final DateTime alertTime;
  final String title;
  final String body;
  final int remainingMinutes;

  const PreExhaustionAlertPlan({
    required this.categoryId,
    required this.categoryName,
    required this.projectedExhaustionTime,
    required this.alertTime,
    required this.title,
    required this.body,
    required this.remainingMinutes,
  });
}

/// Phase 2 (#1) — Pre-exhaustion alert projection & daily once-per-category guard.
///
/// Computes `projectedExhaustionTime = now + remainingMinutes / currentBurnRate`
/// (with `currentBurnRate` converted from min/hr to min/min) and plans a 5-min
/// pre-exhaustion notification for limit-type categories (`social`,
/// `entertainment`, and `utility` when budgeted).
class PreExhaustionService {
  const PreExhaustionService._();

  static const Set<String> limitCategories = {
    'social',
    'entertainment',
    'utility',
  };

  static const Duration leadTime = Duration(minutes: 5);
  static const Duration meaningfulDelta = Duration(minutes: 2);

  static String _firedKey(String catId, String date) =>
      'pre_exhaustion_fired_${catId}_$date';
  static String _scheduledTsKey(String catId, String date) =>
      'pre_exhaustion_scheduled_ts_${catId}_$date';

  /// Compute the projected exhaustion and 5-minute warning time.
  ///
  /// [burnRateMinutesPerMinute] — consumption rate in minutes per wall-clock
  /// minute (e.g., `1.0` while actively using an app in this category, or
  /// `burnRateMinutesPerHour / 60.0` from rolling buckets).
  static PreExhaustionAlertPlan? computePlan({
    required Category category,
    required double burnRateMinutesPerMinute,
    required DateTime now,
    String alternativeLabel = 'Learning',
  }) {
    if (!limitCategories.contains(category.id)) return null;
    if (category.allocatedMinutes <= 0) return null;

    final remaining = category.allocatedMinutes - category.spentMinutes;
    if (remaining <= 0) return null;
    if (burnRateMinutesPerMinute <= 0 || burnRateMinutesPerMinute.isNaN) {
      return null;
    }

    final minutesToExhaust = remaining / burnRateMinutesPerMinute;
    if (!minutesToExhaust.isFinite || minutesToExhaust <= 0) return null;

    final projectedExhaustion = now.add(
      Duration(seconds: (minutesToExhaust * 60).round()),
    );

    // Only alert for exhaustion projected within the current calendar day.
    final nextMidnight = DateTime(now.year, now.month, now.day + 1);
    if (!projectedExhaustion.isBefore(nextMidnight)) return null;

    var alertTime = projectedExhaustion.subtract(leadTime);
    if (alertTime.isBefore(now)) {
      alertTime = now;
    }

    final remainingAtAlert = remaining <= 5 ? remaining : 5;
    final catName = category.name;
    final title = '$catName: $remainingAtAlert min left';
    final body =
        '$catName: $remainingAtAlert min left. Wrap up or switch to $alternativeLabel';

    return PreExhaustionAlertPlan(
      categoryId: category.id,
      categoryName: catName,
      projectedExhaustionTime: projectedExhaustion,
      alertTime: alertTime,
      title: title,
      body: body,
      remainingMinutes: remaining,
    );
  }

  /// Convenience overload accepting burn rate in minutes per hour.
  static PreExhaustionAlertPlan? computePlanFromHourlyRate({
    required Category category,
    required double burnRateMinutesPerHour,
    required DateTime now,
    String alternativeLabel = 'Learning',
  }) {
    return computePlan(
      category: category,
      burnRateMinutesPerMinute: burnRateMinutesPerHour / 60.0,
      now: now,
      alternativeLabel: alternativeLabel,
    );
  }

  /// Evaluate whether [plan] can be scheduled or fired today given preferences,
  /// quiet hours, daily once-per-category limit, and meaningful time shift.
  static bool canScheduleOrFire({
    required SharedPreferences prefs,
    required PreExhaustionAlertPlan plan,
    required NotificationPreferences notificationPrefs,
    required DateTime now,
  }) {
    if (!notificationPrefs.masterNudgesEnabled ||
        !notificationPrefs.budgetAlerts) {
      return false;
    }
    if (notificationPrefs.isQuietTime(plan.alertTime)) {
      return false;
    }

    final today = BudgetRulesService.dateKey(now);
    if (prefs.getBool(_firedKey(plan.categoryId, today)) ?? false) {
      return false;
    }

    final prevScheduledMs = prefs.getInt(_scheduledTsKey(plan.categoryId, today));
    if (prevScheduledMs != null) {
      final prev = DateTime.fromMillisecondsSinceEpoch(prevScheduledMs);
      if (prev.difference(plan.alertTime).abs() < meaningfulDelta) {
        return false; // No meaningful change since last schedule
      }
    }
    return true;
  }

  static Future<void> markScheduled(
    SharedPreferences prefs,
    PreExhaustionAlertPlan plan, {
    DateTime? now,
  }) async {
    final today = BudgetRulesService.dateKey(now ?? DateTime.now());
    await prefs.setInt(
      _scheduledTsKey(plan.categoryId, today),
      plan.alertTime.millisecondsSinceEpoch,
    );
  }

  static Future<void> markFired(
    SharedPreferences prefs,
    String categoryId, {
    DateTime? now,
  }) async {
    final today = BudgetRulesService.dateKey(now ?? DateTime.now());
    await prefs.setBool(_firedKey(categoryId, today), true);
  }

  static bool hasFiredToday(
    SharedPreferences prefs,
    String categoryId, {
    DateTime? now,
  }) {
    final today = BudgetRulesService.dateKey(now ?? DateTime.now());
    return prefs.getBool(_firedKey(categoryId, today)) ?? false;
  }
}
