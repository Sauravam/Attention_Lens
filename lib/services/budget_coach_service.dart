import 'dart:math' as math;
import 'package:shared_preferences/shared_preferences.dart';
import '../models/category.dart';
import '../models/notification_preferences.dart';
import 'budget_rules_service.dart';

enum CoachFeasibility {
  completed,
  onTrack,
  behind,
  atRisk,
  impossible,
}

class CoachPaceStatus {
  final String categoryId;
  final String categoryName;
  final int allocatedMinutes;
  final int spentMinutes;
  final int remainingMinutes;
  final double hoursLeftInDay;
  final double requiredMinutesPerHour;
  final CoachFeasibility feasibility;

  const CoachPaceStatus({
    required this.categoryId,
    required this.categoryName,
    required this.allocatedMinutes,
    required this.spentMinutes,
    required this.remainingMinutes,
    required this.hoursLeftInDay,
    required this.requiredMinutesPerHour,
    required this.feasibility,
  });

  String get feasibilityLabel => switch (feasibility) {
        CoachFeasibility.completed => 'Goal complete ✓',
        CoachFeasibility.onTrack => 'On track',
        CoachFeasibility.behind => 'Behind pace',
        CoachFeasibility.atRisk => 'At risk',
        CoachFeasibility.impossible => 'Impossible today',
      };

  /// Concise line rendered inside Dashboard wallet cards for Deep Work & Learning.
  String get dashboardPaceLine {
    if (feasibility == CoachFeasibility.completed) {
      return 'Goal complete! ✓';
    }
    if (feasibility == CoachFeasibility.impossible) {
      return '${remainingMinutes}m left · Needs ${requiredMinutesPerHour.round()}m/hr (impossible today)';
    }
    final pace = requiredMinutesPerHour.isFinite
        ? '${requiredMinutesPerHour.round()}m/hr needed'
        : '${remainingMinutes}m left';
    return '$pace · $feasibilityLabel';
  }
}

class CoachNotificationPlan {
  final String categoryId;
  final String categoryName;
  final DateTime scheduledAt;
  final String title;
  final String body;
  final String actionLabel;
  final CoachPaceStatus status;

  const CoachNotificationPlan({
    required this.categoryId,
    required this.categoryName,
    required this.scheduledAt,
    required this.title,
    required this.body,
    required this.actionLabel,
    required this.status,
  });
}

/// Phase 2 (#7) — Supportive completion coach for Deep Work and Learning.
///
/// Computes `requiredPace = remainingMinutes / hoursLeftInDay` and a
/// feasibility state, schedules up to 4 supportive (non-blocking) check-ins
/// per day with Focus Timer deep-link action buttons, stays silent once
/// completed, respects quiet hours, and enforces a 30-min spacing window with
/// `#6` prevention alerts.
class BudgetCoachService {
  const BudgetCoachService._();

  static const Set<String> coachedCategories = {'deep_work', 'learning'};
  static const int maxCoachNotificationsPerDay = 4;
  static const Duration coordinationWindow = Duration(minutes: 30);

  /// Default daily checkpoint hours (local time).
  static const List<(int hour, int minute, String slotLabel)> checkpoints = [
    (9, 30, 'morning'),
    (13, 30, 'midday'),
    (16, 30, 'afternoon'),
    (19, 30, 'evening'),
  ];

  static String _countKey(String date) => 'coach_alerts_count_$date';
  static String _lastCoordKey(String date) => 'last_coach_or_habit_ts_$date';

  /// Compute required pace & feasibility for [category] at [now].
  static CoachPaceStatus evaluatePace(
    Category category, {
    required DateTime now,
  }) {
    final remaining =
        math.max(0, category.allocatedMinutes - category.spentMinutes);
    final minutesLeftInDay =
        math.max(0, 24 * 60 - (now.hour * 60 + now.minute));
    final hoursLeft = minutesLeftInDay / 60.0;

    if (remaining <= 0) {
      return CoachPaceStatus(
        categoryId: category.id,
        categoryName: category.name,
        allocatedMinutes: category.allocatedMinutes,
        spentMinutes: category.spentMinutes,
        remainingMinutes: 0,
        hoursLeftInDay: hoursLeft,
        requiredMinutesPerHour: 0.0,
        feasibility: CoachFeasibility.completed,
      );
    }

    final requiredPace =
        hoursLeft > 0 ? remaining / hoursLeft : double.infinity;

    final CoachFeasibility feasibility;
    if (!requiredPace.isFinite || requiredPace > 60.0) {
      feasibility = CoachFeasibility.impossible;
    } else if (requiredPace > 45.0) {
      feasibility = CoachFeasibility.atRisk;
    } else if (requiredPace > 25.0) {
      feasibility = CoachFeasibility.behind;
    } else {
      feasibility = CoachFeasibility.onTrack;
    }

    return CoachPaceStatus(
      categoryId: category.id,
      categoryName: category.name,
      allocatedMinutes: category.allocatedMinutes,
      spentMinutes: category.spentMinutes,
      remainingMinutes: remaining,
      hoursLeftInDay: hoursLeft,
      requiredMinutesPerHour: requiredPace,
      feasibility: feasibility,
    );
  }

