import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';

/// Pure-Dart validation and persistence rules for daily attention budgets.
///
/// Implements:
/// - #3 Explicit `draft` vs `committed` budgets with single `committedForDate`
///   (`YYYY-MM-DD`, local calendar) per user UID.
/// - #3 Tomorrow pre-commit & automatic midnight rollover.
/// - #4 10h (600m) limits for `deep_work` & `learning`, 4h (240m) for others.
/// - #4 24h (1,440m) total-allocation validation.
class BudgetRulesService {
  const BudgetRulesService._();

  // ── Category limits ────────────────────────────────────────────────────────

  static const int minCategoryMinutes = 0;
  static const int maxProductiveMinutes = 600; // 10 hours
  static const int maxStandardMinutes = 240; // 4 hours
  static const int maxDailyTotalMinutes = 1440; // 24 hours

  static const Set<String> productiveCategories = {'deep_work', 'learning'};

  /// Single source of truth for limit-type categories subject to Budget Overdrawn
  /// enforcement (`deep_work` and `learning` are goal-type and never blocked).
  /// `social` & `entertainment` enforce for any budget >= 0 (0m immediately).
  /// `utility` enforces only when the user set a positive budget (> 0m).
  static const Set<String> overdrawnEnforcedCategories = {
    'social',
    'entertainment',
    'utility',
  };

  /// Whether [categoryId] is a limit-type category covered by Overdrawn enforcement
  /// under the given [budgetMinutes].
  static bool isOverdrawnEnforcedCategory(
    String categoryId,
    int budgetMinutes,
  ) {
    if (!overdrawnEnforcedCategories.contains(categoryId)) return false;
    if (categoryId == 'utility') return budgetMinutes > 0;
    return budgetMinutes >= 0;
  }

  /// True when [categoryId] is enforced and [spentMinutes] >= [budgetMinutes].
  static bool isCategoryOverdrawn({
    required String categoryId,
    required int spentMinutes,
    required int budgetMinutes,
  }) {
    if (!isOverdrawnEnforcedCategory(categoryId, budgetMinutes)) return false;
    return spentMinutes >= budgetMinutes;
  }

  /// Effective budgets for today: uses committed allocations when today is
  /// committed, otherwise current draft allocations.
  static Map<String, int> effectiveAllocations(BudgetSnapshot snapshot) =>
      snapshot.isLockedToday
          ? snapshot.committedAllocations
          : snapshot.draftAllocations;

  static const Map<String, int> defaultAllocations = {
    'deep_work': 120,
    'social': 60,
    'learning': 90,
    'entertainment': 45,
    'utility': 45,
  };

  static const Map<String, String> categoryNames = {
    'deep_work': 'Deep Work',
    'social': 'Social',
    'learning': 'Learning',
    'entertainment': 'Entertainment',
    'utility': 'Utility',
  };

  // ── Base SharedPreferences keys (scoped per UID when non-null) ─────────────

  static const String kAllocations = 'budget_allocations_v1';
  static const String kWeekendMode = 'budget_weekend_mode';
  static const String kCommittedDate = 'budget_committed_date';
  static const String kCommittedAllocations = 'budget_committed_allocations_v1';
  static const String kCommittedWeekendMode = 'budget_committed_weekend_mode';

  static const String kTomorrowDate = 'budget_tomorrow_date';
  static const String kTomorrowAllocations = 'budget_tomorrow_allocations_v1';
  static const String kTomorrowWeekendMode = 'budget_tomorrow_weekend_mode';
  static const String kTomorrowCommitted = 'budget_tomorrow_committed';
  static const String kActiveBudgetUid = 'active_budget_uid';

  static final RegExp _strictDatePattern = RegExp(r'^\d{4}-\d{2}-\d{2}$');

  static String scopedKey(String base, String? uid) =>
      (uid == null || uid.isEmpty) ? base : '${base}_$uid';

  // ── Pure helpers ───────────────────────────────────────────────────────────

  /// Maximum allowed slider/budget minutes for [categoryId].
  static int maxMinutesForCategory(String categoryId) =>
      productiveCategories.contains(categoryId)
          ? maxProductiveMinutes
          : maxStandardMinutes;

  /// Number of 5-minute steps on the slider for [categoryId].
  static int sliderDivisionsForCategory(String categoryId) =>
      (maxMinutesForCategory(categoryId) - minCategoryMinutes) ~/ 5;

  /// Clamp [minutes] to the valid range for [categoryId].
  static int clampMinutes(String categoryId, int minutes) =>
      minutes.clamp(minCategoryMinutes, maxMinutesForCategory(categoryId));

