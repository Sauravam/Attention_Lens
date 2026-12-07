import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/risk_prediction.dart';
import '../models/category.dart';
import '../services/risk_prediction_service.dart';
import '../services/local_db_service.dart';
import 'budget_provider.dart';

// ── Per-category async risk prediction ───────────────────────────────────────

/// Returns the EMA risk prediction for a single [categoryId].
/// Reads live burn rate and category state from [budgetProvider].
///
/// Returns null if:
///   - The category has no allocation
///   - Risk score is below the 'low' threshold (< 0.8)
///   - Not enough history yet (cold-start heuristic returns null)
final categoryRiskProvider = FutureProvider.family<RiskPrediction?, String>(
  (ref, categoryId) async {
    final categories = ref.watch(categoriesProvider);
    final category = categories.firstWhere(
      (c) => c.id == categoryId,
      orElse: () => const Category(
        id: '',
        name: '',
        colorValue: 0xFF000000,
        iconName: '',
        allocatedMinutes: 0,
      ),
    );
    if (category.id.isEmpty || category.allocatedMinutes <= 0) return null;

    final burnRate = ref.watch(burnRateProvider);
    final riskService = ref.watch(riskPredictionServiceProvider);
    final unfinishedDw = _unfinishedMinutes(categories, 'deep_work');
    final unfinishedLearn = _unfinishedMinutes(categories, 'learning');

    return riskService.predict(
      category: category,
      burnRate: burnRate,
      unfinishedDeepWorkMinutes: unfinishedDw,
      unfinishedLearningMinutes: unfinishedLearn,
    );
  },
);

// ── Aggregate: highest-risk category today ────────────────────────────────────

/// Returns the single highest-risk prediction across all categories.
/// Used by the Dashboard AI Insight card.
final highestRiskProvider = FutureProvider<RiskPrediction?>((ref) async {
  final categories = ref.watch(categoriesProvider);
  final burnRate = ref.watch(burnRateProvider);
  final riskService = ref.watch(riskPredictionServiceProvider);
  final unfinishedDw = _unfinishedMinutes(categories, 'deep_work');
  final unfinishedLearn = _unfinishedMinutes(categories, 'learning');

  RiskPrediction? highest;
  int highestRank = 0;

  for (final category in categories) {
    final prediction = await riskService.predict(
      category: category,
      burnRate: burnRate,
      unfinishedDeepWorkMinutes: unfinishedDw,
      unfinishedLearningMinutes: unfinishedLearn,
    );
    if (prediction == null) continue;

    final rank = _riskRank(prediction.riskLevel);
    if (rank > highestRank) {
      highestRank = rank;
      highest = prediction;
    }
  }
  return highest;
});

int _unfinishedMinutes(List<Category> cats, String id) {
  for (final c in cats) {
    if (c.id == id) {
      final rem = c.allocatedMinutes - c.spentMinutes;
      return rem > 0 ? rem : 0;
    }
  }
  return 0;
}

int _riskRank(String level) {
  switch (level) {
    case 'high':   return 3;
    case 'medium': return 2;
    case 'low':    return 1;
    default:       return 0;
  }
}

// ── Outlier toggle ────────────────────────────────────────────────────────────

/// Whether today has been marked as an outlier in SQLite.
/// An outlier day is excluded from the EMA baseline calculation.
final todayIsOutlierProvider = FutureProvider<bool>((ref) async {
  final db = ref.watch(localDbServiceProvider);
  final today = DateTime.now().toIso8601String().substring(0, 10);
  return db.isDayOutlier(today);
});

/// Notifier that toggles today's outlier flag in SQLite and
/// invalidates the risk cache so the next prediction uses updated history.
class OutlierNotifier extends StateNotifier<AsyncValue<bool>> {
  final LocalDbService _db;
  final RiskPredictionService _risk;
  final String _today;

  OutlierNotifier(this._db, this._risk)
      : _today = DateTime.now().toIso8601String().substring(0, 10),
        super(const AsyncValue.loading()) {
    _load();
  }

  Future<void> _load() async {
    state = AsyncValue.data(await _db.isDayOutlier(_today));
  }

  Future<void> toggle() async {
    final current = state.valueOrNull ?? false;
    await _db.markDayAsOutlier(_today, isOutlier: !current);
    _risk.invalidateAll(); // force EMA recalculation without stale cache
    state = AsyncValue.data(!current);
  }
}

final outlierNotifierProvider =
    StateNotifierProvider<OutlierNotifier, AsyncValue<bool>>((ref) {
  final db = ref.watch(localDbServiceProvider);
  final risk = ref.watch(riskPredictionServiceProvider);
  return OutlierNotifier(db, risk);
});

// ── Legacy stub provider (kept for backwards compat) ─────────────────────────

class RiskPredictionNotifier extends StateNotifier<RiskPrediction?> {
  RiskPredictionNotifier() : super(null);
  void clearRisk() => state = null;
}

final riskPredictionProvider =
    StateNotifierProvider<RiskPredictionNotifier, RiskPrediction?>(
        (ref) => RiskPredictionNotifier());
