import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/category.dart';
import '../services/budget_coach_service.dart';
import '../services/habit_detection_service.dart';
import '../services/local_db_service.dart';
import '../services/pre_exhaustion_service.dart';
import '../services/suggestion_engine.dart';
import 'budget_provider.dart';
import 'notification_prefs_provider.dart';
import 'timer_provider.dart' show sharedPreferencesProvider;

final suggestionEngineProvider = Provider<SuggestionEngine>((ref) {
  final db = ref.watch(localDbServiceProvider);
  return SuggestionEngine(db);
});

final habitDetectionServiceProvider = Provider<HabitDetectionService>((ref) {
  final db = ref.watch(localDbServiceProvider);
  return HabitDetectionService(db);
});

/// Pace & feasibility status map for Deep Work and Learning wallet cards (#7).
final coachPaceMapProvider = Provider<Map<String, CoachPaceStatus>>((ref) {
  final cats = ref.watch(categoriesProvider);
  final now = DateTime.now();
  final result = <String, CoachPaceStatus>{};
  for (final cat in cats) {
    if (!BudgetCoachService.coachedCategories.contains(cat.id)) continue;
    if (cat.allocatedMinutes <= 0) continue;
    result[cat.id] = BudgetCoachService.evaluatePace(cat, now: now);
  }
  return result;
});

/// Coordinates #1 pre-exhaustion, #6 habit prevention, and #7 completion coach
/// schedules whenever usage, budgets, or notification settings change.
class CoachingCoordinator {
  final Ref _ref;
  CoachingCoordinator(this._ref);

  Future<void> syncSchedules() async {
    final prefs = _ref.read(sharedPreferencesProvider);
    final notifPrefs = _ref.read(notificationPrefsProvider);
    final alarms = _ref.read(alarmSchedulerServiceProvider);
    final categories = _ref.read(categoriesProvider);
    final burnRate = _ref.read(burnRateProvider);
    final habitService = _ref.read(habitDetectionServiceProvider);
    final now = DateTime.now();

    // 1. Pre-exhaustion alerts (#1)
    final altCat = _pickAlternativeFocusCategory(categories);
    for (final cat in categories) {
      if (!PreExhaustionService.limitCategories.contains(cat.id)) continue;
      final plan = PreExhaustionService.computePlanFromHourlyRate(
        category: cat,
        burnRateMinutesPerHour: burnRate.minutesPerHour,
        now: now,
        alternativeLabel: altCat,
      );
      if (plan != null &&
          PreExhaustionService.canScheduleOrFire(
            prefs: prefs,
            plan: plan,
            notificationPrefs: notifPrefs,
            now: now,
          )) {
        await alarms.schedulePreExhaustion(plan, prefs, now: now);
      }
    }

    // 2. Habit prevention alerts (#6)
    final windows = await habitService.detectHabitWindows(now: now);
    final scheduledWindows = HabitDetectionService.selectScheduleableAlerts(
      prefs: prefs,
      windows: windows,
      notificationPrefs: notifPrefs,
      now: now,
    );
    final preventionTimes = <DateTime>[];
    for (final w in scheduledWindows) {
      preventionTimes.add(w.alertTime);
      await alarms.scheduleHabitPrevention(
        w,
        focusCategoryName: altCat,
        now: now,
      );
    }

    // 3. Completion coach check-ins (#7), coordinated 30m away from #6
    final coachPlans = BudgetCoachService.buildDailySchedule(
      categories: categories,
      notificationPrefs: notifPrefs,
      now: now,
      prefs: prefs,
      scheduledPreventionTimes: preventionTimes,
    );
    for (int i = 0; i < coachPlans.length; i++) {
      await alarms.scheduleCoachAlert(coachPlans[i], slotIndex: i, now: now);
    }
  }

  static String _pickAlternativeFocusCategory(List<Category> categories) {
    int dwRem = 0;
    int lrnRem = 0;
    for (final c in categories) {
      if (c.id == 'deep_work') {
        dwRem = (c.allocatedMinutes - c.spentMinutes).clamp(0, 1440);
      } else if (c.id == 'learning') {
        lrnRem = (c.allocatedMinutes - c.spentMinutes).clamp(0, 1440);
      }
    }
    return dwRem > lrnRem ? 'Deep Work' : 'Learning';
  }
}

final coachingCoordinatorProvider = Provider<CoachingCoordinator>(
  (ref) => CoachingCoordinator(ref),
);
