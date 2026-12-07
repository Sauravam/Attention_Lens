import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/nudge_event.dart';
import '../models/notification_preferences.dart';
import '../models/category.dart';
import '../services/budget_rules_service.dart';
import '../services/equivalent_activity_service.dart';
import '../services/local_db_service.dart';
import '../services/suggestion_engine.dart';
import 'budget_provider.dart';
import 'coaching_provider.dart';
import 'notification_prefs_provider.dart';
import 'risk_prediction_provider.dart';
import 'usage_provider.dart';

// ═══════════════════════════════════════════════════════════════════════════════
// NudgeState / NudgeNotifier — background + in-app nudge management
// ═══════════════════════════════════════════════════════════════════════════════

class NudgeState {
  final List<NudgeEvent> recentNudges;
  final NotificationPreferences preferences;
  final bool hasPendingHard;
  final bool hasPendingSoft;
  final String? pendingCategoryId;

  const NudgeState({
    this.recentNudges = const [],
    this.preferences = const NotificationPreferences(),
    this.hasPendingHard = false,
    this.hasPendingSoft = false,
    this.pendingCategoryId,
  });

  NudgeState copyWith({
    List<NudgeEvent>? recentNudges,
    NotificationPreferences? preferences,
    bool? hasPendingHard,
    bool? hasPendingSoft,
    String? pendingCategoryId,
  }) =>
      NudgeState(
        recentNudges: recentNudges ?? this.recentNudges,
        preferences: preferences ?? this.preferences,
        hasPendingHard: hasPendingHard ?? this.hasPendingHard,
        hasPendingSoft: hasPendingSoft ?? this.hasPendingSoft,
        pendingCategoryId: pendingCategoryId ?? this.pendingCategoryId,
      );
}

class NudgeNotifier extends StateNotifier<NudgeState> {
  final Ref _ref;
  static const EquivalentActivityService _equiv = EquivalentActivityService();

  NudgeNotifier(this._ref) : super(const NudgeState()) {
    _loadHistory();
  }

  Future<void> _loadHistory() async {
    try {
      final db = _ref.read(localDbServiceProvider);
      final prefs = _ref.read(notificationPrefsProvider);
      final events = await db.getRecentNudgeEvents();
      state = state.copyWith(recentNudges: events, preferences: prefs);
    } catch (_) {}
  }

  Future<void> checkForNudges() async {
    final prefs = _ref.read(notificationPrefsProvider);
    if (!prefs.masterNudgesEnabled) return;

    final cats = _ref.read(categoriesProvider);
    final warnFraction = (prefs.warningThresholdPercent.clamp(50, 100)) / 100.0;

    for (final cat in cats) {
      if (!BudgetRulesService.isOverdrawnEnforcedCategory(
        cat.id,
        cat.allocatedMinutes,
      )) {
        continue;
      }
      final overBudget = BudgetRulesService.isCategoryOverdrawn(
        categoryId: cat.id,
        spentMinutes: cat.spentMinutes,
        budgetMinutes: cat.allocatedMinutes,
      );

      if (overBudget && prefs.budgetAlerts) {
        if (!state.hasPendingHard) {
          final over = (cat.spentMinutes - cat.allocatedMinutes).clamp(0, 9999);
          final risk = _ref.read(categoryRiskProvider(cat.id)).valueOrNull;
          final event = NudgeEvent(
            id: DateTime.now().millisecondsSinceEpoch.toString(),
            trigger: 'overspend',
            categoryId: cat.id,
            overspendMinutes: over,
            severity: 'hard',
            equivalentActivity: _equiv.forMinutes(over),
            deliveredAt: DateTime.now(),
            riskLevel: risk?.riskLevel ?? 'high',
            reasoningText: risk?.reasoning ??
                'Overspent ${cat.name} budget by ${over}m today.',
            suggestionId: risk?.suggestionId,
          );
          await recordNudgeEvent(event);
          state = state.copyWith(
            hasPendingHard: true,
            pendingCategoryId: cat.id,
          );
        }
        return;
      } else if (cat.allocatedMinutes > 0 &&
          (cat.spentMinutes / cat.allocatedMinutes) >= warnFraction &&
          prefs.contextualNudges) {
        if (!state.hasPendingSoft) {
          final pct = cat.spentMinutes / cat.allocatedMinutes;
          final risk = _ref.read(categoryRiskProvider(cat.id)).valueOrNull;
          final event = NudgeEvent(
            id: DateTime.now().millisecondsSinceEpoch.toString(),
            trigger: 'near_limit',
            categoryId: cat.id,
            overspendMinutes: 0,
            severity: 'soft',
            deliveredAt: DateTime.now(),
            riskLevel: risk?.riskLevel ?? 'medium',
            reasoningText: risk?.reasoning ??
                'Used ${(pct * 100).round()}% of ${cat.name} budget.',
            suggestionId: risk?.suggestionId,
          );
          await recordNudgeEvent(event);
          state = state.copyWith(
            hasPendingSoft: true,
            pendingCategoryId: cat.id,
          );
        }
        return;
      }
    }
  }

