import 'dart:math' as math;
import 'local_db_service.dart';

/// Context passed into [SuggestionEngine] to personalise coaching suggestions.
class SuggestionContext {
  final String categoryId;
  final String riskLevel; // 'low' | 'medium' | 'high'
  final int spentMinutes;
  final int allocatedMinutes;
  final int baselineMinutes;
  final int projectedMinutes;
  final int unfinishedDeepWorkMinutes;
  final int unfinishedLearningMinutes;
  final int streakDays;
  final DateTime now;
  final String? equivalentActivity;

  const SuggestionContext({
    required this.categoryId,
    required this.riskLevel,
    required this.spentMinutes,
    required this.allocatedMinutes,
    this.baselineMinutes = 0,
    this.projectedMinutes = 0,
    this.unfinishedDeepWorkMinutes = 0,
    this.unfinishedLearningMinutes = 0,
    this.streakDays = 0,
    required this.now,
    this.equivalentActivity,
  });

  int get remainingMinutes => math.max(0, allocatedMinutes - spentMinutes);
  int get overshootMinutes => math.max(0, projectedMinutes - allocatedMinutes);
  int get overSpentNowMinutes => math.max(0, spentMinutes - allocatedMinutes);
  bool get isWeekend =>
      now.weekday == DateTime.saturday || now.weekday == DateTime.sunday;

  String get timeSlot {
    final h = now.hour;
    if (h >= 5 && h < 12) return 'morning';
    if (h >= 12 && h < 17) return 'afternoon';
    if (h >= 17 && h < 22) return 'evening';
    return 'night';
  }

  String get dayName {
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
    return now.weekday >= 1 && now.weekday <= 7 ? names[now.weekday] : 'today';
  }
}

class SuggestionResult {
  final String suggestionId;
  final String message;

  const SuggestionResult({
    required this.suggestionId,
    required this.message,
  });
}

class SuggestionTemplate {
  final String id;
  final String category;
  final String riskLevel; // 'low' | 'medium' | 'high'
  final String template;
  final Set<String> timeSlots;
  final bool? weekendOnly;
  final bool requiresUnfinishedProductive;
  final bool requiresStreakOrBaseline;

  const SuggestionTemplate({
    required this.id,
    required this.category,
    required this.riskLevel,
    required this.template,
    this.timeSlots = const {},
    this.weekendOnly,
    this.requiresUnfinishedProductive = false,
    this.requiresStreakOrBaseline = false,
  });
}

/// Phase 2 (#5) — On-device contextual suggestion engine.
///
/// Replaces static strings with a pool of >= 8 variants per (category × risk)
/// plus time-of-day, weekend, unfinished productive budget, and EMA baseline
/// contextual variants. Guarantees no repeats within the last [noRepeatWindow]
/// shown items per category and weights toward suggestions with positive
/// historical `user_action` outcomes.
class SuggestionEngine {
  final LocalDbService _db;
  final int noRepeatWindow;

  static const Set<String> positiveActions = {
    'pivoted',
    'accepted',
    'started_focus',
    'helpful',
    'closed',
  };

  static const Set<String> negativeActions = {
    'dismissed',
    'ignored',
    'paused_5m',
  };

  SuggestionEngine(this._db, {this.noRepeatWindow = 5});

  /// Select a non-repeating, context-aware suggestion for [ctx].
  ///
  /// When [recordHistory] is true, logs the chosen `suggestionId` to SQLite
  /// `suggestion_history`.
  Future<SuggestionResult> pickSuggestion(
    SuggestionContext ctx, {
    bool recordHistory = true,
  }) async {
    final normalizedCat = _normalizeCategory(ctx.categoryId);
    final normalizedRisk = _normalizeRisk(ctx.riskLevel);

    final candidates = allTemplates
        .where(
          (t) => t.category == normalizedCat && t.riskLevel == normalizedRisk,
        )
        .toList();

    final pool = candidates.isNotEmpty
        ? candidates
        : allTemplates.where((t) => t.category == normalizedCat).toList();

    final history =
        await _db.getRecentSuggestionHistory(normalizedCat, limit: 30);

    // Distinct recent IDs in reverse-chronological order.
    final recentIds = <String>[];
    for (final row in history) {
      final sid = row[LocalDbService.colSuggestionId] as String?;
      if (sid != null && !recentIds.contains(sid)) {
        recentIds.add(sid);
      }
    }
    final excludedIds = recentIds.take(noRepeatWindow).toSet();

    // Aggregate feedback weights across history.
    final posCounts = <String, int>{};
    final negCounts = <String, int>{};
    for (final row in history) {
      final sid = row[LocalDbService.colSuggestionId] as String?;
      final action = row[LocalDbService.colUserAction] as String?;
      if (sid == null || action == null) continue;
      if (positiveActions.contains(action)) {
        posCounts[sid] = (posCounts[sid] ?? 0) + 1;
      } else if (negativeActions.contains(action)) {
        negCounts[sid] = (negCounts[sid] ?? 0) + 1;
      }
    }

    var eligible = pool.where((t) => !excludedIds.contains(t.id)).toList();
    if (eligible.isEmpty) {
      eligible = pool;
    }

    eligible.sort((a, b) {
      final scoreB = _scoreTemplate(b, ctx, posCounts, negCounts, recentIds);
      final scoreA = _scoreTemplate(a, ctx, posCounts, negCounts, recentIds);
      final cmp = scoreB.compareTo(scoreA);
      if (cmp != 0) return cmp;
      return _tieBreak(a.id, ctx).compareTo(_tieBreak(b.id, ctx));
    });

    final chosen = eligible.first;
    final message = formatTemplate(chosen.template, ctx);

    if (recordHistory) {
      await _db.recordSuggestionShown(
        category: normalizedCat,
        suggestionId: chosen.id,
        suggestionText: message,
        shownAt: ctx.now,
      );
    }

    return SuggestionResult(suggestionId: chosen.id, message: message);
  }

