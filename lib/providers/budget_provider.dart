import 'dart:async';
import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmanager/workmanager.dart';
import '../models/category.dart';
import '../models/burn_rate.dart';
import '../models/user_budget.dart';
import '../providers/timer_provider.dart' show sharedPreferencesProvider;
import '../services/accessibility_bridge_service.dart';
import '../services/background_worker.dart';
import '../services/budget_rules_service.dart';
import '../services/enforcement_snapshot_service.dart';
import '../services/local_db_service.dart';
import 'accessibility_provider.dart';

const _categoryMeta = [
  (id: 'deep_work', name: 'Deep Work', color: 0xFF22C55E, icon: 'psychology'),
  (id: 'social', name: 'Social', color: 0xFFFF90E8, icon: 'chat_bubble'),
  (id: 'learning', name: 'Learning', color: 0xFF3B82F6, icon: 'school'),
  (
    id: 'entertainment',
    name: 'Entertainment',
    color: 0xFF8B5CF6,
    icon: 'play_circle',
  ),
  (id: 'utility', name: 'Utility', color: 0xFFF59E0B, icon: 'build'),
];

String? _activeUidFromPrefs(SharedPreferences prefs) {
  final raw = prefs.getString(BudgetRulesService.kActiveBudgetUid);
  return (raw == null || raw.isEmpty) ? null : raw;
}

// ── Budget Lock / Rollover Notifier ───────────────────────────────────────────

/// Tracks daily commit lock, midnight rollover, and tomorrow's pre-committed
/// budget state without ever flashing locked UI before async hydration finishes.
class BudgetLockNotifier extends StateNotifier<BudgetSnapshot> {
  final SharedPreferences _prefs;
  final DateTime Function() _nowProvider;

  BudgetLockNotifier(this._prefs, {DateTime Function()? nowProvider})
      : _nowProvider = nowProvider ?? DateTime.now,
        super(const BudgetSnapshot.loading()) {
    _hydrate();
  }

  Future<void> _hydrate() async {
    final now = _nowProvider().toLocal();
    final uid = _activeUidFromPrefs(_prefs);
    await BudgetRulesService.rolloverIfDue(_prefs, now: now, uid: uid);
    if (!mounted) return;
    state = BudgetRulesService.resolveSnapshotSync(_prefs, now: now, uid: uid);
  }

  /// Re-evaluate lock & rollover (call on resume, account switch, or midnight).
  Future<void> refresh() async {
    await _hydrate();
  }

  void setFromSnapshot(BudgetSnapshot snapshot) {
    state = snapshot;
  }
}

// ── Categories Notifier ───────────────────────────────────────────────────────

/// Manages category budget allocations AND live spentMinutes.
///
/// Enforces daily lock after commit (#3), 10h/4h category limits (#4),
/// and 24h total budget cap (#4). Draft edits never write `committedForDate`.
class CategoriesNotifier extends StateNotifier<List<Category>> {
  final SharedPreferences _prefs;
  final DateTime Function() _nowProvider;
  Timer? _syncDebounce;

  CategoriesNotifier(this._prefs, {DateTime Function()? nowProvider})
      : _nowProvider = nowProvider ?? DateTime.now,
        super([]) {
    _loadFromPrefs();
  }

  void _loadFromPrefs() {
    final uid = _activeUidFromPrefs(_prefs);
    final snapshot = BudgetRulesService.resolveSnapshotSync(
      _prefs,
      now: _nowProvider(),
      uid: uid,
    );
    final spentMap = {for (final c in state) c.id: c.spentMinutes};
    state = _buildCategories(snapshot.allocations, spentMap: spentMap);
  }

  List<Category> _buildCategories(
    Map<String, int> allocations, {
    Map<String, int> spentMap = const {},
  }) {
    return _categoryMeta.map((m) {
      final raw =
          allocations[m.id] ?? BudgetRulesService.defaultAllocations[m.id]!;
      return Category(
        id: m.id,
        name: m.name,
        colorValue: m.color,
        iconName: m.icon,
        allocatedMinutes: BudgetRulesService.clampMinutes(m.id, raw),
        spentMinutes: spentMap[m.id] ?? 0,
      );
    }).toList();
  }

  void _saveDraftToPrefs() {
    final uid = _activeUidFromPrefs(_prefs);
    final map = {for (final c in state) c.id: c.allocatedMinutes};
    _prefs.setString(
      BudgetRulesService.scopedKey(BudgetRulesService.kAllocations, uid),
      jsonEncode(map),
    );
  }