  Future<void> recordNudgeEvent(NudgeEvent event) async {
    state = state.copyWith(recentNudges: [event, ...state.recentNudges]);
    try {
      await _ref.read(localDbServiceProvider).saveNudgeEvent(event);
    } catch (_) {}
  }

  Future<void> recordNudgeAction(String eventId, String userAction, {
    String? categoryId,
    String? suggestionId,
  }) async {
    state = state.copyWith(
      recentNudges: [
        for (final e in state.recentNudges)
          if (e.id == eventId) e.copyWith(userAction: userAction) else e,
      ],
    );
    try {
      await _ref
          .read(localDbServiceProvider)
          .updateNudgeEventAction(eventId, userAction);
      if (categoryId != null && suggestionId != null) {
        await _ref.read(suggestionEngineProvider).recordFeedback(
              categoryId: categoryId,
              suggestionId: suggestionId,
              userAction: userAction,
            );
      }
    } catch (_) {}
  }

  void dismissNudge() {
    state = state.copyWith(
      hasPendingHard: false,
      hasPendingSoft: false,
      pendingCategoryId: null,
    );
  }

  void updatePreference(NotificationPreferences prefs) {
    state = state.copyWith(preferences: prefs);
    _ref.read(notificationPrefsProvider.notifier).update(prefs);
  }
}

final nudgeProvider =
    StateNotifierProvider<NudgeNotifier, NudgeState>((ref) => NudgeNotifier(ref));

// ═══════════════════════════════════════════════════════════════════════════════
// In-App Budget Overrun Alert — powered by SuggestionEngine
// ═══════════════════════════════════════════════════════════════════════════════

class OverBudgetAlert {
  final Category category;
  final int overspentMinutes;
  final String suggestion;
  final String? suggestionId;
  final String? packageId;
  final String? appName;

  const OverBudgetAlert({
    required this.category,
    required this.overspentMinutes,
    required this.suggestion,
    this.suggestionId,
    this.packageId,
    this.appName,
  });
}

class _AlertedNotifier extends StateNotifier<Set<String>> {
  _AlertedNotifier() : super({});
  void markAlerted(String id) => state = {...state, id};
  void resetAll() => state = {};
}

final alertedCategoriesProvider =
    StateNotifierProvider<_AlertedNotifier, Set<String>>(
  (ref) => _AlertedNotifier(),
);

/// Single source of truth for limit-type categories covered by Budget Overdrawn
/// nudges (delegated to [BudgetRulesService.overdrawnEnforcedCategories]).
const _alertableCategories = BudgetRulesService.overdrawnEnforcedCategories;