  /// Local calendar date key (`YYYY-MM-DD`).
  static String dateKey(DateTime dt) {
    final local = dt.isUtc ? dt.toLocal() : dt;
    final y = local.year.toString().padLeft(4, '0');
    final m = local.month.toString().padLeft(2, '0');
    final d = local.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  /// Tomorrow's local calendar date key relative to [now].
  static String tomorrowDateKey(DateTime now) {
    final local = now.isUtc ? now.toLocal() : now;
    final nextDay = DateTime(local.year, local.month, local.day).add(
      const Duration(days: 1),
    );
    return dateKey(nextDay);
  }

  /// Whether [committedForDate] equals today's local `YYYY-MM-DD` date.
  ///
  /// Returns `false` for `null`, empty, malformed, corrupt, or non-today dates.
  static bool isLockedForDate(String? committedForDate, DateTime now) {
    if (committedForDate == null) return false;
    final trimmed = committedForDate.trim();
    if (!_strictDatePattern.hasMatch(trimmed)) return false;
    return trimmed == dateKey(now);
  }

  /// Clamp and normalize any raw allocation map against category bounds.
  static Map<String, int> sanitizeAllocations(Map<String, dynamic> raw) {
    final result = <String, int>{};
    for (final entry in defaultAllocations.entries) {
      final val = raw[entry.key];
      final parsed = val is num ? val.round() : entry.value;
      result[entry.key] = clampMinutes(entry.key, parsed);
    }
    return result;
  }

  /// Validate category limits and the 24h (1,440 min) total budget cap.
  static BudgetValidationResult validateAllocations(
    Map<String, int> allocations,
  ) {
    for (final catId in defaultAllocations.keys) {
      final value = allocations[catId] ?? 0;
      final maxForCat = maxMinutesForCategory(catId);
      if (value < minCategoryMinutes || value > maxForCat) {
        final name = categoryNames[catId] ?? catId;
        final maxHours = maxForCat ~/ 60;
        return BudgetValidationResult(
          isValid: false,
          totalMinutes: allocations.values.fold(0, (s, v) => s + v),
          overByMinutes: 0,
          errorMessage:
              '$name must be between ${minCategoryMinutes}m and ${maxHours}h (${maxForCat}m).',
        );
      }
    }

    final total = allocations.values.fold<int>(0, (s, v) => s + v);
    if (total > maxDailyTotalMinutes) {
      final overBy = total - maxDailyTotalMinutes;
      return BudgetValidationResult(
        isValid: false,
        totalMinutes: total,
        overByMinutes: overBy,
        errorMessage:
            'Total budget (${total}m) exceeds 24h (1,440m) by ${overBy}m. Reduce sliders to commit.',
      );
    }

    return BudgetValidationResult(
      isValid: true,
      totalMinutes: total,
      overByMinutes: 0,
    );
  }

  // ── SharedPreferences state management ─────────────────────────────────────

  /// Save today's uncommitted draft allocations & weekend mode (never locks).
  static Future<void> saveDraft(
    SharedPreferences prefs, {
    required Map<String, int> allocations,
    bool? weekendMode,
    String? uid,
  }) async {
    final sanitized = sanitizeAllocations(allocations);
    await prefs.setString(scopedKey(kAllocations, uid), jsonEncode(sanitized));
    if (weekendMode != null) {
      await prefs.setBool(scopedKey(kWeekendMode, uid), weekendMode);
    }
  }

  /// Apply any pre-committed tomorrow budget whose target date has arrived.
  static Future<void> rolloverIfDue(
    SharedPreferences prefs, {
    DateTime? now,
    String? uid,
  }) async {
    final current = (now ?? DateTime.now()).toLocal();
    final today = dateKey(current);
    final tomorrowCommitted =
        prefs.getBool(scopedKey(kTomorrowCommitted, uid)) ?? false;
    final tomorrowDate = prefs.getString(scopedKey(kTomorrowDate, uid))?.trim();

    if (!tomorrowCommitted ||
        tomorrowDate == null ||
        !_strictDatePattern.hasMatch(tomorrowDate)) {
      return;
    }

    // Target date not yet reached.
    if (tomorrowDate.compareTo(today) > 0) {
      return;
    }

    final rawTomorrow = prefs.getString(scopedKey(kTomorrowAllocations, uid));
    if (rawTomorrow != null) {
      final decoded = _decodeMap(rawTomorrow);
      if (decoded != null) {
        final sanitized = sanitizeAllocations(decoded);
        final validation = validateAllocations(sanitized);
        if (validation.isValid) {
          final encoded = jsonEncode(sanitized);
          final weekend =
              prefs.getBool(scopedKey(kTomorrowWeekendMode, uid)) ?? false;
          await prefs.setString(
            scopedKey(kCommittedAllocations, uid),
            encoded,
          );
          await prefs.setBool(scopedKey(kCommittedWeekendMode, uid), weekend);
          await prefs.setString(scopedKey(kAllocations, uid), encoded);
          await prefs.setBool(scopedKey(kWeekendMode, uid), weekend);

          // Mirror active user's committed budget for native Kotlin services.
          await prefs.setString(kCommittedAllocations, encoded);
          await prefs.setBool(kCommittedWeekendMode, weekend);

          if (tomorrowDate == today) {
            await prefs.setString(scopedKey(kCommittedDate, uid), today);
          }
        }
      }
    }

    // Clear pending tomorrow commit once applied.
    await prefs.remove(scopedKey(kTomorrowDate, uid));
    await prefs.remove(scopedKey(kTomorrowAllocations, uid));
    await prefs.remove(scopedKey(kTomorrowWeekendMode, uid));
    await prefs.setBool(scopedKey(kTomorrowCommitted, uid), false);
  }

  /// Load full budget snapshot synchronously from [prefs].
  static BudgetSnapshot resolveSnapshotSync(
    SharedPreferences prefs, {
    DateTime? now,
    String? uid,
  }) {
    final current = (now ?? DateTime.now()).toLocal();
    final today = dateKey(current);

    final tomorrowCommitted =
        prefs.getBool(scopedKey(kTomorrowCommitted, uid)) ?? false;
    final tomorrowDate = prefs.getString(scopedKey(kTomorrowDate, uid))?.trim();
    final dueRollover = tomorrowCommitted &&
        tomorrowDate != null &&
        _strictDatePattern.hasMatch(tomorrowDate) &&
        tomorrowDate.compareTo(today) <= 0;

    if (dueRollover) {
      final rawTomorrow = prefs.getString(scopedKey(kTomorrowAllocations, uid));
      final decoded = rawTomorrow != null ? _decodeMap(rawTomorrow) : null;
      if (decoded != null) {
        final sanitized = sanitizeAllocations(decoded);
        if (validateAllocations(sanitized).isValid) {
          final weekend =
              prefs.getBool(scopedKey(kTomorrowWeekendMode, uid)) ?? false;
          final rawCommittedDate =
              prefs.getString(scopedKey(kCommittedDate, uid));
          final locked = tomorrowDate == today ||
              isLockedForDate(rawCommittedDate, current);
          return BudgetSnapshot(
            isLoading: false,
            allocations: sanitized,
            draftAllocations: Map<String, int>.from(sanitized),
            committedAllocations: Map<String, int>.from(sanitized),
            weekendMode: weekend,
            committedWeekendMode: weekend,
            isLockedToday: locked,
            committedDate: tomorrowDate == today ? today : rawCommittedDate,
            tomorrowAllocations: Map<String, int>.from(sanitized),
            tomorrowWeekendMode: weekend,
            isTomorrowCommitted: false,
            tomorrowTargetDate: tomorrowDateKey(current),
          );
        }
      }
    }

    final rawCommittedDate = prefs.getString(scopedKey(kCommittedDate, uid));
    final committedDate =
        (rawCommittedDate != null &&
                _strictDatePattern.hasMatch(rawCommittedDate.trim()))
            ? rawCommittedDate.trim()
            : null;
    final locked = isLockedForDate(committedDate, current);

    final draftMap = _readAllocations(
      prefs,
      key: scopedKey(kAllocations, uid),
      fallback: Map<String, int>.from(defaultAllocations),
    );
    final committedMap = _readAllocations(
      prefs,
      key: scopedKey(kCommittedAllocations, uid),
      fallback: Map<String, int>.from(defaultAllocations),
    );
    final activeMap = locked
        ? Map<String, int>.from(committedMap)
        : Map<String, int>.from(draftMap);

    final draftWeekend = prefs.getBool(scopedKey(kWeekendMode, uid)) ?? false;
    final committedWeekend =
        prefs.getBool(scopedKey(kCommittedWeekendMode, uid)) ?? draftWeekend;
    final weekendMode = locked ? committedWeekend : draftWeekend;

    final tomorrowRaw = prefs.getString(scopedKey(kTomorrowAllocations, uid));
    final tomorrowDecoded =
        tomorrowRaw != null ? _decodeMap(tomorrowRaw) : null;
    final tomorrowMap = tomorrowDecoded != null
        ? sanitizeAllocations(tomorrowDecoded)
        : Map<String, int>.from(activeMap);
    final tomorrowWeekend =
        prefs.getBool(scopedKey(kTomorrowWeekendMode, uid)) ?? weekendMode;
    final isTomorrowForNextDay =
        tomorrowCommitted && tomorrowDate == tomorrowDateKey(current);

    return BudgetSnapshot(
      isLoading: false,
      allocations: activeMap,
      draftAllocations: draftMap,
      committedAllocations: committedMap,
      weekendMode: weekendMode,
      committedWeekendMode: committedWeekend,
      isLockedToday: locked,
      committedDate: committedDate,
      tomorrowAllocations: tomorrowMap,
      tomorrowWeekendMode: tomorrowWeekend,
      isTomorrowCommitted: isTomorrowForNextDay,
      tomorrowTargetDate: tomorrowDateKey(current),
    );
  }

  /// Load full budget snapshot (today committed/draft + lock + tomorrow state).
  static Future<BudgetSnapshot> loadSnapshot(
    SharedPreferences prefs, {
    DateTime? now,
    String? uid,
  }) async {
    final current = (now ?? DateTime.now()).toLocal();
    await rolloverIfDue(prefs, now: current, uid: uid);
    return resolveSnapshotSync(prefs, now: current, uid: uid);
  }

  /// Commit today's budget and lock it until local midnight.
  static Future<void> commitToday(
    SharedPreferences prefs, {
    required Map<String, int> allocations,
    required bool weekendMode,
    DateTime? now,
    String? uid,
  }) async {
    final current = (now ?? DateTime.now()).toLocal();
    final today = dateKey(current);
    if (isLockedForDate(prefs.getString(scopedKey(kCommittedDate, uid)), current)) {
      throw StateError('Budget is already locked for $today.');
    }

    final sanitized = sanitizeAllocations(allocations);
    final validation = validateAllocations(sanitized);
    if (!validation.isValid) {
      throw ArgumentError(validation.errorMessage ?? 'Invalid budget.');
    }

    final encoded = jsonEncode(sanitized);
    await prefs.setString(scopedKey(kCommittedAllocations, uid), encoded);
    await prefs.setBool(scopedKey(kCommittedWeekendMode, uid), weekendMode);
    await prefs.setString(scopedKey(kCommittedDate, uid), today);
    await prefs.setString(scopedKey(kAllocations, uid), encoded);
    await prefs.setBool(scopedKey(kWeekendMode, uid), weekendMode);

    // Mirror active user's committed budget for native Kotlin services.
    await prefs.setString(kCommittedAllocations, encoded);
    await prefs.setBool(kCommittedWeekendMode, weekendMode);
  }

  /// Pre-commit tomorrow's budget (can be updated while today is locked).
  static Future<void> commitTomorrow(
    SharedPreferences prefs, {
    required Map<String, int> allocations,
    required bool weekendMode,
    DateTime? now,
    String? uid,
  }) async {
    final current = (now ?? DateTime.now()).toLocal();
    final sanitized = sanitizeAllocations(allocations);
    final validation = validateAllocations(sanitized);
    if (!validation.isValid) {
      throw ArgumentError(validation.errorMessage ?? 'Invalid budget.');
    }

    final encoded = jsonEncode(sanitized);
    await prefs.setString(scopedKey(kTomorrowAllocations, uid), encoded);
    await prefs.setBool(scopedKey(kTomorrowWeekendMode, uid), weekendMode);
    await prefs.setString(
      scopedKey(kTomorrowDate, uid),
      tomorrowDateKey(current),
    );
    await prefs.setBool(scopedKey(kTomorrowCommitted, uid), true);
  }

  /// Import budgets from JSON without auto-locking Today unless BOTH
  /// [explicitSameDayCommitted] is true AND [committedForDate] matches today.
  static Future<void> applyImportedBudgets(
    SharedPreferences prefs, {
    required Map<String, int> allocations,
    bool weekendMode = false,
    bool explicitSameDayCommitted = false,
    String? committedForDate,
    DateTime? now,
    String? uid,
  }) async {
    final current = (now ?? DateTime.now()).toLocal();
    final sanitized = sanitizeAllocations(allocations);
    final validation = validateAllocations(sanitized);
    if (!validation.isValid) {
      throw ArgumentError(validation.errorMessage ?? 'Invalid budget.');
    }

    final encoded = jsonEncode(sanitized);
    await prefs.setString(scopedKey(kAllocations, uid), encoded);
    await prefs.setBool(scopedKey(kWeekendMode, uid), weekendMode);

    if (explicitSameDayCommitted && isLockedForDate(committedForDate, current)) {
      final today = dateKey(current);
      await prefs.setString(scopedKey(kCommittedAllocations, uid), encoded);
      await prefs.setBool(scopedKey(kCommittedWeekendMode, uid), weekendMode);
      await prefs.setString(scopedKey(kCommittedDate, uid), today);
      await prefs.setString(kCommittedAllocations, encoded);
      await prefs.setBool(kCommittedWeekendMode, weekendMode);
    }
  }

  /// Read ONLY the committed budget for background workers & enforcement.
  ///
  /// Never reads uncommitted draft allocations. Falls back to [defaultAllocations]
  /// when the user has never committed a budget yet.
  static Future<Map<String, int>> loadCommittedForBackground(
    SharedPreferences prefs, {
    DateTime? now,
    String? uid,
  }) async {
    final current = (now ?? DateTime.now()).toLocal();
    await rolloverIfDue(prefs, now: current, uid: uid);

    final raw = prefs.getString(scopedKey(kCommittedAllocations, uid)) ??
        prefs.getString(kCommittedAllocations);
    if (raw == null) return Map<String, int>.from(defaultAllocations);
    final decoded = _decodeMap(raw);
    if (decoded == null) return Map<String, int>.from(defaultAllocations);
    final sanitized = sanitizeAllocations(decoded);
    if (!validateAllocations(sanitized).isValid) {
      return Map<String, int>.from(defaultAllocations);
    }
    return sanitized;
  }

  /// Format [allocations] as `[{id, name, allocatedMinutes}, ...]` for
  /// WorkManager and native channels.
  static List<Map<String, dynamic>> toWorkerBudgetList(
    Map<String, int> allocations,
  ) {
    return defaultAllocations.keys.map((id) {
      return <String, dynamic>{
        'id': id,
        'name': categoryNames[id] ?? id,
        'allocatedMinutes': allocations[id] ?? defaultAllocations[id]!,
      };
    }).toList();
  }

  static Map<String, int> _readAllocations(
    SharedPreferences prefs, {
    required String key,
    required Map<String, int> fallback,
  }) {
    final raw = prefs.getString(key);
    if (raw == null || raw.isEmpty) return fallback;
    final decoded = _decodeMap(raw);
    if (decoded == null) return fallback;
    return sanitizeAllocations(decoded);
  }

  static Map<String, dynamic>? _decodeMap(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
      return null;
    } catch (_) {
      return null;
    }
  }
}

