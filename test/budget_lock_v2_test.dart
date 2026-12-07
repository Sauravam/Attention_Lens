import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:attention_lens/models/usage_log.dart';
import 'package:attention_lens/providers/timer_provider.dart'
    show sharedPreferencesProvider;
import 'package:attention_lens/screens/budget/budget_planner_screen.dart';
import 'package:attention_lens/services/budget_rules_service.dart';
import 'package:attention_lens/services/export_service.dart';
import 'package:attention_lens/services/local_db_service.dart';
import 'package:attention_lens/services/usage_tracking_service.dart';

class _EmptyUsageTracker extends UsageTrackingService {
  @override
  Future<List<UsageLog>> fetchTodayUsage() async => [];
  @override
  Future<List<int>> fetchHourlyBuckets() async => List.filled(24, 0);
}

class _StubBudgetDb extends LocalDbService {
  @override
  Future<Map<String, int>> getFocusMinutesForDate(String date) async => {};
  @override
  Future<List<Map<String, dynamic>>> getContentSessionsForDate(
          String date) async =>
      [];
  @override
  Future<void> saveDailyUsage(String date, Map<String, int> m) async {}
  @override
  Future<void> saveDailyBudgetSnapshot({
    required String date,
    required bool committed,
    required bool weekendMode,
    required Map<String, int> allocations,
    DateTime? committedAt,
  }) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Problem 2 — Budget lock rules & auto-lock regression tests', () {
    test('fresh install with no commit is unlocked', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final snap = await BudgetRulesService.loadSnapshot(
        prefs,
        now: DateTime(2026, 12, 2, 10, 0),
        uid: 'uid_fresh',
      );
      expect(snap.isLoading, isFalse);
      expect(snap.isLockedToday, isFalse);
      expect(snap.committedDate, isNull);
    });

    test('commit today locks today until midnight', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final now = DateTime(2026, 12, 2, 14, 0);
      await BudgetRulesService.commitToday(
        prefs,
        allocations: BudgetRulesService.defaultAllocations,
        weekendMode: false,
        now: now,
        uid: 'uid_1',
      );
      final snap = await BudgetRulesService.loadSnapshot(
        prefs,
        now: now,
        uid: 'uid_1',
      );
      expect(snap.isLockedToday, isTrue);
      expect(snap.committedDate, '2026-12-02');
    });

    test('commit yesterday does not lock today', () async {
      SharedPreferences.setMockInitialValues({
        'budget_committed_date_uid_1': '2026-12-01',
      });
      final prefs = await SharedPreferences.getInstance();
      final snap = await BudgetRulesService.loadSnapshot(
        prefs,
        now: DateTime(2026, 12, 2, 9, 0),
        uid: 'uid_1',
      );
      expect(snap.isLockedToday, isFalse);
    });

    test('midnight rollover releases lock when tomorrow was not pre-committed',
        () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final day1 = DateTime(2026, 12, 2, 23, 59);
      await BudgetRulesService.commitToday(
        prefs,
        allocations: BudgetRulesService.defaultAllocations,
        weekendMode: false,
        now: day1,
        uid: 'uid_rollover_plain',
      );
      final beforeMidnight = await BudgetRulesService.loadSnapshot(
        prefs,
        now: day1,
        uid: 'uid_rollover_plain',
      );
      expect(beforeMidnight.isLockedToday, isTrue);

      final day2 = DateTime(2026, 12, 3, 0, 0);
      final afterMidnight = await BudgetRulesService.loadSnapshot(
        prefs,
        now: day2,
        uid: 'uid_rollover_plain',
      );
      expect(afterMidnight.isLockedToday, isFalse);
    });

    test('midnight rollover promotes pre-committed tomorrow budget', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final day1 = DateTime(2026, 12, 2, 23, 59);
      await BudgetRulesService.commitToday(
        prefs,
        allocations: BudgetRulesService.defaultAllocations,
        weekendMode: false,
        now: day1,
        uid: 'uid_rollover',
      );
      await BudgetRulesService.commitTomorrow(
        prefs,
        allocations: const {
          'deep_work': 300,
          'social': 30,
          'learning': 120,
          'entertainment': 20,
          'utility': 30,
        },
        weekendMode: true,
        now: day1,
        uid: 'uid_rollover',
      );

      final lockedBeforeMidnight = await BudgetRulesService.loadSnapshot(
        prefs,
        now: day1,
        uid: 'uid_rollover',
      );
      expect(lockedBeforeMidnight.isLockedToday, isTrue);
      expect(lockedBeforeMidnight.isTomorrowCommitted, isTrue);

      final day2 = DateTime(2026, 12, 3, 0, 0);
      final afterMidnight = await BudgetRulesService.loadSnapshot(
        prefs,
        now: day2,
        uid: 'uid_rollover',
      );
      expect(afterMidnight.isLockedToday, isTrue);
      expect(afterMidnight.allocations['deep_work'], 300);
      expect(afterMidnight.weekendMode, isTrue);
      expect(afterMidnight.isTomorrowCommitted, isFalse);
    });

    test('draft edits never lock today', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final now = DateTime(2026, 12, 2, 11, 30);
      await BudgetRulesService.saveDraft(
        prefs,
        allocations: const {
          'deep_work': 240,
          'social': 45,
          'learning': 90,
          'entertainment': 30,
          'utility': 30,
        },
        weekendMode: true,
        uid: 'uid_draft',
      );

      final snap = await BudgetRulesService.loadSnapshot(
        prefs,
        now: now,
        uid: 'uid_draft',
      );
      expect(snap.isLockedToday, isFalse);
      expect(snap.committedDate, isNull);
      expect(snap.draftAllocations['deep_work'], 240);
      expect(snap.weekendMode, isTrue);
    });

    test('corrupt, null, empty, or malformed prefs values remain unlocked',
        () async {
      for (final corrupt in ['', 'null', 'true', '2026-12', '2026/12/02', 'abc']) {
        SharedPreferences.setMockInitialValues({
          'budget_committed_date_uid_c': corrupt,
          'budget_allocations_v1_uid_c': '{broken json',
        });
        final prefs = await SharedPreferences.getInstance();
        final snap = await BudgetRulesService.loadSnapshot(
          prefs,
          now: DateTime(2026, 12, 2, 12, 0),
          uid: 'uid_c',
        );
        expect(snap.isLockedToday, isFalse, reason: 'Failed for "$corrupt"');
      }
    });

    test('import JSON writes to draft and does not auto-lock today', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final today = DateTime(2026, 12, 2, 15, 0);

      await BudgetRulesService.applyImportedBudgets(
        prefs,
        allocations: const {
          'deep_work': 210,
          'social': 40,
          'learning': 100,
          'entertainment': 30,
          'utility': 30,
        },
        weekendMode: true,
        explicitSameDayCommitted: true,
        committedForDate: '2026-12-01', // yesterday
        now: today,
        uid: 'uid_imp',
      );
      var snap = await BudgetRulesService.loadSnapshot(
        prefs,
        now: today,
        uid: 'uid_imp',
      );
      expect(snap.isLockedToday, isFalse);
      expect(snap.allocations['deep_work'], 210);

      // Even if date matches today, explicit flag must also be true
      await BudgetRulesService.applyImportedBudgets(
        prefs,
        allocations: const {
          'deep_work': 220,
          'social': 40,
          'learning': 100,
          'entertainment': 30,
          'utility': 30,
        },
        explicitSameDayCommitted: false,
        committedForDate: '2026-12-02',
        now: today,
        uid: 'uid_imp',
      );
      snap = await BudgetRulesService.loadSnapshot(
        prefs,
        now: today,
        uid: 'uid_imp',
      );
      expect(snap.isLockedToday, isFalse);
      expect(snap.allocations['deep_work'], 220);

      // v1 import migration preview explicitly clears same-day commit lock
      final preview = ExportService.inspectImportJson('''
      {
        "schema_version": 2,
        "daily_usage": [],
        "corrections": [],
        "budgets": {
          "deep_work": 200,
          "social": 50,
          "learning": 90,
          "entertainment": 40,
          "utility": 40
        }
      }
      ''', now: today);
      expect(preview.isValid, isTrue);
      expect(preview.explicitSameDayCommitted, isFalse);
    });

    test('account switching isolates commit state per UID', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final now = DateTime(2026, 12, 2, 16, 0);

      await BudgetRulesService.commitToday(
        prefs,
        allocations: BudgetRulesService.defaultAllocations,
        weekendMode: false,
        now: now,
        uid: 'user_A',
      );
      final snapA =
          await BudgetRulesService.loadSnapshot(prefs, now: now, uid: 'user_A');
      final snapB =
          await BudgetRulesService.loadSnapshot(prefs, now: now, uid: 'user_B');

      expect(snapA.isLockedToday, isTrue);
      expect(snapB.isLockedToday, isFalse);
    });

    test('BudgetSnapshot.loading never reports isLockedToday', () {
      const loading = BudgetSnapshot.loading();
      expect(loading.isLoading, isTrue);
      expect(loading.isLockedToday, isFalse);
    });

    testWidgets(
      'BudgetPlannerScreen shows Commit Budget & asks confirmation before locking',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          BudgetRulesService.kActiveBudgetUid: 'uid_ui_test',
        });
        final prefs = await SharedPreferences.getInstance();

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sharedPreferencesProvider.overrideWithValue(prefs),
              usageTrackingServiceProvider.overrideWithValue(_EmptyUsageTracker()),
              localDbServiceProvider.overrideWithValue(_StubBudgetDb()),
            ],
            child: const MaterialApp(home: BudgetPlannerScreen()),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Locked until 12:00 AM'), findsNothing);
        expect(find.text('Commit Budget'), findsOneWidget);

        // Tap Commit Budget -> opens confirmation dialog
        await tester.tap(find.text('Commit Budget'));
        await tester.pumpAndSettle();
        expect(find.text('Commit Today\'s Budget?'), findsOneWidget);

        // Cancel leaves Today unlocked
        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
        expect(find.text('Commit Budget'), findsOneWidget);
        expect(find.text('Locked until 12:00 AM'), findsNothing);
      },
    );
  });
}