/// Emits the first enforced category whose budget is overdrawn (spent >= limit,
/// including 0m budgets for Social/Entertainment and any budgeted Utility >= 100%)
/// not yet alerted in-app, pulling a contextual suggestion.
final overBudgetAlertProvider = FutureProvider<OverBudgetAlert?>((ref) async {
  final categories = ref.watch(categoriesProvider);
  final alerted = ref.watch(alertedCategoriesProvider);
  final notifPrefs = ref.watch(notificationPrefsProvider);
  if (!notifPrefs.protectionEnabled ||
      !notifPrefs.masterNudgesEnabled ||
      !notifPrefs.budgetAlerts) {
    return null;
  }
  if (notifPrefs.isQuietTime(DateTime.now())) return null;

  final agg = ref.watch(todayAggregatedUsageProvider).valueOrNull;
  final engine = ref.watch(suggestionEngineProvider);
  const equiv = EquivalentActivityService();

  int unfinishedDw = 0;
  int unfinishedLearn = 0;
  for (final c in categories) {
    if (c.id == 'deep_work') {
      unfinishedDw = (c.allocatedMinutes - c.spentMinutes).clamp(0, 1440);
    } else if (c.id == 'learning') {
      unfinishedLearn = (c.allocatedMinutes - c.spentMinutes).clamp(0, 1440);
    }
  }

  for (final cat in categories) {
    if (!_alertableCategories.contains(cat.id)) continue;
    final isOverdrawn = BudgetRulesService.isCategoryOverdrawn(
      categoryId: cat.id,
      spentMinutes: cat.spentMinutes,
      budgetMinutes: cat.allocatedMinutes,
    );
    if (isOverdrawn && !alerted.contains(cat.id)) {
      final over = (cat.spentMinutes - cat.allocatedMinutes).clamp(0, 9999);
      final res = await engine.pickSuggestion(
        SuggestionContext(
          categoryId: cat.id,
          riskLevel: 'high',
          spentMinutes: cat.spentMinutes,
          allocatedMinutes: cat.allocatedMinutes,
          projectedMinutes: cat.spentMinutes,
          unfinishedDeepWorkMinutes: unfinishedDw,
          unfinishedLearningMinutes: unfinishedLearn,
          now: DateTime.now(),
          equivalentActivity: equiv.forMinutes(over),
        ),
      );
      final topApp = agg?.topAppForCategory(cat.id);
      return OverBudgetAlert(
        category: cat,
        overspentMinutes: over,
        suggestion: res.message,
        suggestionId: res.suggestionId,
        packageId: topApp?.packageId,
        appName: topApp?.appName,
      );
    }
  }
  return null;
});

/// Emits the first enforced category at warningThreshold%–99% budget.
final approachingLimitProvider = Provider<Category?>((ref) {
  final categories = ref.watch(categoriesProvider);
  final alerted = ref.watch(alertedCategoriesProvider);
  final notifPrefs = ref.watch(notificationPrefsProvider);
  if (!notifPrefs.masterNudgesEnabled || !notifPrefs.contextualNudges) {
    return null;
  }
  if (notifPrefs.isQuietTime(DateTime.now())) return null;
  final threshold =
      (notifPrefs.warningThresholdPercent.clamp(50, 100)) / 100.0;

  for (final cat in categories) {
    if (!BudgetRulesService.isOverdrawnEnforcedCategory(
      cat.id,
      cat.allocatedMinutes,
    )) {
      continue;
    }
    if (cat.allocatedMinutes <= 0) continue;
    final pct = cat.spentMinutes / cat.allocatedMinutes;
    if (pct >= threshold && pct < 1.0 && !alerted.contains('soft_${cat.id}')) {
      return cat;
    }
  }
  return null;
});

void markCategoryAlerted(WidgetRef ref, String categoryId) {
  ref.read(alertedCategoriesProvider.notifier).markAlerted(categoryId);
}

void markSoftAlerted(WidgetRef ref, String categoryId) {
  ref.read(alertedCategoriesProvider.notifier).markAlerted('soft_$categoryId');
}
