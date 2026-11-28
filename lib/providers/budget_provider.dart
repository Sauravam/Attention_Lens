import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/category.dart';
import '../models/burn_rate.dart';
import '../models/user_budget.dart';
import '../providers/timer_provider.dart' show sharedPreferencesProvider;

// ── Persistence keys ──────────────────────────────────────────────────────────

const _kAllocations = 'budget_allocations_v1';
const _kWeekendMode = 'budget_weekend_mode';

// ── Default allocations (minutes) — only used on first install ───────────────

const _defaultAllocations = {
  'deep_work': 120,
  'social': 60,
  'learning': 90,
  'entertainment': 45,
  'utility': 45,
};

const _categoryMeta = [
  (id: 'deep_work', name: 'Deep Work', color: 0xFF22C55E, icon: 'psychology'),
  (id: 'social', name: 'Social', color: 0xFFFF90E8, icon: 'chat_bubble'),
  (id: 'learning', name: 'Learning', color: 0xFF3B82F6, icon: 'school'),
  (
    id: 'entertainment',
    name: 'Entertainment',
    color: 0xFF8B5CF6,
    icon: 'play_circle'
  ),
  (id: 'utility', name: 'Utility', color: 0xFFF59E0B, icon: 'build'),
];

// ── Categories Notifier ───────────────────────────────────────────────────────

/// Manages category budget allocations AND live spentMinutes.
///
/// Persisted to SharedPreferences so budgets survive app restarts.
/// spentMinutes is updated from UsageStatsManager via [updateSpentMinutes].
class CategoriesNotifier extends StateNotifier<List<Category>> {
  final SharedPreferences _prefs;

  CategoriesNotifier(this._prefs) : super([]) {
    _loadFromPrefs();
  }

  void _loadFromPrefs() {
    final raw = _prefs.getString(_kAllocations);
    Map<String, int> allocations;

    if (raw != null) {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      allocations = decoded.map((k, v) => MapEntry(k, (v as num).toInt()));
    } else {
      allocations = Map.from(_defaultAllocations);
    }

    state = _categoryMeta.map((m) {
      return Category(
        id: m.id,
        name: m.name,
        colorValue: m.color,
        iconName: m.icon,
        allocatedMinutes: allocations[m.id] ?? _defaultAllocations[m.id]!,
        spentMinutes: 0, // filled by updateSpentMinutes()
      );
    }).toList();
  }

  void _saveToPrefs() {
    final map = {for (final c in state) c.id: c.allocatedMinutes};
    _prefs.setString(_kAllocations, jsonEncode(map));
  }

  /// Update a single category's allocation and persist immediately.
  void updateAllocation(String categoryId, int newMinutes) {
    state = [
      for (final c in state)
        if (c.id == categoryId)
          c.copyWith(allocatedMinutes: newMinutes.clamp(5, 1440))
        else
          c,
    ];
    _saveToPrefs();
  }

  /// Called when live usage data arrives — updates spent bars on dashboard.
  void updateSpentMinutes(Map<String, int> categoryMinutesMap) {
    state = [
      for (final c in state)
        c.copyWith(spentMinutes: categoryMinutesMap[c.id] ?? 0),
    ];
  }

  /// Explicit save (called by "Commit Budget" button).
  void commitBudget() => _saveToPrefs();

  void resetToDefaults() {
    final currentSpent = {for (final c in state) c.id: c.spentMinutes};
    state = _categoryMeta.map((m) {
      return Category(
        id: m.id,
        name: m.name,
        colorValue: m.color,
        iconName: m.icon,
        allocatedMinutes: _defaultAllocations[m.id]!,
        spentMinutes: currentSpent[m.id] ?? 0,
      );
    }).toList();
    _saveToPrefs();
  }
}

// ── Active Budget Notifier ────────────────────────────────────────────────────

class ActiveBudgetNotifier extends StateNotifier<UserBudget> {
  final SharedPreferences _prefs;

  ActiveBudgetNotifier(this._prefs)
      : super(UserBudget(
          id: 'today',
          userId: 'local',
          dailyTotalMinutes: 360,
          effectiveDate: DateTime.now(),
          isWeekendMode: false,
        )) {
    _load();
  }

  void _load() {
    final weekend = _prefs.getBool(_kWeekendMode) ?? false;
    state = state.copyWith(
      isWeekendMode: weekend,
      effectiveDate: DateTime.now(),
    );
  }

  void toggleWeekendMode(bool value) {
    state = state.copyWith(isWeekendMode: value);
    _prefs.setBool(_kWeekendMode, value);
  }
}

// ── Providers ─────────────────────────────────────────────────────────────────

/// Persisted categories with live spentMinutes.
final categoriesProvider =
    StateNotifierProvider<CategoriesNotifier, List<Category>>((ref) {
  final prefs = ref.watch(sharedPreferencesProvider);
  return CategoriesNotifier(prefs);
});

/// Persisted active budget (weekend mode etc.)
final activeBudgetProvider =
    StateNotifierProvider<ActiveBudgetNotifier, UserBudget>((ref) {
  final prefs = ref.watch(sharedPreferencesProvider);
  return ActiveBudgetNotifier(prefs);
});

/// Total allocated minutes (sum of all category allocations).
final totalAllocatedProvider = Provider<int>((ref) {
  final cats = ref.watch(categoriesProvider);
  return cats.fold(0, (s, c) => s + c.allocatedMinutes);
});

/// Total minutes spent today (sum of live spentMinutes).
final totalSpentProvider = Provider<int>((ref) {
  final cats = ref.watch(categoriesProvider);
  return cats.fold(0, (t, c) => t + c.spentMinutes);
});

/// Remaining minutes = total allocated - spent.
final remainingMinutesProvider = Provider<int>((ref) {
  final total = ref.watch(totalAllocatedProvider);
  final spent = ref.watch(totalSpentProvider);
  return total - spent;
});

/// Burn rate (minutes/hour) based on hours elapsed today.
final burnRateProvider = Provider<BurnRate>((ref) {
  final spent = ref.watch(totalSpentProvider);
  final hour = DateTime.now().hour;
  final hoursActive = hour < 1 ? 1.0 : hour.toDouble();
  return BurnRate(
    minutesPerHour: spent / hoursActive,
    computedAt: DateTime.now(),
  );
});

// ── BudgetActions ─────────────────────────────────────────────────────────────

class BudgetActions {
  final Ref _ref;
  BudgetActions(this._ref);

  void updateAllocation(String categoryId, int newMinutes) =>
      _ref.read(categoriesProvider.notifier).updateAllocation(categoryId, newMinutes);

  void toggleWeekendMode(bool value) =>
      _ref.read(activeBudgetProvider.notifier).toggleWeekendMode(value);

  void commitBudget() =>
      _ref.read(categoriesProvider.notifier).commitBudget();
}

final budgetActionsProvider =
    Provider<BudgetActions>((ref) => BudgetActions(ref));
