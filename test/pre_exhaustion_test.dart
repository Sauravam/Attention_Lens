import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:attention_lens/models/category.dart';
import 'package:attention_lens/models/notification_preferences.dart';
import 'package:attention_lens/services/pre_exhaustion_service.dart';

Category _cat(String id, String name, int alloc, int spent) => Category(
      id: id,
      name: name,
      colorValue: 0xFFFF90E8,
      iconName: 'circle',
      allocatedMinutes: alloc,
      spentMinutes: spent,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Phase 2 (#1) — Pre-exhaustion alert projection', () {
    test('projects exhaustion time and schedules 5 minutes before', () {
      final now = DateTime(2026, 12, 2, 14, 0, 0);
      final social = _cat('social', 'Social', 60, 40); // 20m left

      // Burn rate = 0.5 min/min (30 min/hr) => 40 min to exhaust => 14:40
      // Alert time = 14:35
      final plan = PreExhaustionService.computePlan(
        category: social,
        burnRateMinutesPerMinute: 0.5,
        now: now,
        alternativeLabel: 'Learning',
      );

      expect(plan, isNotNull);
      expect(plan!.projectedExhaustionTime, equals(DateTime(2026, 12, 2, 14, 40)));
      expect(plan.alertTime, equals(DateTime(2026, 12, 2, 14, 35)));
      expect(
        plan.body,
        equals('Social: 5 min left. Wrap up or switch to Learning'),
      );
    });

    test('clamps alertTime to now when <= 5 minutes remain to exhaust', () {
      final now = DateTime(2026, 12, 2, 14, 0, 0);
      final ent = _cat('entertainment', 'Entertainment', 45, 42); // 3m left

      final plan = PreExhaustionService.computePlan(
        category: ent,
        burnRateMinutesPerMinute: 1.0,
        now: now,
      );

      expect(plan, isNotNull);
      expect(plan!.projectedExhaustionTime, equals(DateTime(2026, 12, 2, 14, 3)));
      expect(plan.alertTime, equals(now));
      expect(plan.body, contains('Entertainment: 3 min left'));
    });

    test('includes utility when budgeted, excludes deep_work and learning', () {
      final now = DateTime(2026, 12, 2, 10, 0);
      expect(
        PreExhaustionService.computePlan(
          category: _cat('utility', 'Utility', 45, 15),
          burnRateMinutesPerMinute: 0.5,
          now: now,
        ),
        isNotNull,
      );
      expect(
        PreExhaustionService.computePlan(
          category: _cat('deep_work', 'Deep Work', 120, 60),
          burnRateMinutesPerMinute: 1.0,
          now: now,
        ),
        isNull,
      );
      expect(
        PreExhaustionService.computePlan(
          category: _cat('learning', 'Learning', 90, 30),
          burnRateMinutesPerMinute: 1.0,
          now: now,
        ),
        isNull,
      );
    });

    test('enforces once-per-category-per-day, quiet hours, and meaningful delta',
        () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final now = DateTime(2026, 12, 2, 15, 0);
      final plan = PreExhaustionService.computePlan(
        category: _cat('social', 'Social', 60, 40),
        burnRateMinutesPerMinute: 1.0,
        now: now,
      )!; // alertTime = 15:15

      const activePrefs = NotificationPreferences(
        masterNudgesEnabled: true,
        budgetAlerts: true,
        quietHoursEnabled: true,
        dndStartTime: '22:00',
        dndEndTime: '07:00',
      );

      expect(
        PreExhaustionService.canScheduleOrFire(
          prefs: prefs,
          plan: plan,
          notificationPrefs: activePrefs,
          now: now,
        ),
        isTrue,
      );

      await PreExhaustionService.markScheduled(prefs, plan, now: now);

      // Tiny change (< 2 min) should NOT reschedule
      final slightlyShifted = PreExhaustionService.computePlan(
        category: _cat('social', 'Social', 60, 41),
        burnRateMinutesPerMinute: 1.0,
        now: now,
      )!;
      expect(
        PreExhaustionService.canScheduleOrFire(
          prefs: prefs,
          plan: slightlyShifted,
          notificationPrefs: activePrefs,
          now: now,
        ),
        isFalse,
      );

      // Marking fired prevents any further alerts for that category today
      await PreExhaustionService.markFired(prefs, 'social', now: now);
      final bigShift = PreExhaustionService.computePlan(
        category: _cat('social', 'Social', 60, 20),
        burnRateMinutesPerMinute: 1.0,
        now: now,
      )!;
      expect(
        PreExhaustionService.canScheduleOrFire(
          prefs: prefs,
          plan: bigShift,
          notificationPrefs: activePrefs,
          now: now,
        ),
        isFalse,
      );

      // Quiet hours suppresses alert
      final nightNow = DateTime(2026, 12, 2, 22, 30);
      final nightPlan = PreExhaustionService.computePlan(
        category: _cat('entertainment', 'Entertainment', 45, 25),
        burnRateMinutesPerMinute: 1.0,
        now: nightNow,
      )!;
      expect(
        PreExhaustionService.canScheduleOrFire(
          prefs: prefs,
          plan: nightPlan,
          notificationPrefs: activePrefs,
          now: nightNow,
        ),
        isFalse,
      );
    });
  });
}