  /// Update a single category's draft allocation (no-op if today is locked).
  void updateAllocation(String categoryId, int newMinutes) {
    final now = _nowProvider();
    final uid = _activeUidFromPrefs(_prefs);
    if (BudgetRulesService.isLockedForDate(
      _prefs.getString(
        BudgetRulesService.scopedKey(BudgetRulesService.kCommittedDate, uid),
      ),
      now,
    )) {
      return;
    }

    final clamped = BudgetRulesService.clampMinutes(categoryId, newMinutes);
    state = [
      for (final c in state)
        if (c.id == categoryId) c.copyWith(allocatedMinutes: clamped) else c,
    ];
    _saveDraftToPrefs();
    _syncNativeDraftSnapshot();
  }

  void _syncNativeDraftSnapshot() {
    _syncDebounce?.cancel();
    _syncDebounce = Timer(const Duration(milliseconds: 300), () async {
      if (!mounted) return;
      try {
        await EnforcementSnapshotService.buildAndSyncSnapshot(
          prefs: _prefs,
          bridge: AccessibilityBridgeService(),
          now: _nowProvider(),
        );
      } catch (_) {}
    });
  }

  @override
  void dispose() {
    _syncDebounce?.cancel();
    super.dispose();
  }

  /// Called when live usage data arrives — updates spent bars on dashboard.
  void updateSpentMinutes(Map<String, int> categoryMinutesMap) {
    state = [
      for (final c in state)
        c.copyWith(spentMinutes: categoryMinutesMap[c.id] ?? 0),
    ];
  }

  /// Refresh allocations from SharedPreferences (e.g. after midnight rollover).
  Future<void> reloadFromRules() async {
    final uid = _activeUidFromPrefs(_prefs);
    await BudgetRulesService.rolloverIfDue(
      _prefs,
      now: _nowProvider(),
      uid: uid,
    );
    _loadFromPrefs();
  }

  /// Commit today's budget and lock sliders until local midnight.
  Future<void> commitBudget({
    Map<String, int>? allocations,
    required bool weekendMode,
  }) async {
    final uid = _activeUidFromPrefs(_prefs);
    final map = allocations ?? {for (final c in state) c.id: c.allocatedMinutes};
    await BudgetRulesService.commitToday(
      _prefs,
      allocations: map,
      weekendMode: weekendMode,
      now: _nowProvider(),
      uid: uid,
    );
    final spentMap = {for (final c in state) c.id: c.spentMinutes};
    state = _buildCategories(
      BudgetRulesService.sanitizeAllocations(map),
      spentMap: spentMap,
    );
    try {
      await EnforcementSnapshotService.buildAndSyncSnapshot(
        prefs: _prefs,
        db: LocalDbService(),
        bridge: AccessibilityBridgeService(),
      );
    } catch (_) {}
  }

  void resetToDefaults() {
    final now = _nowProvider();
    final uid = _activeUidFromPrefs(_prefs);
    if (BudgetRulesService.isLockedForDate(
      _prefs.getString(
        BudgetRulesService.scopedKey(BudgetRulesService.kCommittedDate, uid),
      ),
      now,
    )) {
      return;
    }
    final currentSpent = {for (final c in state) c.id: c.spentMinutes};
    state = _buildCategories(
      BudgetRulesService.defaultAllocations,
      spentMap: currentSpent,
    );
    _saveDraftToPrefs();
  }
}

// ── Active Budget Notifier ────────────────────────────────────────────────────

class ActiveBudgetNotifier extends StateNotifier<UserBudget> {
  final SharedPreferences _prefs;
  final DateTime Function() _nowProvider;

  ActiveBudgetNotifier(this._prefs, {DateTime Function()? nowProvider})
      : _nowProvider = nowProvider ?? DateTime.now,
        super(UserBudget(
          id: 'today',
          userId: 'local',
          dailyTotalMinutes: 360,
          effectiveDate: (nowProvider ?? DateTime.now)(),
          isWeekendMode: false,
        )) {
    _load();
  }

  void _load() {
    final uid = _activeUidFromPrefs(_prefs);
    final snapshot = BudgetRulesService.resolveSnapshotSync(
      _prefs,
      now: _nowProvider(),
      uid: uid,
    );
    final total = snapshot.allocations.values.fold<int>(0, (s, v) => s + v);
    state = state.copyWith(
      dailyTotalMinutes: total,
      isWeekendMode: snapshot.weekendMode,
      effectiveDate: _nowProvider(),
    );
  }

  void reload() => _load();

  void toggleWeekendMode(bool value) {
    final now = _nowProvider();
    final uid = _activeUidFromPrefs(_prefs);
    if (BudgetRulesService.isLockedForDate(
      _prefs.getString(
        BudgetRulesService.scopedKey(BudgetRulesService.kCommittedDate, uid),
      ),
      now,
    )) {
      return;
    }
    state = state.copyWith(isWeekendMode: value);
    _prefs.setBool(
      BudgetRulesService.scopedKey(BudgetRulesService.kWeekendMode, uid),
      value,
    );
  }
}

// ── Providers ─────────────────────────────────────────────────────────────────

