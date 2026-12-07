import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:attention_lens/models/category.dart';
import 'package:attention_lens/models/nudge_event.dart';
import 'package:attention_lens/services/budget_rules_service.dart';
import 'package:attention_lens/services/budget_service.dart';
import 'package:attention_lens/services/enforcement_snapshot_service.dart';

void main() {
  group('v1.3 overdrawn enforcement rules & snapshot contract', () {
    test('overdrawnEnforcedCategories includes limit categories only', () {
      expect(
        BudgetRulesService.overdrawnEnforcedCategories,
        equals({'social', 'entertainment', 'utility'}),
      );
      expect(
        BudgetRulesService.isOverdrawnEnforcedCategory('deep_work', 120),
        isFalse,
      );
      expect(
        BudgetRulesService.isOverdrawnEnforcedCategory('learning', 90),
        isFalse,
      );
      expect(
        BudgetRulesService.isOverdrawnEnforcedCategory('social', 0),
        isTrue,
      );
      expect(
        BudgetRulesService.isOverdrawnEnforcedCategory('entertainment', 0),
        isTrue,
      );
      expect(
        BudgetRulesService.isOverdrawnEnforcedCategory('utility', 0),
        isFalse,
      );
      expect(
        BudgetRulesService.isOverdrawnEnforcedCategory('utility', 10),
        isTrue,
      );
    });

    test('minCategoryMinutes is 0 and validates 0m and 1m test budgets', () {
      expect(BudgetRulesService.minCategoryMinutes, 0);
      final res = BudgetRulesService.validateAllocations({
        'deep_work': 120,
        'social': 0,
        'learning': 90,
        'entertainment': 1,
        'utility': 0,
      });
      expect(res.isValid, isTrue);
    });

    test('isCategoryOverdrawn checks spent >= limit including 0m immediate overrun', () {
      expect(
        BudgetRulesService.isCategoryOverdrawn(
          categoryId: 'social',
          spentMinutes: 0,
          budgetMinutes: 0,
        ),
        isTrue,
      );
      expect(
        BudgetRulesService.isCategoryOverdrawn(
          categoryId: 'social',
          spentMinutes: 60,
          budgetMinutes: 60,
        ),
        isTrue,
      );
      expect(
        BudgetRulesService.isCategoryOverdrawn(
          categoryId: 'social',
          spentMinutes: 59,
          budgetMinutes: 60,
        ),
        isFalse,
      );
      expect(
        BudgetRulesService.isCategoryOverdrawn(
          categoryId: 'utility',
          spentMinutes: 100,
          budgetMinutes: 0,
        ),
        isFalse,
      );
      expect(
        BudgetRulesService.isCategoryOverdrawn(
          categoryId: 'utility',
          spentMinutes: 15,
          budgetMinutes: 15,
        ),
        isTrue,
      );
      expect(
        BudgetRulesService.isCategoryOverdrawn(
          categoryId: 'deep_work',
          spentMinutes: 500,
          budgetMinutes: 120,
        ),
        isFalse,
      );
    });

    test('BudgetService.isOverspent triggers at exact equality (spent >= limit)', () {
      const svc = BudgetService();
      expect(
        svc.isOverspent(
          const Category(
            id: 'social',
            name: 'Social',
            colorValue: 0xFFFF90E8,
            iconName: 'chat_bubble',
            allocatedMinutes: 30,
            spentMinutes: 30,
          ),
        ),
        isTrue,
      );
      expect(
        svc.isOverspent(
          const Category(
            id: 'social',
            name: 'Social',
            colorValue: 0xFFFF90E8,
            iconName: 'chat_bubble',
            allocatedMinutes: 0,
            spentMinutes: 0,
          ),
        ),
        isTrue,
      );
      expect(
        svc.isOverspent(
          const Category(
            id: 'social',
            name: 'Social',
            colorValue: 0xFFFF90E8,
            iconName: 'chat_bubble',
            allocatedMinutes: 30,
            spentMinutes: 29,
          ),
        ),
        isFalse,
      );
    });

    test('effectiveAllocations uses committed today else draft budgets', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final now = DateTime(2026, 12, 2, 10, 0);

      await BudgetRulesService.saveDraft(
        prefs,
        allocations: {
          'deep_work': 120,
          'social': 1,
          'learning': 90,
          'entertainment': 5,
          'utility': 0,
        },
      );
      final draftSnap = await BudgetRulesService.loadSnapshot(prefs, now: now);
      expect(draftSnap.isLockedToday, isFalse);
      expect(BudgetRulesService.effectiveAllocations(draftSnap)['social'], 1);

      await BudgetRulesService.commitToday(
        prefs,
        allocations: {
          'deep_work': 120,
          'social': 20,
          'learning': 90,
          'entertainment': 15,
          'utility': 10,
        },
        weekendMode: false,
        now: now,
      );
      final committedSnap =
          await BudgetRulesService.loadSnapshot(prefs, now: now);
      expect(committedSnap.isLockedToday, isTrue);
      expect(
        BudgetRulesService.effectiveAllocations(committedSnap)['social'],
        20,
      );
    });

    test('allowlist save & load deduplicates, trims, and sorts packages', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();

      final saved = await EnforcementSnapshotService.saveAllowlist(
        prefs,
        [' com.whatsapp ', '', 'com.slack', 'com.whatsapp'],
      );
      expect(saved, ['com.slack', 'com.whatsapp']);
      expect(
        EnforcementSnapshotService.loadAllowlist(prefs),
        ['com.slack', 'com.whatsapp'],
      );
    });

    test('buildSnapshotMap emits exact native JSON contract', () {
      final now = DateTime(2026, 12, 2, 14, 30);
      final map = EnforcementSnapshotService.buildSnapshotMap(
        now: now,
        effectiveBudgetSource: 'draft',
        budgetsMinutes: {'social': 1, 'entertainment': 0, 'utility': 15},
        syncedSpentMinutes: {'social': 1},
        packageCategories: {'com.instagram.android': 'social'},
        exemptPackages: ['com.whatsapp'],
        pauseUntilMs: 5000,
        pausesUsedToday: 1,
        suggestionByCategory: {'social': 'Take a 25m focus sprint.'},
        unfinishedGoals: {'deep_work': 60, 'learning': 45},
      );

      expect(map['date'], '2026-12-02');
      expect(map['effectiveBudgetSource'], 'draft');
      expect(map['budgetsMinutes']['social'], 1);
      expect(map['budgetsMinutes']['entertainment'], 0);
      expect(map['syncedSpentMinutes']['social'], 1);
      expect(map['packageCategories']['com.instagram.android'], 'social');
      expect(map['exemptPackages'], ['com.whatsapp']);
      expect(map['pauseUntilMs'], 5000);
      expect(map['pausesUsedToday'], 1);
      expect(
        map['suggestionByCategory']['social'],
        'Take a 25m focus sprint.',
      );
      expect(map['unfinishedGoals']['deep_work'], 60);
    });

    test('NudgeEvent serializes and parses packageId and durationSeconds', () {
      final ev = NudgeEvent(
        id: 'ov_1',
        trigger: 'overdrawn_overlay',
        categoryId: 'social',
        overspendMinutes: 5,
        severity: 'hard',
        deliveredAt: DateTime.utc(2026, 12, 2, 12, 0),
        userAction: 'went_home',
        packageId: 'com.instagram.android',
        durationSeconds: 14,
      );
      final json = ev.toJson();
      expect(json['packageId'], 'com.instagram.android');
      expect(json['durationSeconds'], 14);
      final roundTrip = NudgeEvent.fromJson(json);
      expect(roundTrip.packageId, 'com.instagram.android');
      expect(roundTrip.durationSeconds, 14);
      expect(roundTrip.userAction, 'went_home');
    });
  });
}
