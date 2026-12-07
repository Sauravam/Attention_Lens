import 'dart:math' as math;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/risk_prediction.dart';
import '../models/category.dart';
import '../models/burn_rate.dart';
import 'budget_rules_service.dart';
import 'equivalent_activity_service.dart';
import 'local_db_service.dart';
import 'suggestion_engine.dart';

/// Phase 2, Model 1 — Personalised on-device risk prediction engine.
///
/// Uses a 30-day SQLite history to compute an Exponential Moving Average
/// (EMA) baseline for each category on the current day-of-week. It then
/// compares today's projected end-of-day usage against that personalised
/// baseline to produce a risk score and human-readable reasoning.
class RiskPredictionService {
  final LocalDbService _db;
  final SuggestionEngine _suggestionEngine;
  static const EquivalentActivityService _equiv = EquivalentActivityService();

  static const double _emaDecay = 0.85;
  static const int _minHistoryDays = 3;
  static const Duration _cacheTtl = Duration(minutes: 30);

  final Map<String, _CachedPrediction> _cache = {};

  RiskPredictionService(
    this._db, {
    SuggestionEngine? suggestionEngine,
  }) : _suggestionEngine = suggestionEngine ?? SuggestionEngine(_db);

  // ── Public API ───────────────────────────────────────────────────

  Future<RiskPrediction?> predict({
    required Category category,
    required BurnRate burnRate,
    int unfinishedDeepWorkMinutes = 0,
    int unfinishedLearningMinutes = 0,
    bool recordSuggestionHistory = true,
  }) async {
    if (category.allocatedMinutes <= 0) return null;

    final cached = _cache[category.id];
    if (cached != null &&
        DateTime.now().difference(cached.computedAt) < _cacheTtl) {
      return cached.prediction;
    }

    final prediction = await _compute(
      category,
      burnRate,
      unfinishedDeepWorkMinutes: unfinishedDeepWorkMinutes,
      unfinishedLearningMinutes: unfinishedLearningMinutes,
      recordSuggestionHistory: recordSuggestionHistory,
    );
    _cache[category.id] = _CachedPrediction(
      prediction: prediction,
      computedAt: DateTime.now(),
    );
    return prediction;
  }

  void invalidate(String categoryId) => _cache.remove(categoryId);

  void invalidateAll() => _cache.clear();

  // ── Core EMA calculation ─────────────────────────────────────────

  Future<RiskPrediction?> _compute(
    Category category,
    BurnRate burnRate, {
    required int unfinishedDeepWorkMinutes,
    required int unfinishedLearningMinutes,
    required bool recordSuggestionHistory,
  }) async {
    final now = DateTime.now();
    final hoursRemaining = (24 - now.hour - now.minute / 60.0).clamp(0.0, 24.0);
    final projectedAdditional = burnRate.minutesPerHour * hoursRemaining;
    final projectedTotal =
        (category.spentMinutes + projectedAdditional).clamp(0.0, double.infinity);

    final rows = await _db.getHistoricalForCategory(
      category: category.id,
      dayOfWeek: now.weekday,
    );

    if (rows.length < _minHistoryDays) {
      return _burnRateFallback(
        category,
        burnRate,
        projectedTotal,
        now,
        unfinishedDeepWorkMinutes: unfinishedDeepWorkMinutes,
        unfinishedLearningMinutes: unfinishedLearningMinutes,
        recordSuggestionHistory: recordSuggestionHistory,
      );
    }

    final emaBaseline = _computeEma(rows);

    if (emaBaseline <= 0) {
      return _burnRateFallback(
        category,
        burnRate,
        projectedTotal,
        now,
        unfinishedDeepWorkMinutes: unfinishedDeepWorkMinutes,
        unfinishedLearningMinutes: unfinishedLearningMinutes,
        recordSuggestionHistory: recordSuggestionHistory,
      );
    }

    final riskScore = projectedTotal / emaBaseline;
    final spentPct = category.spentMinutes / category.allocatedMinutes;
    final maxEver = rows.fold<int>(
      0,
      (m, r) => math.max(m, (r[LocalDbService.colMinutesSpent] as int? ?? 0)),
    );

    final String? riskLevel;
    if (riskScore > 1.3) {
      riskLevel = 'high';
    } else if (riskScore >= 1.0) {
      riskLevel = 'medium';
    } else if (riskScore >= 0.8) {
      riskLevel = 'low';
    } else {
      return null;
    }

    return _buildResult(
      category: category,
      riskLevel: riskLevel,
      riskScore: riskScore,
      projectedTotal: projectedTotal.round(),
      emaBaseline: emaBaseline.round(),
      maxEver: maxEver,
      streakDays: rows.length,
      burnRate: burnRate,
      hoursRemaining: hoursRemaining,
      spentPct: spentPct,
      now: now,
      unfinishedDeepWorkMinutes: unfinishedDeepWorkMinutes,
      unfinishedLearningMinutes: unfinishedLearningMinutes,
      recordSuggestionHistory: recordSuggestionHistory,
    );
  }