class BudgetValidationResult {
  final bool isValid;
  final int totalMinutes;
  final int overByMinutes;
  final String? errorMessage;

  const BudgetValidationResult({
    required this.isValid,
    required this.totalMinutes,
    required this.overByMinutes,
    this.errorMessage,
  });
}

class BudgetSnapshot {
  final bool isLoading;
  final Map<String, int> allocations;
  final Map<String, int> draftAllocations;
  final Map<String, int> committedAllocations;
  final bool weekendMode;
  final bool committedWeekendMode;
  final bool isLockedToday;
  final String? committedDate;
  final Map<String, int> tomorrowAllocations;
  final bool tomorrowWeekendMode;
  final bool isTomorrowCommitted;
  final String tomorrowTargetDate;

  const BudgetSnapshot({
    this.isLoading = false,
    required this.allocations,
    Map<String, int>? draftAllocations,
    Map<String, int>? committedAllocations,
    required this.weekendMode,
    bool? committedWeekendMode,
    required this.isLockedToday,
    required this.committedDate,
    required this.tomorrowAllocations,
    required this.tomorrowWeekendMode,
    required this.isTomorrowCommitted,
    required this.tomorrowTargetDate,
  })  : draftAllocations = draftAllocations ?? allocations,
        committedAllocations = committedAllocations ?? allocations,
        committedWeekendMode = committedWeekendMode ?? weekendMode;

  const BudgetSnapshot.loading()
      : isLoading = true,
        allocations = BudgetRulesService.defaultAllocations,
        draftAllocations = BudgetRulesService.defaultAllocations,
        committedAllocations = BudgetRulesService.defaultAllocations,
        weekendMode = false,
        committedWeekendMode = false,
        isLockedToday = false,
        committedDate = null,
        tomorrowAllocations = BudgetRulesService.defaultAllocations,
        tomorrowWeekendMode = false,
        isTomorrowCommitted = false,
        tomorrowTargetDate = '';
}
