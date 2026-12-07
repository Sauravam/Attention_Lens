import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:attention_lens/models/category.dart';
import 'package:attention_lens/models/notification_preferences.dart';
import 'package:attention_lens/services/budget_coach_service.dart';
import 'package:attention_lens/services/habit_detection_service.dart';
import 'package:attention_lens/services/local_db_service.dart';

Category _cat(String id, String name, int alloc, int spent) => Category(
      id: id,
      name: name,
      colorValue: 0xFF22C55E,
      iconName: 'psychology',
      allocatedMinutes: alloc,
      spentMinutes: spent,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Phase 2 (#6) — Habit window detection', () {
    test('detects app habit window at >= 4 of 7 days and respects outliers', () {
      final now = DateTime(2026, 12, 2, 12, 0);
      final rows = <Map<String, dynamic>>[];

      // Instagram used at 18:00 on 5 days (2026-11-25..2026-11-29)
      for (int d = 25; d <= 29; d++) {
        rows.add({
          LocalDbService.colDate: '2026-11-$d',
          LocalDbService.colHour: 18,
          LocalDbService.colCategory: 'social',
          LocalDbService.colPackageId: 'com.instagram.android',
          LocalDbService.colMinutes: 20,
        });
      }

      // Without outliers: 5 >= 4 => detected at 17:50
      final detected = HabitDetectionService.detectFromRows(
        rows: rows,
        outlierDates: {},
        todayDate: '2026-12-02',
        now: now,
      );
      expect(detected, hasLength(1));
      expect(detected.first.displayTarget, equals('Instagram'));
      expect(detected.first.alertTime, equals(DateTime(2026, 12, 2, 17, 50)));
      expect(
        detected.first.buildAlertMessage(focusCategoryName: 'Learning'),
        equals(
          'You usually open Instagram around 6:00 PM. Try 25 min of Learning first?',
        ),
      );

      // Mark 2 of those 5 days as outliers => 3 valid days < 4 => NOT detected
      final withOutliers = HabitDetectionService.detectFromRows(
        rows: rows,
        outlierDates: {'2026-11-25', '2026-11-26'},
        todayDate: '2026-12-02',
        now: now,
      );
      expect(withOutliers, isEmpty);
    });

    test('respects daily cap of 2, quiet hours, and dismissed windows',
        () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final now = DateTime(2026, 12, 2, 10, 0);

      final windows = [
        HabitWindow(
          hour: 12,
          categoryId: 'social',
          packageId: 'com.instagram.android',
          displayTarget: 'Instagram',
          matchingDays: 5,
          totalValidDays: 7,
          alertTime: DateTime(2026, 12, 2, 11, 50),
        ),
        HabitWindow(
          hour: 18,
          categoryId: 'entertainment',
          packageId: 'com.google.android.youtube',
          displayTarget: 'YouTube',
          matchingDays: 6,
          totalValidDays: 7,
          alertTime: DateTime(2026, 12, 2, 17, 50),
        ),
        HabitWindow(
          hour: 21,
          categoryId: 'social',
          packageId: 'com.reddit.frontpage',
          displayTarget: 'Reddit',
          matchingDays: 4,
          totalValidDays: 7,
          alertTime: DateTime(2026, 12, 2, 20, 50),
        ),
      ];

      // Dismiss window 1 today
      await HabitDetectionService.markWindowDismissed(
        prefs,
        windows[0].windowKey,
        now: now,
      );

      const notifPrefs = NotificationPreferences(
        masterNudgesEnabled: true,
        habitPreventionEnabled: true,
      );

      final eligible = HabitDetectionService.selectScheduleableAlerts(
        prefs: prefs,
        windows: windows,
        notificationPrefs: notifPrefs,
        now: now,
      );

      // Window 0 was dismissed, remaining 2 fit within maxAlertsPerDay=2
      expect(eligible, hasLength(2));
      expect(eligible[0].displayTarget, equals('YouTube'));
      expect(eligible[1].displayTarget, equals('Reddit'));

      // After recording 2 alerts sent today, quota is exhausted
      await HabitDetectionService.recordAlertSent(prefs, now);
      await HabitDetectionService.recordAlertSent(prefs, now);
      expect(
        HabitDetectionService.selectScheduleableAlerts(
          prefs: prefs,
          windows: windows,
          notificationPrefs: notifPrefs,
          now: now,
        ),
        isEmpty,
      );
    });
  });

  group('Phase 2 (#7) — Budget completion coach & #6/#7 coordination', () {
    test('computes requiredPace and feasibility states accurately', () {
      // 18:00 => 6 hours left in day
      final evening = DateTime(2026, 12, 2, 18, 0);

      expect(
        BudgetCoachService.evaluatePace(
          _cat('deep_work', 'Deep Work', 120, 120),
          now: evening,
        ).feasibility,
        equals(CoachFeasibility.completed),
      );

      // 120m left / 6h = 20m/hr => onTrack
      final onTrack = BudgetCoachService.evaluatePace(
        _cat('deep_work', 'Deep Work', 180, 60),
        now: evening,
      );
      expect(onTrack.requiredMinutesPerHour, closeTo(20.0, 0.01));
      expect(onTrack.feasibility, equals(CoachFeasibility.onTrack));

      // 210m left / 6h = 35m/hr => behind
      final behind = BudgetCoachService.evaluatePace(
        _cat('learning', 'Learning', 240, 30),
        now: evening,
      );
      expect(behind.feasibility, equals(CoachFeasibility.behind));

      // 300m left / 6h = 50m/hr => atRisk
      final atRisk = BudgetCoachService.evaluatePace(
        _cat('learning', 'Learning', 300, 0),
        now: evening,
      );
      expect(atRisk.feasibility, equals(CoachFeasibility.atRisk));

      // 420m (7h) left with 6h left in day => 70m/hr => impossible
      final impossible = BudgetCoachService.evaluatePace(
        _cat('deep_work', 'Deep Work', 420, 0),
        now: evening,
      );
      expect(impossible.feasibility, equals(CoachFeasibility.impossible));
    });

    test('stays silent when completed and avoids #6 windows within 30 minutes',
        () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final morning = DateTime(2026, 12, 2, 8, 0);

      // Both goals completed => zero coach alerts
      final donePlans = BudgetCoachService.buildDailySchedule(
        categories: [
          _cat('deep_work', 'Deep Work', 120, 120),
          _cat('learning', 'Learning', 90, 90),
        ],
        notificationPrefs: const NotificationPreferences(),
        now: morning,
        prefs: prefs,
      );
      expect(donePlans, isEmpty);

      // Prevention alert at 13:20 conflicts with 13:30 midday coach slot
      final plans = BudgetCoachService.buildDailySchedule(
        categories: [
          _cat('deep_work', 'Deep Work', 180, 30),
          _cat('learning', 'Learning', 120, 0),
        ],
        notificationPrefs: const NotificationPreferences(),
        now: morning,
        prefs: prefs,
        scheduledPreventionTimes: [DateTime(2026, 12, 2, 13, 20)],
      );

      expect(plans.length, equals(3)); // 09:30, 16:30, 19:30 (13:30 skipped)
      expect(
        plans.any((p) => p.scheduledAt == DateTime(2026, 12, 2, 13, 30)),
        isFalse,
      );
    });
  });
}