  double _computeEma(List<Map<String, dynamic>> rows) {
    double weightedSum = 0.0;
    double totalWeight = 0.0;
    double weight = 1.0;

    for (final row in rows) {
      final minutes =
          (row[LocalDbService.colMinutesSpent] as int? ?? 0).toDouble();
      weightedSum += minutes * weight;
      totalWeight += weight;
      weight *= _emaDecay;
    }

    return totalWeight > 0 ? weightedSum / totalWeight : 0.0;
  }

  // ── Result builders ──────────────────────────────────────────────

  Future<RiskPrediction> _buildResult({
    required Category category,
    required String riskLevel,
    required double riskScore,
    required int projectedTotal,
    required int emaBaseline,
    required int maxEver,
    required int streakDays,
    required BurnRate burnRate,
    required double hoursRemaining,
    required double spentPct,
    required DateTime now,
    required int unfinishedDeepWorkMinutes,
    required int unfinishedLearningMinutes,
    required bool recordSuggestionHistory,
  }) async {
    final dayName = _dayName(now.weekday);
    final timeWindow = '${hoursRemaining.floor()}h remaining';
    final overshootMin = math.max(0, projectedTotal - category.allocatedMinutes);

    final reasoning = _buildReasoning(
      category: category,
      riskLevel: riskLevel,
      projectedTotal: projectedTotal,
      emaBaseline: emaBaseline,
      maxEver: maxEver,
      dayName: dayName,
      spentPct: spentPct,
      overshootMin: overshootMin,
    );

    final sug = await _suggestionEngine.pickSuggestion(
      SuggestionContext(
        categoryId: category.id,
        riskLevel: riskLevel,
        spentMinutes: category.spentMinutes,
        allocatedMinutes: category.allocatedMinutes,
        baselineMinutes: emaBaseline,
        projectedMinutes: projectedTotal,
        unfinishedDeepWorkMinutes: unfinishedDeepWorkMinutes,
        unfinishedLearningMinutes: unfinishedLearningMinutes,
        streakDays: streakDays,
        now: now,
        equivalentActivity: _equiv.forMinutes(math.max(5, overshootMin)),
      ),
      recordHistory: recordSuggestionHistory,
    );

    final prediction = RiskPrediction(
      id: '${category.id}_${now.millisecondsSinceEpoch}',
      categoryId: category.id,
      timeWindow: timeWindow,
      riskLevel: riskLevel,
      reasoning: reasoning,
      drivingFactor:
          'EMA baseline: ${emaBaseline}m | Projected: ${projectedTotal}m | '
          'Burn rate: ${burnRate.minutesPerHour.toStringAsFixed(1)}m/hr',
      generatedAt: now,
      suggestion: sug.message,
      suggestionId: sug.suggestionId,
      projectedMinutes: projectedTotal,
      baselineMinutes: emaBaseline,
    );

    if (recordSuggestionHistory) {
      try {
        await _db.saveRiskPredictionLog(
          id: prediction.id,
          date: BudgetRulesService.dateKey(now),
          category: category.id,
          riskLevel: riskLevel,
          riskScore: riskScore,
          coldStartFallback: false,
          projectedMinutes: projectedTotal,
          baselineMinutes: emaBaseline,
          budgetMinutes: category.allocatedMinutes,
          burnRateMph: burnRate.minutesPerHour,
          reasoningText: reasoning,
          drivingFactor: prediction.drivingFactor,
          suggestionId: sug.suggestionId,
          suggestionText: sug.message,
          predictedAt: now,
        );
      } catch (_) {}
    }

    return prediction;
  }