  /// Record user feedback on a previously shown suggestion.
  Future<void> recordFeedback({
    required String categoryId,
    required String suggestionId,
    required String userAction,
  }) async {
    await _db.updateSuggestionAction(
      category: _normalizeCategory(categoryId),
      suggestionId: suggestionId,
      userAction: userAction,
    );
  }

  double _scoreTemplate(
    SuggestionTemplate t,
    SuggestionContext ctx,
    Map<String, int> posCounts,
    Map<String, int> negCounts,
    List<String> recentIds,
  ) {
    var score = 1.0;

    // Historical feedback weights
    final pos = posCounts[t.id] ?? 0;
    final neg = negCounts[t.id] ?? 0;
    score += pos * 0.75;
    score -= neg * 0.45;

    // Time-of-day relevance
    if (t.timeSlots.isNotEmpty) {
      if (t.timeSlots.contains(ctx.timeSlot)) {
        score += 0.9;
      } else {
        score -= 0.4;
      }
    }

    // Weekend vs weekday relevance
    if (t.weekendOnly != null) {
      score += (t.weekendOnly == ctx.isWeekend) ? 0.6 : -0.5;
    }

    // Unfinished Deep Work / Learning preference
    final hasUnfinished =
        ctx.unfinishedDeepWorkMinutes > 0 || ctx.unfinishedLearningMinutes > 0;
    if (t.requiresUnfinishedProductive) {
      score += hasUnfinished ? 0.85 : -0.6;
    }

    // Streak / EMA baseline preference
    final hasBaselineOrStreak =
        ctx.streakDays >= 2 || ctx.baselineMinutes > 0;
    if (t.requiresStreakOrBaseline) {
      score += hasBaselineOrStreak ? 0.65 : -0.3;
    }

    // Freshness bonus for suggestions not recently shown
    final idx = recentIds.indexOf(t.id);
    if (idx == -1) {
      score += 0.35;
    } else if (idx >= noRepeatWindow + 3) {
      score += 0.15;
    }

    return score;
  }

  int _tieBreak(String id, SuggestionContext ctx) {
    final seed =
        ctx.now.year * 1000 + ctx.now.month * 50 + ctx.now.day + ctx.now.hour;
    return (id.hashCode ^ seed) & 0x7fffffff;
  }

  /// Interpolate live metrics into [template] placeholders.
  static String formatTemplate(String template, SuggestionContext ctx) {
    final unfinishedTarget = ctx.unfinishedLearningMinutes >=
            ctx.unfinishedDeepWorkMinutes
        ? '${ctx.unfinishedLearningMinutes}m of Learning'
        : '${ctx.unfinishedDeepWorkMinutes}m of Deep Work';
    final equiv = ctx.equivalentActivity ?? 'a 10-min walk';
    final isOverdrawnNow = ctx.spentMinutes >= ctx.allocatedMinutes;
    final overshootOrSpent = isOverdrawnNow
        ? math.max(1, ctx.overSpentNowMinutes)
        : (ctx.overshootMinutes > 0
            ? ctx.overshootMinutes
            : math.max(1, ctx.overSpentNowMinutes));

    var formatted = template
        .replaceAll('{spent}', '${ctx.spentMinutes}m')
        .replaceAll('{budget}', '${ctx.allocatedMinutes}m')
        .replaceAll('{remaining}', '${ctx.remainingMinutes}m')
        .replaceAll('{overshoot}', '${overshootOrSpent}m')
        .replaceAll('{baseline}', '${ctx.baselineMinutes}m')
        .replaceAll('{projected}', '${ctx.projectedMinutes}m')
        .replaceAll('{unfinishedDW}', '${ctx.unfinishedDeepWorkMinutes}m')
        .replaceAll('{unfinishedLearn}', '${ctx.unfinishedLearningMinutes}m')
        .replaceAll('{unfinishedTarget}', unfinishedTarget)
        .replaceAll('{streak}', '${math.max(1, ctx.streakDays)}d')
        .replaceAll('{dayName}', ctx.dayName)
        .replaceAll('{equiv}', equiv);

    if (isOverdrawnNow &&
        (formatted.contains('projected') ||
            formatted.contains('Projected') ||
            formatted.contains('on track for') ||
            formatted.contains('is heading') ||
            formatted.contains('Pace heads toward'))) {
      final over = ctx.overSpentNowMinutes;
      final capName = ctx.categoryId == 'deep_work'
          ? 'Deep Work'
          : ctx.categoryId[0].toUpperCase() + ctx.categoryId.substring(1);
      final targetName =
          ctx.unfinishedLearningMinutes >= ctx.unfinishedDeepWorkMinutes
              ? 'Learning'
              : 'Deep Work';
      final actionHint = (ctx.unfinishedDeepWorkMinutes > 0 ||
              ctx.unfinishedLearningMinutes > 0)
          ? 'Switch to 25m of $targetName right now.'
          : 'Swap the next break for $equiv.';
      formatted =
          'You\'re ${over}m over your ${ctx.allocatedMinutes}m $capName budget. $actionHint';
    }
    return formatted;
  }

  static String _normalizeCategory(String raw) {
    switch (raw.toLowerCase().replaceAll(' ', '_')) {
      case 'deep_work':
      case 'deepwork':
        return 'deep_work';
      case 'social':
        return 'social';
      case 'learning':
        return 'learning';
      case 'entertainment':
        return 'entertainment';
      default:
        return 'utility';
    }
  }

  static String _normalizeRisk(String raw) {
    switch (raw.toLowerCase()) {
      case 'high':
        return 'high';
      case 'medium':
        return 'medium';
      default:
        return 'low';
    }
  }

