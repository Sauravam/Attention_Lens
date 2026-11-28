import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/nudge_event.dart';
import '../models/notification_preferences.dart';
import '../models/category.dart';
import 'budget_provider.dart';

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
  NudgeNotifier(this._ref) : super(const NudgeState());

  void checkForNudges() {
    final cats = _ref.read(categoriesProvider);
    for (final cat in cats) {
      if (cat.allocatedMinutes <= 0) continue;
      final pct = cat.spentMinutes / cat.allocatedMinutes;

      if (pct >= 1.0 && state.preferences.budgetAlerts) {
        if (!state.hasPendingHard) {
          final event = NudgeEvent(
            id: DateTime.now().millisecondsSinceEpoch.toString(),
            trigger: 'overspend',
            categoryId: cat.id,
            overspendMinutes: cat.spentMinutes - cat.allocatedMinutes,
            severity: 'hard',
            equivalentActivity: _equivalentActivity(
                cat.spentMinutes - cat.allocatedMinutes),
            deliveredAt: DateTime.now(),
          );
          state = state.copyWith(
            hasPendingHard: true,
            pendingCategoryId: cat.id,
            recentNudges: [event, ...state.recentNudges],
          );
        }
        return;
      } else if (pct >= 0.8 && state.preferences.contextualNudges) {
        if (!state.hasPendingSoft) {
          final event = NudgeEvent(
            id: DateTime.now().millisecondsSinceEpoch.toString(),
            trigger: 'near_limit',
            categoryId: cat.id,
            overspendMinutes:
                cat.spentMinutes - (cat.allocatedMinutes * 4 ~/ 5),
            severity: 'soft',
            deliveredAt: DateTime.now(),
          );
          state = state.copyWith(
            hasPendingSoft: true,
            pendingCategoryId: cat.id,
            recentNudges: [event, ...state.recentNudges],
          );
        }
        return;
      }
    }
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
  }

  String _equivalentActivity(int minutes) {
    if (minutes >= 30) return 'Read 15 pages 📖';
    if (minutes >= 15) return 'Walked 1km 🚶';
    if (minutes >= 5) return 'Done 20 push-ups 💪';
    return 'Taken 3 deep breaths 🧘';
  }
}

final nudgeProvider =
    StateNotifierProvider<NudgeNotifier, NudgeState>((ref) => NudgeNotifier(ref));

// ═══════════════════════════════════════════════════════════════════════════════
// In-App Budget Overrun Alert — shown as BudgetAlertOverlay in the foreground
// ═══════════════════════════════════════════════════════════════════════════════

/// Data for a single over-budget event passed to BudgetAlertOverlay.
class OverBudgetAlert {
  final Category category;
  final int overspentMinutes;
  final String suggestion;

  const OverBudgetAlert({
    required this.category,
    required this.overspentMinutes,
    required this.suggestion,
  });
}

/// Per-category AI suggestion shown inside BudgetAlertOverlay.
String budgetOverrunSuggestion(String categoryId, String categoryName) {
  return switch (categoryId) {
    'social' =>
      'Social time budget reached. Try a 10-min walk or journal entry — '
          'stepping away helps you re-engage more intentionally later.',
    'entertainment' =>
      'Entertainment budget crossed! Consider switching to a podcast '
          'while doing chores, or wind down with a book instead.',
    'deep_work' =>
      "Great focus session — but you've hit your Deep Work limit. "
          'Take a proper break: stretch, hydrate, and let your brain consolidate.',
    'learning' =>
      "Strong learning day! You've hit your Learning limit. "
          'Rest is when memory consolidates — give your brain time to absorb.',
    'utility' =>
      'Utility apps are eating more time than planned. Try batching '
          'email, maps, and banking into one focused slot tomorrow.',
    _ =>
      "You've exceeded your $categoryName budget. Consider a 5-minute "
          'break and re-evaluate how to spend your remaining attention today.',
  };
}

// ── Session-level deduplication ───────────────────────────────────────────────

/// Tracks which categoryIds have already shown an overlay this app session.
/// Prevents repeated alerts on every _syncUsage() poll.
class _AlertedNotifier extends StateNotifier<Set<String>> {
  _AlertedNotifier() : super({});
  void markAlerted(String id) => state = {...state, id};
  void resetAll() => state = {};
}

final alertedCategoriesProvider =
    StateNotifierProvider<_AlertedNotifier, Set<String>>(
  (ref) => _AlertedNotifier(),
);

// ── Over-budget detector ──────────────────────────────────────────────────────

/// Categories that trigger the hard in-app overlay alert.
/// Only Social and Entertainment are "passive spend" categories where
/// an interruption nudge is appropriate. Productive and utility categories
/// should never block the user with a pop-up.
const _alertableCategories = {'social', 'entertainment'};

/// Emits the first Social/Entertainment category that is >= 100% budget
/// AND not yet alerted this session.
/// Dashboard watches this and shows BudgetAlertOverlay on non-null value.
final overBudgetAlertProvider = Provider<OverBudgetAlert?>((ref) {
  final categories = ref.watch(categoriesProvider);
  final alerted = ref.watch(alertedCategoriesProvider);

  for (final cat in categories) {
    if (!_alertableCategories.contains(cat.id)) continue; // only social/entertainment
    if (cat.allocatedMinutes <= 0) continue;
    if (cat.spentMinutes >= cat.allocatedMinutes &&
        !alerted.contains(cat.id)) {
      return OverBudgetAlert(
        category: cat,
        overspentMinutes:
            (cat.spentMinutes - cat.allocatedMinutes).clamp(0, 9999),
        suggestion: budgetOverrunSuggestion(cat.id, cat.name),
      );
    }
  }
  return null;
});

/// Emits the first Social/Entertainment category at 80–99% budget
/// (soft nudge — SnackBar only, not an overlay).
final approachingLimitProvider = Provider<Category?>((ref) {
  final categories = ref.watch(categoriesProvider);
  final alerted = ref.watch(alertedCategoriesProvider);

  for (final cat in categories) {
    if (!_alertableCategories.contains(cat.id)) continue; // only social/entertainment
    if (cat.allocatedMinutes <= 0) continue;
    final pct = cat.spentMinutes / cat.allocatedMinutes;
    if (pct >= 0.8 && pct < 1.0 && !alerted.contains('soft_${cat.id}')) {
      return cat;
    }
  }
  return null;
});

/// Mark a hard-alert category as shown so it won't repeat this session.
void markCategoryAlerted(WidgetRef ref, String categoryId) {
  ref.read(alertedCategoriesProvider.notifier).markAlerted(categoryId);
}

/// Mark a soft (80%) alert as shown.
void markSoftAlerted(WidgetRef ref, String categoryId) {
  ref.read(alertedCategoriesProvider.notifier).markAlerted('soft_$categoryId');
}
