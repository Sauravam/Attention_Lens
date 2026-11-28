import 'dart:math' as math;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/risk_prediction.dart';
import '../models/category.dart';
import '../models/burn_rate.dart';
import 'local_db_service.dart';

/// Phase 2, Model 1 — Personalised on-device risk prediction engine.
///
/// Uses a 30-day SQLite history to compute an Exponential Moving Average
/// (EMA) baseline for each category on the current day-of-week. It then
/// compares today's projected end-of-day usage against that personalised
/// baseline to produce a risk score and human-readable reasoning.
///
/// Day-of-week filtering ensures the engine compares "like with like":
/// a typical Sunday (relaxed) is never used as the baseline on a workday.
///
/// Outlier days (sick days, travel, holidays) are excluded from the
/// baseline so they don't distort the normal picture.
///
/// Risk score = projected / ema_baseline:
///   < 0.80  → null      (no risk — on track)
///   0.80–1.0 → 'low'    (slightly elevated but likely fine)
///   1.0–1.3 → 'medium'  (will match or slightly exceed usual worst day)
///   > 1.3   → 'high'    (significantly above personal record)
///
/// Cold-start behaviour:
///   If fewer than [_minHistoryDays] days of history exist for this
///   day-of-week, the engine falls back to the simple burn-rate heuristic
///   so the user always gets useful feedback from Day 1.
class RiskPredictionService {
  final LocalDbService _db;

  /// EMA decay factor. 0.85 = most recent day has 85% weight of the
  /// previous step. Tune towards 1.0 for slower adaptation, towards 0.0
  /// for faster (more volatile) adaptation.
  static const double _emaDecay = 0.85;

  /// Below this number of same-day-of-week history rows, skip EMA and use
  /// the burn-rate fallback instead.
  static const int _minHistoryDays = 3;

  /// Result cache TTL — avoid re-running the full calculation on every
  /// widget rebuild. Cache expires after 30 minutes.
  static const Duration _cacheTtl = Duration(minutes: 30);

  final Map<String, _CachedPrediction> _cache = {};

  RiskPredictionService(this._db);

  // ── Public API ───────────────────────────────────────────────────

  /// Compute (or retrieve from cache) the risk prediction for [category].
  ///
  /// [burnRate] — current minutes-per-hour consumption rate (used both as
  /// the projection engine and as the cold-start fallback predictor).
  Future<RiskPrediction?> predict({
    required Category category,
    required BurnRate burnRate,
  }) async {
    if (category.allocatedMinutes <= 0) return null;

    // Return cached result if fresh
    final cached = _cache[category.id];
    if (cached != null &&
        DateTime.now().difference(cached.computedAt) < _cacheTtl) {
      return cached.prediction;
    }

    final prediction = await _compute(category, burnRate);
    _cache[category.id] = _CachedPrediction(
      prediction: prediction,
      computedAt: DateTime.now(),
    );
    return prediction;
  }

  /// Force-clear the cache for [categoryId] (call after markAsOutlier).
  void invalidate(String categoryId) => _cache.remove(categoryId);

  /// Clear all cached results (call after saveDailyUsage sync).
  void invalidateAll() => _cache.clear();

  // ── Core EMA calculation ─────────────────────────────────────────

  Future<RiskPrediction?> _compute(
    Category category,
    BurnRate burnRate,
  ) async {
    final now = DateTime.now();
    final hoursRemaining = (24 - now.hour - now.minute / 60.0).clamp(0.0, 24.0);
    final projectedAdditional = burnRate.minutesPerHour * hoursRemaining;
    final projectedTotal =
        (category.spentMinutes + projectedAdditional).clamp(0.0, double.infinity);

    // ── Fetch same-day-of-week history ───────────────────────────
    final rows = await _db.getHistoricalForCategory(
      category: category.id,
      dayOfWeek: now.weekday,
    );

    // ── Cold-start fallback ──────────────────────────────────────
    if (rows.length < _minHistoryDays) {
      return _burnRateFallback(category, burnRate, projectedTotal, now);
    }

    // ── EMA baseline calculation ─────────────────────────────────
    // Rows are already ordered newest-first from LocalDbService.
    final emaBaseline = _computeEma(rows);

    if (emaBaseline <= 0) {
      return _burnRateFallback(category, burnRate, projectedTotal, now);
    }

    // ── Risk scoring ─────────────────────────────────────────────
    final riskScore = projectedTotal / emaBaseline;
    final spentPct = category.spentMinutes / category.allocatedMinutes;

    // Also compute personal worst day for the reasoning string.
    final maxEver = rows.fold<int>(
      0,
      (m, r) => math.max(m, (r[LocalDbService.colMinutesSpent] as int? ?? 0)),
    );

    // ── Build result ──────────────────────────────────────────────
    if (riskScore > 1.3) {
      return _buildResult(
        category: category,
        riskLevel: 'high',
        riskScore: riskScore,
        projectedTotal: projectedTotal.round(),
        emaBaseline: emaBaseline.round(),
        maxEver: maxEver,
        burnRate: burnRate,
        hoursRemaining: hoursRemaining,
        spentPct: spentPct,
        now: now,
      );
    } else if (riskScore >= 1.0) {
      return _buildResult(
        category: category,
        riskLevel: 'medium',
        riskScore: riskScore,
        projectedTotal: projectedTotal.round(),
        emaBaseline: emaBaseline.round(),
        maxEver: maxEver,
        burnRate: burnRate,
        hoursRemaining: hoursRemaining,
        spentPct: spentPct,
        now: now,
      );
    } else if (riskScore >= 0.8) {
      return _buildResult(
        category: category,
        riskLevel: 'low',
        riskScore: riskScore,
        projectedTotal: projectedTotal.round(),
        emaBaseline: emaBaseline.round(),
        maxEver: maxEver,
        burnRate: burnRate,
        hoursRemaining: hoursRemaining,
        spentPct: spentPct,
        now: now,
      );
    }

    return null; // Safe — no nudge needed
  }