  /// Complete template pool: >= 8 variants per (5 categories × 3 risk levels) = 120+.
  static final List<SuggestionTemplate> allTemplates = [
    // ═══════════════════════════════════════════════════════════════
    // SOCIAL — LOW RISK (8 variants)
    // ═══════════════════════════════════════════════════════════════
    const SuggestionTemplate(
      id: 'soc_low_1',
      category: 'social',
      riskLevel: 'low',
      timeSlots: {'morning'},
      template:
          'Morning check-in: {spent} used out of {budget} on Social. Keep {remaining} in reserve for later.',
    ),
    const SuggestionTemplate(
      id: 'soc_low_2',
      category: 'social',
      riskLevel: 'low',
      timeSlots: {'afternoon'},
      template:
          'Midday pacing check: {remaining} left in your Social budget. Batch replies after your next focus block.',
    ),
    const SuggestionTemplate(
      id: 'soc_low_3',
      category: 'social',
      riskLevel: 'low',
      timeSlots: {'evening'},
      template:
          'Evening Social balance: {spent} spent vs {budget} limit. Leave notifications muted during dinner.',
    ),
    const SuggestionTemplate(
      id: 'soc_low_4',
      category: 'social',
      riskLevel: 'low',
      requiresUnfinishedProductive: true,
      template:
          'You still have {remaining} of Social and {unfinishedTarget} unfinished today. Knock out 15m of focus first.',
    ),
    const SuggestionTemplate(
      id: 'soc_low_5',
      category: 'social',
      riskLevel: 'low',
      weekendOnly: true,
      template:
          'Weekend Social check: {spent} used so far. Step out for fresh air before opening group chats again.',
    ),
    const SuggestionTemplate(
      id: 'soc_low_6',
      category: 'social',
      riskLevel: 'low',
      weekendOnly: false,
      template:
          'On {dayName}s you average {baseline}. Staying under {budget} keeps your afternoon uncluttered.',
      requiresStreakOrBaseline: true,
    ),
    const SuggestionTemplate(
      id: 'soc_low_7',
      category: 'social',
      riskLevel: 'low',
      template:
          'Set a 10-minute intention before opening feeds — you have {remaining} left for intentional catch-ups.',
    ),
    const SuggestionTemplate(
      id: 'soc_low_8',
      category: 'social',
      riskLevel: 'low',
      timeSlots: {'night'},
      template:
          'Wind-down reminder: {remaining} left in Social tonight. Put the phone across the room before bed.',
    ),

    // ═══════════════════════════════════════════════════════════════
    // SOCIAL — MEDIUM RISK (8 variants)
    // ═══════════════════════════════════════════════════════════════
    const SuggestionTemplate(
      id: 'soc_med_1',
      category: 'social',
      riskLevel: 'medium',
      timeSlots: {'morning'},
      template:
          'Early Social surge ({spent}/{budget}). Protect your morning momentum with a 25m Deep Work sprint.',
      requiresUnfinishedProductive: true,
    ),
    const SuggestionTemplate(
      id: 'soc_med_2',
      category: 'social',
      riskLevel: 'medium',
      timeSlots: {'afternoon'},
      template:
          'Afternoon scroll alert: only {remaining} left in Social. Switch to {unfinishedTarget} for 20 minutes.',
      requiresUnfinishedProductive: true,
    ),
    const SuggestionTemplate(
      id: 'soc_med_3',
      category: 'social',
      riskLevel: 'medium',
      timeSlots: {'evening'},
      template:
          'Evening pace will hit {projected} vs your {budget} Social cap. Reply to urgent DMs and close feeds.',
    ),
    const SuggestionTemplate(
      id: 'soc_med_4',
      category: 'social',
      riskLevel: 'medium',
      requiresStreakOrBaseline: true,
      template:
          'You are pacing above your {dayName} baseline ({baseline}). A 5-min stretch resets the scroll loop.',
    ),
    const SuggestionTemplate(
      id: 'soc_med_5',
      category: 'social',
      riskLevel: 'medium',
      weekendOnly: true,
      template:
          'Weekend Social is climbing ({spent} used). Message a friend to meet offline instead of scrolling.',
    ),
    const SuggestionTemplate(
      id: 'soc_med_6',
      category: 'social',
      riskLevel: 'medium',
      weekendOnly: false,
      template:
          'You have {remaining} left in Social today. Turn on Do Not Disturb for the next 45 minutes.',
    ),
    const SuggestionTemplate(
      id: 'soc_med_7',
      category: 'social',
      riskLevel: 'medium',
      template:
          'Close infinite feeds now to save {remaining} for tonight. Projected end-of-day: {projected}.',
    ),
    const SuggestionTemplate(
      id: 'soc_med_8',
      category: 'social',
      riskLevel: 'medium',
      timeSlots: {'night'},
      template:
          'Late-night chats add up fast ({spent} used). Wrap up conversations in 5 minutes and rest.',
    ),

    // ═══════════════════════════════════════════════════════════════
    // SOCIAL — HIGH RISK (8 variants)
    // ═══════════════════════════════════════════════════════════════
    const SuggestionTemplate(
      id: 'soc_high_1',
      category: 'social',
      riskLevel: 'high',
      requiresUnfinishedProductive: true,
      template:
          'Social is projected {overshoot} over your {budget} cap. Redirect 25m into {unfinishedTarget} right now.',
    ),
    const SuggestionTemplate(
      id: 'soc_high_2',
      category: 'social',
      riskLevel: 'high',
      timeSlots: {'morning'},
      template:
          'High morning Social spend ({spent}). Put the phone face-down for 45m and reclaim your focus.',
    ),
    const SuggestionTemplate(
      id: 'soc_high_3',
      category: 'social',
      riskLevel: 'high',
      timeSlots: {'afternoon'},
      template:
          'Pace heads toward {projected} on Social. Swap the next {overshoot} for {equiv}.',
    ),
    const SuggestionTemplate(
      id: 'soc_high_4',
      category: 'social',
      riskLevel: 'high',
      timeSlots: {'evening'},
      template:
          'Evening Social spike ({spent} vs {budget}). Close chats now and take a screen-free walk.',
    ),
    const SuggestionTemplate(
      id: 'soc_high_5',
      category: 'social',
      riskLevel: 'high',
      requiresStreakOrBaseline: true,
      template:
          'Way above your {dayName} norm ({baseline}). Break the habit loop with a 15-min Focus Timer.',
    ),
    const SuggestionTemplate(
      id: 'soc_high_6',
      category: 'social',
      riskLevel: 'high',
      weekendOnly: true,
      template:
          'Heavy weekend scrolling ({spent} used). Lock Social for an hour and read or exercise instead.',
    ),
    const SuggestionTemplate(
      id: 'soc_high_7',
      category: 'social',
      riskLevel: 'high',
      timeSlots: {'night'},
      template:
          'Late-night Social overshoot ({overshoot} projected). Plug your phone in outside reach for sleep.',
    ),
    const SuggestionTemplate(
      id: 'soc_high_8',
      category: 'social',
      riskLevel: 'high',
      template:
          'You\'re on track for {projected} against {budget}. Pause feeds — you could do {equiv} instead.',
    ),

    // ═══════════════════════════════════════════════════════════════
    // ENTERTAINMENT — LOW RISK (8 variants)
    // ═══════════════════════════════════════════════════════════════
    const SuggestionTemplate(
      id: 'ent_low_1',
      category: 'entertainment',
      riskLevel: 'low',
      timeSlots: {'morning'},
      template:
          'Morning Entertainment at {spent} of {budget}. Save the remaining {remaining} for tonight\'s unwind.',
    ),
    const SuggestionTemplate(
      id: 'ent_low_2',
      category: 'entertainment',
      riskLevel: 'low',
      timeSlots: {'afternoon'},
      template:
          'Afternoon check: {remaining} left for videos/music. Finish one short clip, then return to {unfinishedTarget}.',
      requiresUnfinishedProductive: true,
    ),
    const SuggestionTemplate(
      id: 'ent_low_3',
      category: 'entertainment',
      riskLevel: 'low',
      timeSlots: {'evening'},
      template:
          'Enjoy your {remaining} of evening Entertainment — stop after this video ends rather than auto-playing.',
    ),
    const SuggestionTemplate(
      id: 'ent_low_4',
      category: 'entertainment',
      riskLevel: 'low',
      weekendOnly: true,
      template:
          'Relaxed {dayName}: {spent} spent out of {budget}. Turn off autoplay to keep your budget steady.',
    ),
    const SuggestionTemplate(
      id: 'ent_low_5',
      category: 'entertainment',
      riskLevel: 'low',
      requiresStreakOrBaseline: true,
      template:
          'Within {dayName} baseline ({baseline}). Pick a deliberate show instead of algorithmic feeds.',
    ),
    const SuggestionTemplate(
      id: 'ent_low_6',
      category: 'entertainment',
      riskLevel: 'low',
      weekendOnly: false,
      template:
          '{spent} used on Entertainment today. Audio-only podcasts let your eyes rest while keeping {remaining}.',
    ),
    const SuggestionTemplate(
      id: 'ent_low_7',
      category: 'entertainment',
      riskLevel: 'low',
      template:
          'Nice pacing: {remaining} still untouched in Entertainment. Keep Shorts/Reels off to preserve it.',
    ),
    const SuggestionTemplate(
      id: 'ent_low_8',
      category: 'entertainment',
      riskLevel: 'low',
      timeSlots: {'night'},
      template:
          'Night check: {remaining} remaining. Set a sleep timer so videos don\'t keep running past midnight.',
    ),

    // ═══════════════════════════════════════════════════════════════
    // ENTERTAINMENT — MEDIUM RISK (8 variants)
    // ═══════════════════════════════════════════════════════════════
    const SuggestionTemplate(
      id: 'ent_med_1',
      category: 'entertainment',
      riskLevel: 'medium',
      timeSlots: {'morning'},
      template:
          'Morning streaming is climbing ({spent}/{budget}). Switch to {unfinishedTarget} for 25 minutes.',
      requiresUnfinishedProductive: true,
    ),
    const SuggestionTemplate(
      id: 'ent_med_2',
      category: 'entertainment',
      riskLevel: 'medium',
      timeSlots: {'afternoon'},
      template:
          'Projected {projected} on Entertainment ({budget} limit). Finish this episode and step away.',
    ),
    const SuggestionTemplate(
      id: 'ent_med_3',
      category: 'entertainment',
      riskLevel: 'medium',
      timeSlots: {'evening'},
      template:
          'Only {remaining} left for Entertainment tonight. Queue one final video and disable Up Next.',
    ),
    const SuggestionTemplate(
      id: 'ent_med_4',
      category: 'entertainment',
      riskLevel: 'medium',
      requiresStreakOrBaseline: true,
      template:
          'Creeping past your {dayName} average ({baseline}). Swap 15m of clips for a brisk walk.',
    ),
    const SuggestionTemplate(
      id: 'ent_med_5',
      category: 'entertainment',
      riskLevel: 'medium',
      weekendOnly: true,
      template:
          'Weekend binge alert: {spent} used, {remaining} left. Take a 10-min hydration break now.',
    ),
    const SuggestionTemplate(
      id: 'ent_med_6',
      category: 'entertainment',
      riskLevel: 'medium',
      requiresUnfinishedProductive: true,
      template:
          'You\'ve got {unfinishedLearn} of Learning still open — trade the next video for a quick study sprint.',
    ),
    const SuggestionTemplate(
      id: 'ent_med_7',
      category: 'entertainment',
      riskLevel: 'medium',
      timeSlots: {'night'},
      template:
          'Just {remaining} left before midnight. Close the player after this clip to protect tomorrow\'s energy.',
    ),
    const SuggestionTemplate(
      id: 'ent_med_8',
      category: 'entertainment',
      riskLevel: 'medium',
      template:
          'Entertainment is nearing {budget} ({spent} spent). Switch to background music instead of video.',
    ),

    // ═══════════════════════════════════════════════════════════════
    // ENTERTAINMENT — HIGH RISK (8 variants)
    // ═══════════════════════════════════════════════════════════════
    const SuggestionTemplate(
      id: 'ent_high_1',
      category: 'entertainment',
      riskLevel: 'high',
      requiresUnfinishedProductive: true,
      template:
          'Entertainment is heading {overshoot} over budget. Close the player and start 25m of {unfinishedTarget}.',
    ),
    const SuggestionTemplate(
      id: 'ent_high_2',
      category: 'entertainment',
      riskLevel: 'high',
      timeSlots: {'morning'},
      template:
          'Morning video rabbit hole ({spent} used). Exit now — that {overshoot} buys {equiv}.',
    ),
    const SuggestionTemplate(
      id: 'ent_high_3',
      category: 'entertainment',
      riskLevel: 'high',
      timeSlots: {'afternoon'},
      template:
          'Projected {projected} vs {budget} Entertainment limit. Start a 15-min Focus Timer to break autoplay.',
    ),
    const SuggestionTemplate(
      id: 'ent_high_4',
      category: 'entertainment',
      riskLevel: 'high',
      timeSlots: {'evening'},
      template:
          'Evening Entertainment overshoot ({overshoot}). Swap screen time for a real-world reset: {equiv}.',
    ),
    const SuggestionTemplate(
      id: 'ent_high_5',
      category: 'entertainment',
      riskLevel: 'high',
      requiresStreakOrBaseline: true,
      template:
          'Way above your {dayName} norm ({baseline}). Exit Shorts/Reels immediately and reset your posture.',
    ),
    const SuggestionTemplate(
      id: 'ent_high_6',
      category: 'entertainment',
      riskLevel: 'high',
      weekendOnly: true,
      template:
          'Heavy {dayName} Entertainment ({spent}/{budget}). Put the phone down and do {equiv}.',
    ),
    const SuggestionTemplate(
      id: 'ent_high_7',
      category: 'entertainment',
      riskLevel: 'high',
      timeSlots: {'night'},
      template:
          'Late-night Entertainment spike ({projected} projected). Stop the stream now and protect your sleep.',
    ),
    const SuggestionTemplate(
      id: 'ent_high_8',
      category: 'entertainment',
      riskLevel: 'high',
      template:
          'Budget overdrawn by {overshoot} projected. Trade the next binge block for {equiv}.',
    ),

    // ═══════════════════════════════════════════════════════════════
    // DEEP WORK — LOW RISK (8 variants)
    // ═══════════════════════════════════════════════════════════════
    const SuggestionTemplate(
      id: 'dw_low_1',
      category: 'deep_work',
      riskLevel: 'low',
      timeSlots: {'morning'},
      template:
          'Strong morning Deep Work ({spent}/{budget}). Stay in flow — silence non-urgent pings.',
    ),
    const SuggestionTemplate(
      id: 'dw_low_2',
      category: 'deep_work',
      riskLevel: 'low',
      timeSlots: {'afternoon'},
      template:
          'Steady afternoon progress: {spent} logged, {remaining} left to hit your Deep Work target.',
    ),
    const SuggestionTemplate(
      id: 'dw_low_3',
      category: 'deep_work',
      riskLevel: 'low',
      timeSlots: {'evening'},
      template:
          'Solid {dayName} Deep Work ({spent}). Take a 5-min stretch before tackling the remaining {remaining}.',
    ),
    const SuggestionTemplate(
      id: 'dw_low_4',
      category: 'deep_work',
      riskLevel: 'low',
      requiresStreakOrBaseline: true,
      template:
          'On track against your {dayName} baseline ({baseline}). One more 25m focus block locks in consistency.',
    ),
    const SuggestionTemplate(
      id: 'dw_low_5',
      category: 'deep_work',
      riskLevel: 'low',
      weekendOnly: true,
      template:
          'Weekend Deep Work ({spent} logged): keep sessions short and wrap up early to recharge.',
    ),
    const SuggestionTemplate(
      id: 'dw_low_6',
      category: 'deep_work',
      riskLevel: 'low',
      template:
          'Protect your next {remaining} of Deep Work by closing background tabs and keeping one task active.',
    ),
    const SuggestionTemplate(
      id: 'dw_low_7',
      category: 'deep_work',
      riskLevel: 'low',
      requiresUnfinishedProductive: true,
      template:
          '{spent} of Deep Work done! Pair the remaining {remaining} with {unfinishedLearn} of Learning later.',
    ),
    const SuggestionTemplate(
      id: 'dw_low_8',
      category: 'deep_work',
      riskLevel: 'low',
      timeSlots: {'night'},
      template:
          'Late Deep Work ({spent} logged): jot down tomorrow\'s first step so you can stop cleanly.',
    ),

    // ═══════════════════════════════════════════════════════════════
    // DEEP WORK — MEDIUM RISK (8 variants)
    // ═══════════════════════════════════════════════════════════════
    const SuggestionTemplate(
      id: 'dw_med_1',
      category: 'deep_work',
      riskLevel: 'medium',
      timeSlots: {'morning'},
      template:
          'Big morning push ({spent} logged, pacing {projected}). Hydrate and take a 5-min eyes-off-screen break.',
    ),
    const SuggestionTemplate(
      id: 'dw_med_2',
      category: 'deep_work',
      riskLevel: 'medium',
      timeSlots: {'afternoon'},
      template:
          'You\'re nearing your {budget} Deep Work target ({spent} done). Stand up and stretch for 3 minutes.',
    ),
    const SuggestionTemplate(
      id: 'dw_med_3',
      category: 'deep_work',
      riskLevel: 'medium',
      timeSlots: {'evening'},
      template:
          'Evening Deep Work pace is {projected} vs {budget}. Wrap your current milestone and avoid burnout.',
    ),
    const SuggestionTemplate(
      id: 'dw_med_4',
      category: 'deep_work',
      riskLevel: 'medium',
      requiresStreakOrBaseline: true,
      template:
          'Pushing past your usual {dayName} output ({baseline}). Schedule a proper break after this Pomodoro.',
    ),
    const SuggestionTemplate(
      id: 'dw_med_5',
      category: 'deep_work',
      riskLevel: 'medium',
      weekendOnly: true,
      template:
          'Heavy weekend focus ({spent} logged). Make sure you leave room for offline rest today.',
    ),
    const SuggestionTemplate(
      id: 'dw_med_6',
      category: 'deep_work',
      riskLevel: 'medium',
      template:
          'Great momentum ({spent}/{budget}). Use the Pomodoro rhythm: 25m focus, 5m away from screens.',
    ),
    const SuggestionTemplate(
      id: 'dw_med_7',
      category: 'deep_work',
      riskLevel: 'medium',
      timeSlots: {'night'},
      template:
          'Working late ({spent} logged): finish the current sub-task and avoid starting a fresh marathon.',
    ),
    const SuggestionTemplate(
      id: 'dw_med_8',
      category: 'deep_work',
      riskLevel: 'medium',
      template:
          'You have {remaining} left in your Deep Work allocation. Prioritize the highest-leverage task now.',
    ),

    // ═══════════════════════════════════════════════════════════════
    // DEEP WORK — HIGH RISK (8 variants)
    // ═══════════════════════════════════════════════════════════════
    const SuggestionTemplate(
      id: 'dw_high_1',
      category: 'deep_work',
      riskLevel: 'high',
      timeSlots: {'morning'},
      template:
          'Intense morning Deep Work ({spent}, pacing {projected}). Pause 10m for water and movement to sustain quality.',
    ),
    const SuggestionTemplate(
      id: 'dw_high_2',
      category: 'deep_work',
      riskLevel: 'high',
      timeSlots: {'afternoon'},
      template:
          'Projected {overshoot} above your {budget} Deep Work plan. Take a genuine lunch/walk break to prevent fatigue.',
    ),
    const SuggestionTemplate(
      id: 'dw_high_3',
      category: 'deep_work',
      riskLevel: 'high',
      timeSlots: {'evening'},
      template:
          'Deep Work is running hot ({spent}/{budget}). Write a stopping note for tomorrow and wind down.',
    ),
    const SuggestionTemplate(
      id: 'dw_high_4',
      category: 'deep_work',
      riskLevel: 'high',
      timeSlots: {'night'},
      template:
          'Late-night overwork ({projected} projected). Rest restores sharper output tomorrow — close the laptop soon.',
    ),
    const SuggestionTemplate(
      id: 'dw_high_5',
      category: 'deep_work',
      riskLevel: 'high',
      requiresStreakOrBaseline: true,
      template:
          'Far above your {dayName} baseline ({baseline}). Protect your energy with a 15-min non-screen break.',
    ),
    const SuggestionTemplate(
      id: 'dw_high_6',
      category: 'deep_work',
      riskLevel: 'high',
      weekendOnly: true,
      template:
          'High weekend work pace ({spent} logged). Step away from work apps and recharge for Monday.',
    ),
    const SuggestionTemplate(
      id: 'dw_high_7',
      category: 'deep_work',
      riskLevel: 'high',
      template:
          'Impressive focus ({spent} logged), but pacing {projected}. Blink, hydrate, and relax your shoulders.',
    ),
    const SuggestionTemplate(
      id: 'dw_high_8',
      category: 'deep_work',
      riskLevel: 'high',
      template:
          'Over-allocating past {budget} by {overshoot} projected. Save deep cognitive tasks for fresh morning hours.',
    ),

    // ═══════════════════════════════════════════════════════════════
    // LEARNING — LOW RISK (8 variants)
    // ═══════════════════════════════════════════════════════════════
    const SuggestionTemplate(
      id: 'lrn_low_1',
      category: 'learning',
      riskLevel: 'low',
      timeSlots: {'morning'},
      template:
          'Morning study session ({spent}/{budget}). Summarize 3 key takeaways while they are fresh.',
    ),
    const SuggestionTemplate(
      id: 'lrn_low_2',
      category: 'learning',
      riskLevel: 'low',
      timeSlots: {'afternoon'},
      template:
          'Afternoon Learning: {spent} done, {remaining} remaining. Try active recall instead of passive re-watching.',
    ),
    const SuggestionTemplate(
      id: 'lrn_low_3',
      category: 'learning',
      riskLevel: 'low',
      timeSlots: {'evening'},
      template:
          'Evening study check: {remaining} left to reach your {budget} goal. One 25m Timer block finishes strong.',
    ),
    const SuggestionTemplate(
      id: 'lrn_low_4',
      category: 'learning',
      riskLevel: 'low',
      requiresStreakOrBaseline: true,
      template:
          'Matching your {dayName} pace ({baseline}). Consistent daily blocks beat weekend cramming.',
    ),
    const SuggestionTemplate(
      id: 'lrn_low_5',
      category: 'learning',
      riskLevel: 'low',
      weekendOnly: true,
      template:
          'Weekend study ({spent} logged): pair reading or lectures with 10m of hands-on practice.',
    ),
    const SuggestionTemplate(
      id: 'lrn_low_6',
      category: 'learning',
      riskLevel: 'low',
      template:
          'Great steady learning ({spent}/{budget}). Pause briefly between lectures so memory consolidates.',
    ),
    const SuggestionTemplate(
      id: 'lrn_low_7',
      category: 'learning',
      riskLevel: 'low',
      timeSlots: {'night'},
      template:
          'Night review ({spent} logged): flashcards or light notes stick better than heavy new material.',
    ),
    const SuggestionTemplate(
      id: 'lrn_low_8',
      category: 'learning',
      riskLevel: 'low',
      template:
          'You have {remaining} left in Learning today — pick one focused chapter rather than skimming.',
    ),

    // ═══════════════════════════════════════════════════════════════
    // LEARNING — MEDIUM RISK (8 variants)
    // ═══════════════════════════════════════════════════════════════
    const SuggestionTemplate(
      id: 'lrn_med_1',
      category: 'learning',
      riskLevel: 'medium',
      timeSlots: {'morning'},
      template:
          'Big morning study volume ({spent} logged). Take a 5-min walk so your brain encodes what you read.',
    ),
    const SuggestionTemplate(
      id: 'lrn_med_2',
      category: 'learning',
      riskLevel: 'medium',
      timeSlots: {'afternoon'},
      template:
          'Close to your {budget} Learning goal ({spent} done). Switch to practice problems for the last {remaining}.',
    ),
    const SuggestionTemplate(
      id: 'lrn_med_3',
      category: 'learning',
      riskLevel: 'medium',
      timeSlots: {'evening'},
      template:
          'On pace for {projected} of Learning today. Consolidate notes after this module instead of cramming.',
    ),
    const SuggestionTemplate(
      id: 'lrn_med_4',
      category: 'learning',
      riskLevel: 'medium',
      requiresStreakOrBaseline: true,
      template:
          'Ahead of your {dayName} baseline ({baseline}). Give yourself a quick break to retain more.',
    ),
    const SuggestionTemplate(
      id: 'lrn_med_5',
      category: 'learning',
      riskLevel: 'medium',
      weekendOnly: true,
      template:
          'Solid weekend study ({spent}/{budget}). Test yourself on what you just learned before opening another video.',
    ),
    const SuggestionTemplate(
      id: 'lrn_med_6',
      category: 'learning',
      riskLevel: 'medium',
      template:
          'Strong momentum ({spent} logged)! Space out remaining {remaining} with short screen-free pauses.',
    ),
    const SuggestionTemplate(
      id: 'lrn_med_7',
      category: 'learning',
      riskLevel: 'medium',
      timeSlots: {'night'},
      template:
          'Studying into the night ({spent} logged): wrap up soon — sleep is when long-term memory locks in.',
    ),
    const SuggestionTemplate(
      id: 'lrn_med_8',
      category: 'learning',
      riskLevel: 'medium',
      template:
          'Projected {projected} against {budget}. Make sure you\'re practicing, not just watching passively.',
    ),

    // ═══════════════════════════════════════════════════════════════
    // LEARNING — HIGH RISK (8 variants)
    // ═══════════════════════════════════════════════════════════════
    const SuggestionTemplate(
      id: 'lrn_high_1',
      category: 'learning',
      riskLevel: 'high',
      timeSlots: {'morning'},
      template:
          'High morning study load ({spent}, pacing {projected}). Step away 10m to prevent cognitive overload.',
    ),
    const SuggestionTemplate(
      id: 'lrn_high_2',
      category: 'learning',
      riskLevel: 'high',
      timeSlots: {'afternoon'},
      template:
          'Pacing {overshoot} above your {budget} study target. Take a real break — retention drops without rest.',
    ),
    const SuggestionTemplate(
      id: 'lrn_high_3',
      category: 'learning',
      riskLevel: 'high',
      timeSlots: {'evening'},
      template:
          'Marathon study day ({spent} done). Write a 3-bullet summary and stop before diminishing returns.',
    ),
    const SuggestionTemplate(
      id: 'lrn_high_4',
      category: 'learning',
      riskLevel: 'high',
      timeSlots: {'night'},
      template:
          'Late-night cramming ({projected} projected). Sleep consolidates far more than another late hour.',
    ),
    const SuggestionTemplate(
      id: 'lrn_high_5',
      category: 'learning',
      riskLevel: 'high',
      requiresStreakOrBaseline: true,
      template:
          'Much higher than your {dayName} norm ({baseline}). Rest your eyes for 15 minutes.',
    ),
    const SuggestionTemplate(
      id: 'lrn_high_6',
      category: 'learning',
      riskLevel: 'high',
      weekendOnly: true,
      template:
          'Heavy weekend study ({spent} logged). Balance the rest of today with offline movement.',
    ),
    const SuggestionTemplate(
      id: 'lrn_high_7',
      category: 'learning',
      riskLevel: 'high',
      template:
          'Great dedication ({spent} logged), pacing {projected}. Switch from passive lectures to sleep/rest soon.',
    ),
    const SuggestionTemplate(
      id: 'lrn_high_8',
      category: 'learning',
      riskLevel: 'high',
      template:
          'Already at {spent} vs {budget}. Let your mind absorb today\'s material with a screen break.',
    ),

    // ═══════════════════════════════════════════════════════════════
    // UTILITY — LOW RISK (8 variants)
    // ═══════════════════════════════════════════════════════════════
    const SuggestionTemplate(
      id: 'utl_low_1',
      category: 'utility',
      riskLevel: 'low',
      timeSlots: {'morning'},
      template:
          'Morning admin ({spent}/{budget}): clear inbox quickly so you can shift into deeper work.',
    ),
    const SuggestionTemplate(
      id: 'utl_low_2',
      category: 'utility',
      riskLevel: 'low',
      timeSlots: {'afternoon'},
      template:
          '{remaining} left in Utility today. Batch errands, mail, and banking into one short window.',
    ),
    const SuggestionTemplate(
      id: 'utl_low_3',
      category: 'utility',
      riskLevel: 'low',
      timeSlots: {'evening'},
      template:
          'Evening Utility check: {spent} used. Wrap up routine chores and keep your evening free.',
    ),
    const SuggestionTemplate(
      id: 'utl_low_4',
      category: 'utility',
      riskLevel: 'low',
      requiresStreakOrBaseline: true,
      template:
          'Steady against your {dayName} baseline ({baseline}). Keep browser tabs minimal to avoid drift.',
    ),
    const SuggestionTemplate(
      id: 'utl_low_5',
      category: 'utility',
      riskLevel: 'low',
      weekendOnly: true,
      template:
          'Weekend admin ({spent} spent): finish quick tasks in one sitting rather than checking all day.',
    ),
    const SuggestionTemplate(
      id: 'utl_low_6',
      category: 'utility',
      riskLevel: 'low',
      requiresUnfinishedProductive: true,
      template:
          'You have {remaining} left in Utility and {unfinishedTarget} waiting — transition once this errand finishes.',
    ),
    const SuggestionTemplate(
      id: 'utl_low_7',
      category: 'utility',
      riskLevel: 'low',
      template:
          'Utility spending is healthy ({spent}/{budget}). Close stray shopping or browser tabs.',
    ),
    const SuggestionTemplate(
      id: 'utl_low_8',
      category: 'utility',
      riskLevel: 'low',
      timeSlots: {'night'},
      template:
          'Night admin check: {remaining} left. Defer non-urgent emails until tomorrow\'s batch slot.',
    ),

    // ═══════════════════════════════════════════════════════════════
    // UTILITY — MEDIUM RISK (8 variants)
    // ═══════════════════════════════════════════════════════════════
    const SuggestionTemplate(
      id: 'utl_med_1',
      category: 'utility',
      riskLevel: 'medium',
      timeSlots: {'morning'},
      template:
          'Inbox/browser errands are eating morning hours ({spent}/{budget}). Batch remaining emails after noon.',
    ),
    const SuggestionTemplate(
      id: 'utl_med_2',
      category: 'utility',
      riskLevel: 'medium',
      timeSlots: {'afternoon'},
      template:
          'Utility pace is {projected} vs {budget}. Close open shopping/search tabs and refocus.',
    ),
    const SuggestionTemplate(
      id: 'utl_med_3',
      category: 'utility',
      riskLevel: 'medium',
      timeSlots: {'evening'},
      template:
          'Only {remaining} left in Utility tonight. Finish this errand and move away from chores.',
    ),
    const SuggestionTemplate(
      id: 'utl_med_4',
      category: 'utility',
      riskLevel: 'medium',
      requiresStreakOrBaseline: true,
      template:
          'Slightly above your {dayName} average ({baseline}). Avoid micro-checking mail every few minutes.',
    ),
    const SuggestionTemplate(
      id: 'utl_med_5',
      category: 'utility',
      riskLevel: 'medium',
      weekendOnly: true,
      template:
          'Weekend chores in apps reached {spent}. Wrap up and enjoy offline time.',
    ),
    const SuggestionTemplate(
      id: 'utl_med_6',
      category: 'utility',
      riskLevel: 'medium',
      requiresUnfinishedProductive: true,
      template:
          'Utility is nearly full ({spent}/{budget}). Pivot to {unfinishedTarget} before browser tabs multiply.',
    ),
    const SuggestionTemplate(
      id: 'utl_med_7',
      category: 'utility',
      riskLevel: 'medium',
      template:
          'Just {remaining} left in Utility. Mute email badges for the next hour.',
    ),
    const SuggestionTemplate(
      id: 'utl_med_8',
      category: 'utility',
      riskLevel: 'medium',
      timeSlots: {'night'},
      template:
          'Late Utility browsing ({spent} spent): bookmark it for tomorrow and rest.',
    ),

    // ═══════════════════════════════════════════════════════════════
    // UTILITY — HIGH RISK (8 variants)
    // ═══════════════════════════════════════════════════════════════
    const SuggestionTemplate(
      id: 'utl_high_1',
      category: 'utility',
      riskLevel: 'high',
      timeSlots: {'morning'},
      template:
          'Utility errands are projected {overshoot} over budget. Stop inbox-surfing and block 25m for real work.',
    ),
    const SuggestionTemplate(
      id: 'utl_high_2',
      category: 'utility',
      riskLevel: 'high',
      timeSlots: {'afternoon'},
      template:
          'Pacing {projected} in Utility vs {budget} budget. Close browser tabs and take a 5-min screen break.',
    ),
    const SuggestionTemplate(
      id: 'utl_high_3',
      category: 'utility',
      riskLevel: 'high',
      timeSlots: {'evening'},
      template:
          'Utility time jumped ({spent} spent). Batch tomorrow\'s mail and shopping into one 15-min slot.',
    ),
    const SuggestionTemplate(
      id: 'utl_high_4',
      category: 'utility',
      riskLevel: 'high',
      requiresStreakOrBaseline: true,
      template:
          'Way above your {dayName} baseline ({baseline}). Step away from settings/mail/shopping apps.',
    ),
    const SuggestionTemplate(
      id: 'utl_high_5',
      category: 'utility',
      riskLevel: 'high',
      requiresUnfinishedProductive: true,
      template:
          'Utility overshoot ({overshoot} projected) is crowding out {unfinishedTarget}. Close tabs and start a timer.',
    ),
    const SuggestionTemplate(
      id: 'utl_high_6',
      category: 'utility',
      riskLevel: 'high',
      weekendOnly: true,
      template:
          'Heavy weekend Utility usage ({spent}/{budget}). Put errands on hold until Monday.',
    ),
    const SuggestionTemplate(
      id: 'utl_high_7',
      category: 'utility',
      riskLevel: 'high',
      timeSlots: {'night'},
      template:
          'Late-night Utility drift ({spent} logged). Close open tabs and wind down for sleep.',
    ),
    const SuggestionTemplate(
      id: 'utl_high_8',
      category: 'utility',
      riskLevel: 'high',
      template:
          'Projected {projected} against {budget} in Utility. Take a quick eye break — {equiv} works wonders.',
    ),
  ];
}