  Future<RiskPrediction?> _burnRateFallback(
    Category category,
    BurnRate burnRate,
    double projectedTotal,
    DateTime now, {
    required int unfinishedDeepWorkMinutes,
    required int unfinishedLearningMinutes,
    required bool recordSuggestionHistory,
  }) async {
    if (category.allocatedMinutes <= 0) return null;
    final projectedPct = projectedTotal / category.allocatedMinutes;
    final spentPct = category.spentMinutes / category.allocatedMinutes;

    String riskLevel;
    if (projectedPct >= 1.5) {
      riskLevel = 'high';
    } else if (projectedPct >= 1.0) {
      riskLevel = 'medium';
    } else if (spentPct >= 0.7) {
      riskLevel = 'low';
    } else {
      return null;
    }

    final overshootMin = math.max(
      0,
      projectedTotal.round() - category.allocatedMinutes,
    );

    final sug = await _suggestionEngine.pickSuggestion(
      SuggestionContext(
        categoryId: category.id,
        riskLevel: riskLevel,
        spentMinutes: category.spentMinutes,
        allocatedMinutes: category.allocatedMinutes,
        baselineMinutes: category.allocatedMinutes,
        projectedMinutes: projectedTotal.round(),
        unfinishedDeepWorkMinutes: unfinishedDeepWorkMinutes,
        unfinishedLearningMinutes: unfinishedLearningMinutes,
        streakDays: 0,
        now: now,
        equivalentActivity: _equiv.forMinutes(math.max(5, overshootMin)),
      ),
      recordHistory: recordSuggestionHistory,
    );

    final reasoning = riskLevel == 'high'
        ? 'At your current rate you\'ll overspend ${category.name} by '
            '${overshootMin}m today. Keep going and you\'ll have used '
            '${projectedTotal.round()}m against your ${category.allocatedMinutes}m budget.'
        : riskLevel == 'medium'
            ? 'You\'re on pace to just hit your ${category.name} limit. '
                'You\'ve used ${(spentPct * 100).round()}% already.'
            : 'You\'ve used ${(spentPct * 100).round()}% of your '
                '${category.name} budget. Slow down a little.';
    final drivingFactor =
        'Burn rate fallback: ${burnRate.minutesPerHour.toStringAsFixed(1)}m/hr';

    final prediction = RiskPrediction(
      id: '${category.id}_${now.millisecondsSinceEpoch}',
      categoryId: category.id,
      timeWindow: '${(24 - now.hour)}h remaining',
      riskLevel: riskLevel,
      reasoning: reasoning,
      drivingFactor: drivingFactor,
      generatedAt: now,
      suggestion: sug.message,
      suggestionId: sug.suggestionId,
      projectedMinutes: projectedTotal.round(),
      baselineMinutes: category.allocatedMinutes,
    );

    if (recordSuggestionHistory) {
      try {
        await _db.saveRiskPredictionLog(
          id: prediction.id,
          date: BudgetRulesService.dateKey(now),
          category: category.id,
          riskLevel: riskLevel,
          riskScore: projectedPct,
          coldStartFallback: true,
          projectedMinutes: projectedTotal.round(),
          baselineMinutes: category.allocatedMinutes,
          budgetMinutes: category.allocatedMinutes,
          burnRateMph: burnRate.minutesPerHour,
          reasoningText: reasoning,
          drivingFactor: drivingFactor,
          suggestionId: sug.suggestionId,
          suggestionText: sug.message,
          predictedAt: now,
        );
      } catch (_) {}
    }

    return prediction;
  }

  String _buildReasoning({
    required Category category,
    required String riskLevel,
    required int projectedTotal,
    required int emaBaseline,
    required int maxEver,
    required String dayName,
    required double spentPct,
    required int overshootMin,
  }) {
    final spent = category.spentMinutes;
    final budget = category.allocatedMinutes;

    switch (riskLevel) {
      case 'high':
        if (projectedTotal > maxEver && maxEver > 0) {
          return 'You\'ve used ${spent}m on ${category.name} today. '
              'On ${dayName}s you usually use ${emaBaseline}m — you\'re on pace for '
              '${projectedTotal}m, which would be a personal record. '
              'You\'ll overshoot your ${budget}m budget by ${overshootMin}m.';
        }
        return 'You\'ve used ${spent}m on ${category.name} today. '
            'On ${dayName}s you typically use ${emaBaseline}m — you\'re '
            'projected to hit ${projectedTotal}m, which is '
            '${((projectedTotal / emaBaseline - 1) * 100).round()}% above your usual.';

      case 'medium':
        return 'You\'ve used ${spent}m on ${category.name} today '
            '(${(spentPct * 100).round()}% of your budget). '
            'On a typical $dayName you use ${emaBaseline}m — '
            'you\'re on pace for ${projectedTotal}m. Time to wind down.';

      case 'low':
        return 'You\'ve used ${spent}m on ${category.name} so far. '
            'Your typical $dayName usage is ${emaBaseline}m — '
            'you\'re slightly above your usual pace.';

      default:
        return '';
    }
  }

  String _dayName(int weekday) {
    const names = [
      '',
      'Monday',
      'Tuesday',
      'Wednesday',
      'Thursday',
      'Friday',
      'Saturday',
      'Sunday',
    ];
    return weekday >= 1 && weekday <= 7 ? names[weekday] : 'Today';
  }
}

class _CachedPrediction {
  final RiskPrediction? prediction;
  final DateTime computedAt;
  const _CachedPrediction({required this.prediction, required this.computedAt});
}

final riskPredictionServiceProvider = Provider<RiskPredictionService>((ref) {
  final db = ref.watch(localDbServiceProvider);
  return RiskPredictionService(db);
});