final budgetLockProvider =
    StateNotifierProvider<BudgetLockNotifier, BudgetSnapshot>((ref) {
  final prefs = ref.watch(sharedPreferencesProvider);
  return BudgetLockNotifier(prefs);
});

final isBudgetLockedTodayProvider = Provider<bool>((ref) {
  final snap = ref.watch(budgetLockProvider);
  return !snap.isLoading && snap.isLockedToday;
});

/// Persisted categories with live spentMinutes.
final categoriesProvider =
    StateNotifierProvider<CategoriesNotifier, List<Category>>((ref) {
  final prefs = ref.watch(sharedPreferencesProvider);
  return CategoriesNotifier(prefs);
});

/// Persisted active budget (weekend mode etc.).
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
  final now = DateTime.now();
  final elapsedHours = (now.hour + now.minute / 60.0).clamp(1.0, 24.0);
  return BurnRate(
    minutesPerHour: spent / elapsedHours,
    computedAt: now,
  );
});

// ── BudgetActions ─────────────────────────────────────────────────────────────

class BudgetActions {
  final Ref _ref;
  BudgetActions(this._ref);

  void updateAllocation(String categoryId, int newMinutes) => _ref
      .read(categoriesProvider.notifier)
      .updateAllocation(categoryId, newMinutes);

  void toggleWeekendMode(bool value) =>
      _ref.read(activeBudgetProvider.notifier).toggleWeekendMode(value);

  Future<void> saveDraft({
    required Map<String, int> allocations,
    required bool weekendMode,
  }) async {
    final prefs = _ref.read(sharedPreferencesProvider);
    final uid = _activeUidFromPrefs(prefs);
    await BudgetRulesService.saveDraft(
      prefs,
      allocations: allocations,
      weekendMode: weekendMode,
      uid: uid,
    );
    await _ref.read(categoriesProvider.notifier).reloadFromRules();
    _ref.read(activeBudgetProvider.notifier).reload();
    await _ref.read(budgetLockProvider.notifier).refresh();
    await _syncNativeSnapshot();
  }

  Future<void> _syncNativeSnapshot() async {
    try {
      final prefs = _ref.read(sharedPreferencesProvider);
      final bridge = _ref.read(accessibilityBridgeServiceProvider);
      final db = _ref.read(localDbServiceProvider);
      await EnforcementSnapshotService.buildAndSyncSnapshot(
        prefs: prefs,
        db: db,
        bridge: bridge,
      );
    } catch (_) {}
  }

  Future<void> commitBudget({
    Map<String, int>? allocations,
    bool? weekendMode,
  }) async {
    final prefs = _ref.read(sharedPreferencesProvider);
    final effectiveWeekend =
        weekendMode ?? _ref.read(activeBudgetProvider).isWeekendMode;
    await _ref.read(categoriesProvider.notifier).commitBudget(
          allocations: allocations,
          weekendMode: effectiveWeekend,
        );
    _ref.read(activeBudgetProvider.notifier).reload();
    await _ref.read(budgetLockProvider.notifier).refresh();

    // Persist today's committed snapshot to SQLite (ignore errors in pure tests).
    try {
      final db = _ref.read(localDbServiceProvider);
      final snap = _ref.read(budgetLockProvider);
      await db.saveDailyBudgetSnapshot(
        date: BudgetRulesService.dateKey(DateTime.now()),
        committed: true,
        weekendMode: effectiveWeekend,
        allocations: snap.committedAllocations,
      );
    } catch (_) {}

    // Sync unified native enforcement snapshot + WorkManager budgets.
    await _syncNativeSnapshot();
    try {
      final uid = _activeUidFromPrefs(prefs);
      final committed =
          await BudgetRulesService.loadCommittedForBackground(prefs, uid: uid);
      await BackgroundWorker.schedulePeriodicSync(
        categoryBudgets: BudgetRulesService.toWorkerBudgetList(committed),
        existingWorkPolicy: ExistingWorkPolicy.update,
      );
    } catch (_) {
      // Safe no-op in headless widget/unit tests without WorkManager plugin.
    }
  }

  Future<void> commitTomorrowBudget({
    required Map<String, int> allocations,
    required bool weekendMode,
  }) async {
    final prefs = _ref.read(sharedPreferencesProvider);
    final uid = _activeUidFromPrefs(prefs);
    await BudgetRulesService.commitTomorrow(
      prefs,
      allocations: allocations,
      weekendMode: weekendMode,
      uid: uid,
    );
    await _ref.read(budgetLockProvider.notifier).refresh();
  }

  Future<void> refreshForDate() async {
    await _ref.read(budgetLockProvider.notifier).refresh();
    await _ref.read(categoriesProvider.notifier).reloadFromRules();
    _ref.read(activeBudgetProvider.notifier).reload();
    await _syncNativeSnapshot();
  }
}

final budgetActionsProvider =
    Provider<BudgetActions>((ref) => BudgetActions(ref));
