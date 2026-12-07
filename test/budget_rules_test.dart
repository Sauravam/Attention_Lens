import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:attention_lens/providers/timer_provider.dart';
import 'package:attention_lens/screens/budget/budget_planner_screen.dart';
import 'package:attention_lens/services/budget_rules_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Phase 1 — Budget lock & rollover rules', () {
    test('locks for commit calendar day and auto-releases at local midnight',
        () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();

      final day1Morning = DateTime(2026, 12, 2, 9, 30);
      final day1LateNight = DateTime(2026, 12, 2, 23, 59, 59);
      final day2Midnight = DateTime(2026, 12, 3, 0, 0, 0);

      await BudgetRulesService.commitToday(
        prefs,
        allocations: {
          'deep_work': 300,
          'social': 45,
          'learning': 240,
          'entertainment': 45,
          'utility': 30,
        },
        weekendMode: true,
        now: day1Morning,
      );

      final snapMorning =
          await BudgetRulesService.loadSnapshot(prefs, now: day1Morning);
      expect(snapMorning.isLockedToday, isTrue);
      expect(snapMorning.weekendMode, isTrue);
      expect(snapMorning.allocations['deep_work'], equals(300));

      final snapLate =
          await BudgetRulesService.loadSnapshot(prefs, now: day1LateNight);
      expect(snapLate.isLockedToday, isTrue);

      // Re-reading from a fresh prefs instance simulates app restart.
      final prefsRestart = await SharedPreferences.getInstance();
      final snapRestart =
          await BudgetRulesService.loadSnapshot(prefsRestart, now: day1LateNight);
      expect(snapRestart.isLockedToday, isTrue);

      // Next day at 00:00:00 lock releases automatically.
      final snapMidnight =
          await BudgetRulesService.loadSnapshot(prefs, now: day2Midnight);
      expect(snapMidnight.isLockedToday, isFalse);

      // Attempting second commit on locked day throws StateError.
      expect(
        () => BudgetRulesService.commitToday(
          prefs,
          allocations: BudgetRulesService.defaultAllocations,
          weekendMode: false,
          now: day1LateNight,
        ),
        throwsStateError,
      );
    });

    test('pre-commits tomorrow while locked and rolls over at midnight',
        () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();

      final day1 = DateTime(2026, 12, 2, 14, 0);
      final day2 = DateTime(2026, 12, 3, 0, 1);

      await BudgetRulesService.commitToday(
        prefs,
        allocations: {
          'deep_work': 120,
          'social': 60,
          'learning': 90,
          'entertainment': 45,
          'utility': 45,
        },
        weekendMode: false,
        now: day1,
      );

      await BudgetRulesService.commitTomorrow(
        prefs,
        allocations: {
          'deep_work': 480,
          'social': 30,
          'learning': 360,
          'entertainment': 30,
          'utility': 30,
        },
        weekendMode: true,
        now: day1,
      );

      // On day 1, today's committed budget remains unchanged.
      final day1Committed =
          await BudgetRulesService.loadCommittedForBackground(prefs, now: day1);
      expect(day1Committed['deep_work'], equals(120));

      final day1Snap = await BudgetRulesService.loadSnapshot(prefs, now: day1);
      expect(day1Snap.isLockedToday, isTrue);
      expect(day1Snap.isTomorrowCommitted, isTrue);
      expect(day1Snap.tomorrowAllocations['deep_work'], equals(480));

      // On day 2, tomorrow's pre-commit rolls over into active committed budget.
      final day2Committed =
          await BudgetRulesService.loadCommittedForBackground(prefs, now: day2);
      expect(day2Committed['deep_work'], equals(480));
      expect(day2Committed['learning'], equals(360));
      expect(day2Committed['social'], equals(30));

      final day2Snap = await BudgetRulesService.loadSnapshot(prefs, now: day2);
      expect(day2Snap.weekendMode, isTrue);
      expect(day2Snap.isLockedToday, isTrue);
      expect(day2Snap.isTomorrowCommitted, isFalse);
    });

    test('background worker never reads uncommitted drafts', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();

      final day1 = DateTime(2026, 12, 2, 10, 0);
      await BudgetRulesService.commitToday(
        prefs,
        allocations: {
          'deep_work': 180,
          'social': 45,
          'learning': 120,
          'entertainment': 45,
          'utility': 30,
        },
        weekendMode: false,
        now: day1,
      );

      // Simulate an uncommitted draft written directly to draft key.
      await prefs.setString(
        BudgetRulesService.kAllocations,
        '{"deep_work":600,"social":240,"learning":600,"entertainment":0,"utility":0}',
      );

      final bg =
          await BudgetRulesService.loadCommittedForBackground(prefs, now: day1);
      expect(bg['deep_work'], equals(180));
      expect(bg['social'], equals(45));
    });
  });

  group('Phase 1 — 10h category limits & 24h validation', () {
    test('allows 10h (600m) for deep_work and learning, 4h (240m) for others',
        () {
      expect(BudgetRulesService.maxMinutesForCategory('deep_work'), equals(600));
      expect(BudgetRulesService.maxMinutesForCategory('learning'), equals(600));
      expect(BudgetRulesService.maxMinutesForCategory('social'), equals(240));
      expect(
          BudgetRulesService.maxMinutesForCategory('entertainment'), equals(240));
      expect(BudgetRulesService.maxMinutesForCategory('utility'), equals(240));

      // Exact 24h = 10h + 10h + 2h + 1h + 1h = 1440m is valid.
      final valid24h = BudgetRulesService.validateAllocations({
        'deep_work': 600,
        'learning': 600,
        'social': 120,
        'entertainment': 60,
        'utility': 60,
      });
      expect(valid24h.isValid, isTrue);
      expect(valid24h.totalMinutes, equals(1440));
    });

    test('rejects category values over limit and total > 24h (1,440m)', () {
      final overCat = BudgetRulesService.validateAllocations({
        'deep_work': 120,
        'learning': 120,
        'social': 300, // > 240m
        'entertainment': 60,
        'utility': 60,
      });
      expect(overCat.isValid, isFalse);

      final overTotal = BudgetRulesService.validateAllocations({
        'deep_work': 600,
        'learning': 600,
        'social': 120,
        'entertainment': 120,
        'utility': 5, // 1445m
      });
      expect(overTotal.isValid, isFalse);
      expect(overTotal.totalMinutes, equals(1445));
      expect(overTotal.overByMinutes, equals(5));
      expect(overTotal.errorMessage, contains('1,440m'));
    });
  });

  group('Phase 1 — BudgetPlannerScreen widget behavior', () {
    testWidgets('shows lock banner & disables sliders after commit',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(600, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final now = DateTime.now();
      SharedPreferences.setMockInitialValues({
        BudgetRulesService.kCommittedDate: BudgetRulesService.dateKey(now),
        BudgetRulesService.kCommittedAllocations:
            '{"deep_work":300,"social":60,"learning":240,"entertainment":45,"utility":45}',
      });
      final prefs = await SharedPreferences.getInstance();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
          ],
          child: const MaterialApp(home: BudgetPlannerScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Locked until 12:00 AM'), findsWidgets);
      final sliders = tester.widgetList<Slider>(find.byType(Slider));
      expect(sliders, hasLength(5));
      for (final s in sliders) {
        expect(s.onChanged, isNull);
      }

      // Switching to Tomorrow re-enables sliders for pre-commit.
      await tester.tap(find.text('Plan →'));
      await tester.pumpAndSettle();
      final tomorrowSliders = tester.widgetList<Slider>(find.byType(Slider));
      expect(tomorrowSliders, hasLength(5));
      for (final s in tomorrowSliders) {
        expect(s.onChanged, isNotNull);
      }
      expect(find.text('Pre-Commit Tomorrow\'s Budget'), findsOneWidget);
    });

    testWidgets('shows inline error and disables Commit when total > 24h',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(600, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      SharedPreferences.setMockInitialValues({
        BudgetRulesService.kAllocations:
            '{"deep_work":600,"learning":600,"social":180,"entertainment":60,"utility":5}',
      });
      final prefs = await SharedPreferences.getInstance();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
          ],
          child: const MaterialApp(home: BudgetPlannerScreen()),
        ),
      );
      await tester.pumpAndSettle();

      // Verify 10h max slider exists for Deep Work & Learning, 4h for others
      final allSliders = tester.widgetList<Slider>(find.byType(Slider)).toList();
      expect(allSliders[0].max, equals(600.0)); // deep_work
      expect(allSliders[1].max, equals(240.0)); // social
      expect(allSliders[2].max, equals(600.0)); // learning

      // Drag utility slider right to push total over 1,440m
      await tester.drag(find.byType(Slider).last, const Offset(150, 0));
      await tester.pumpAndSettle();

      expect(find.textContaining('exceeds 24h (1,440m)'), findsOneWidget);
      // Tapping disabled Commit Budget does NOT commit
      await tester.tap(find.text('Commit Budget'));
      await tester.pumpAndSettle();
      expect(prefs.getString(BudgetRulesService.kCommittedDate), isNull);
    });
  });
}