  /// Build supportive coaching check-ins for unfinished Deep Work / Learning,
  /// avoiding quiet hours and any #6 prevention alerts within 30 minutes.
  static List<CoachNotificationPlan> buildDailySchedule({
    required List<Category> categories,
    required NotificationPreferences notificationPrefs,
    required DateTime now,
    required SharedPreferences prefs,
    List<DateTime> scheduledPreventionTimes = const [],
  }) {
    if (!notificationPrefs.masterNudgesEnabled ||
        !notificationPrefs.coachEnabled) {
      return const [];
    }

    final today = BudgetRulesService.dateKey(now);
    final alreadySent = prefs.getInt(_countKey(today)) ?? 0;
    final remainingQuota = maxCoachNotificationsPerDay - alreadySent;
    if (remainingQuota <= 0) return const [];

    final targets = categories
        .where((c) => coachedCategories.contains(c.id) && c.allocatedMinutes > 0)
        .map((c) => evaluatePace(c, now: now))
        .where((s) => s.remainingMinutes > 0)
        .toList();

    if (targets.isEmpty) return const [];

    final plans = <CoachNotificationPlan>[];
    for (final (hour, minute, slot) in checkpoints) {
      if (plans.length >= remainingQuota) break;
      final candidateTime = DateTime(now.year, now.month, now.day, hour, minute);
      if (candidateTime.isBefore(now)) continue;
      if (notificationPrefs.isQuietTime(candidateTime)) continue;

      // #6 / #7 coordination: skip coach slot if within 30 min of prevention alert.
      final conflictsWithPrevention = scheduledPreventionTimes.any(
        (t) => t.difference(candidateTime).abs() < coordinationWindow,
      );
      if (conflictsWithPrevention) continue;

      // Rotate or pick the category needing the most support right now.
      targets.sort((a, b) => b.remainingMinutes.compareTo(a.remainingMinutes));
      final target = targets[plans.length % targets.length];
      final statusAtTime = evaluatePace(
        categories.firstWhere((c) => c.id == target.categoryId),
        now: candidateTime,
      );
      if (statusAtTime.remainingMinutes <= 0) continue;

      final message = _buildMessage(statusAtTime, slot);
      plans.add(CoachNotificationPlan(
        categoryId: target.categoryId,
        categoryName: target.categoryName,
        scheduledAt: candidateTime,
        title: _buildTitle(statusAtTime, slot),
        body: message,
        actionLabel: 'Start 25-min ${target.categoryName}',
        status: statusAtTime,
      ));
    }
    return plans;
  }

  /// Runtime 30-minute coordination check between #6 and #7 alerts.
  static bool canFireWithCoordination(
    SharedPreferences prefs,
    DateTime now,
  ) {
    final today = BudgetRulesService.dateKey(now);
    final lastTs = prefs.getInt(_lastCoordKey(today));
    if (lastTs == null) return true;
    final lastDt = DateTime.fromMillisecondsSinceEpoch(lastTs);
    return now.difference(lastDt).abs() >= coordinationWindow;
  }

  static Future<void> recordCoachOrHabitFired(
    SharedPreferences prefs,
    DateTime now, {
    required bool isCoach,
  }) async {
    final today = BudgetRulesService.dateKey(now);
    await prefs.setInt(_lastCoordKey(today), now.millisecondsSinceEpoch);
    if (isCoach) {
      final count = prefs.getInt(_countKey(today)) ?? 0;
      await prefs.setInt(_countKey(today), count + 1);
    }
  }

  static String _buildTitle(CoachPaceStatus s, String slot) {
    return switch (slot) {
      'morning' => 'Plan your ${s.categoryName} goal',
      'midday' => '${s.categoryName} midday check-in',
      'afternoon' => 'Keep ${s.categoryName} moving',
      _ => '${s.remainingMinutes}m left for ${s.categoryName}',
    };
  }

  static String _buildMessage(CoachPaceStatus s, String slot) {
    final rem = s.remainingMinutes;
    final name = s.categoryName;
    if (s.feasibility == CoachFeasibility.impossible) {
      return '${rem}m left on your $name goal today. Even one 25-min focus block builds momentum!';
    }
    return switch (slot) {
      'morning' =>
        '${rem}m on your $name goal today. Start a 25-min block now to get ahead early.',
      'midday' =>
        '${rem}m left to hit your $name goal (${s.requiredMinutesPerHour.round()}m/hr needed). Try 25 min now.',
      'afternoon' =>
        '${rem}m remaining for $name today — a 25-min focus sprint keeps you ${s.feasibilityLabel.toLowerCase()}.',
      _ =>
        '${rem}m left to hit your $name goal tonight. Start a 25-min session to finish strong!',
    };
  }
}