  // ── EMA helper ───────────────────────────────────────────────────

  /// Compute exponential moving average of minutes_spent across [rows].
  ///
  /// Rows are expected newest-first. The most recent row gets weight 1,
  /// the next gets _emaDecay, then _emaDecay^2, etc.
  ///
  /// Formula:  EMA = Σ(v[i] × d^i) / Σ(d^i)   where d = _emaDecay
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

  RiskPrediction _buildResult({
    required Category category,
    required String riskLevel,
    required double riskScore,
    required int projectedTotal,
    required int emaBaseline,
    required int maxEver,
    required BurnRate burnRate,
    required double hoursRemaining,
    required double spentPct,
    required DateTime now,
  }) {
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

    final suggestion = _buildSuggestion(
      category: category,
      riskLevel: riskLevel,
      overshootMin: overshootMin,
    );

    return RiskPrediction(
      id: '${category.id}_${now.millisecondsSinceEpoch}',
      categoryId: category.id,
      timeWindow: timeWindow,
      riskLevel: riskLevel,
      reasoning: reasoning,
      drivingFactor:
          'EMA baseline: ${emaBaseline}m | Projected: ${projectedTotal}m | '
          'Burn rate: ${burnRate.minutesPerHour.toStringAsFixed(1)}m/hr',
      generatedAt: now,
      suggestion: suggestion,
      projectedMinutes: projectedTotal,
      baselineMinutes: emaBaseline,
    );
  }

  /// Cold-start fallback: use simple burn-rate maths when not enough
  /// history exists for the EMA engine.
  RiskPrediction? _burnRateFallback(
    Category category,
    BurnRate burnRate,
    double projectedTotal,
    DateTime now,
  ) {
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

    return RiskPrediction(
      id: '${category.id}_${now.millisecondsSinceEpoch}',
      categoryId: category.id,
      timeWindow: '${(24 - now.hour)}h remaining',
      riskLevel: riskLevel,
      reasoning: riskLevel == 'high'
          ? 'At your current rate you\'ll overspend ${category.name} by '
              '${overshootMin}m today. Keep going and you\'ll have used '
              '${projectedTotal.round()}m against your ${category.allocatedMinutes}m budget.'
          : riskLevel == 'medium'
              ? 'You\'re on pace to just hit your ${category.name} limit. '
                  'You\'ve used ${(spentPct * 100).round()}% already.'
              : 'You\'ve used ${(spentPct * 100).round()}% of your '
                  '${category.name} budget. Slow down a little.',
      drivingFactor:
          'Burn rate fallback: ${burnRate.minutesPerHour.toStringAsFixed(1)}m/hr',
      generatedAt: now,
      suggestion: _buildSuggestion(
        category: category,
        riskLevel: riskLevel,
        overshootMin: overshootMin,
      ),
      projectedMinutes: projectedTotal.round(),
      baselineMinutes: category.allocatedMinutes,
    );
  }

  // ── Human-readable strings ───────────────────────────────────────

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

  /// Returns a short, actionable suggestion tailored to the category type.
  String _buildSuggestion({
    required Category category,
    required String riskLevel,
    required int overshootMin,
  }) {
    // Personalised by category name
    switch (category.id) {
      case 'social':
      case 'Social':
        return riskLevel == 'high'
            ? 'Put the phone face-down for an hour. Reply to messages later.'
            : 'Set a 10-minute timer before opening social apps.';
      case 'entertainment':
      case 'Entertainment':
        return riskLevel == 'high'
            ? 'Close the video app. Start a 5-min focus session instead.'
            : 'Finish this episode, then take a break.';
      case 'deepWork':
      case 'Deep Work':
        return 'Great focus today! Keep this momentum going.';
      case 'learning':
      case 'Learning':
        return 'Nice study session. Take a short break to consolidate memory.';
      default:
        return riskLevel == 'high'
            ? 'Take a screen break — your eyes will thank you.'
            : 'You\'re doing well — keep an eye on your pace.';
    }
  }

  String _dayName(int weekday) {
    const names = [
      '', 'Monday', 'Tuesday', 'Wednesday',
      'Thursday', 'Friday', 'Saturday', 'Sunday',
    ];
    return weekday >= 1 && weekday <= 7 ? names[weekday] : 'Today';
  }
}

// ── Cache helper ──────────────────────────────────────────────────

class _CachedPrediction {
  final RiskPrediction? prediction;
  final DateTime computedAt;
  const _CachedPrediction({required this.prediction, required this.computedAt});
}

// ── Riverpod provider ─────────────────────────────────────────────

final riskPredictionServiceProvider = Provider<RiskPredictionService>((ref) {
  final db = ref.watch(localDbServiceProvider);
  return RiskPredictionService(db);
});
