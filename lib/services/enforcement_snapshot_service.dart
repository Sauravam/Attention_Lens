import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/allowed_app.dart';
import 'accessibility_bridge_service.dart';
import 'alarm_scheduler_service.dart';
import 'budget_rules_service.dart';
import 'equivalent_activity_service.dart';
import 'local_db_service.dart';
import 'protection_mode_service.dart';
import 'suggestion_engine.dart';

/// Builds, persists, and syncs the unified v1.3 enforcement snapshot consumed by
/// Android native services (`NativeSnapshotStore` -> `OverdrawnDecisionEngine`).
///
/// Centralizing this payload guarantees that:
/// 1. Effective budgets match today's `committed` budget if locked, otherwise the
///    current `draft` (or defaults) — respecting `0m` and `1m` budgets cleanly.
/// 2. Categorizations from `user_correction`, TFLite, heuristics, keywords, and
///    today's app usage all feed `packageCategories`.
/// 3. Native enforcement never relies solely on 15-min WorkManager cycles.
class EnforcementSnapshotService {
  const EnforcementSnapshotService._();

  static const String kSnapshotJson = 'native_enforcement_snapshot_v1';
  static const String kAllowedRulesSnapshotJson = 'allowed_rules_snapshot_v1';
  static const String kPackageCategoryMapJson = 'pkg_category_map_json';
  static const String kSpentJson = 'enforcement_spend_json';
  static const String kSpentDate = 'enforcement_spend_date';
  static const String kExemptPackages = 'enforcement_exempt_packages_v1';
  static const String kLastHeartbeatMs = 'native_last_heartbeat_ms';
  static const String kPauseUntilTs = 'pause_until_ts';
  static const String kPauseCountPrefix = 'pause_count_';
  static const int staleThresholdMs = 10 * 60 * 1000;

  /// Pure helper: read user-configured allowlisted packages from [prefs].
  static List<String> loadAllowlist(SharedPreferences prefs) {
    final raw = prefs.getString(kExemptPackages);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded
          .map((e) => e.toString().trim())
          .where((e) => e.isNotEmpty)
          .toSet()
          .toList()
        ..sort();
    } catch (_) {
      return const [];
    }
  }

  /// Persist [packages] allowlist and optionally sync immediately to native.
  static Future<List<String>> saveAllowlist(
    SharedPreferences prefs,
    Iterable<String> packages, {
    AccessibilityBridgeService? bridge,
  }) async {
    final clean = packages
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toSet()
        .toList()
      ..sort();
    await prefs.setString(kExemptPackages, jsonEncode(clean));
    await prefs.setInt(
      kLastHeartbeatMs,
      DateTime.now().millisecondsSinceEpoch,
    );
    if (bridge != null) {
      await bridge.updateAllowlist(clean);
    }
    return clean;
  }

  /// Pure builder producing the JSON map matching Kotlin's
  /// `EnforcementSnapshot.fromJson`.
  static Map<String, dynamic> buildSnapshotMap({
    required DateTime now,
    required String effectiveBudgetSource,
    required Map<String, int> budgetsMinutes,
    required Map<String, int> syncedSpentMinutes,
    required Map<String, String> packageCategories,
    required List<String> exemptPackages,
    List<AllowedAppRule> allowedRules = const [],
    Map<String, int> syncedPackageMinutes = const {},
    bool focusTimerActive = false,
    List<String> excludeFromBudgetPackages = const [],
    int pauseUntilMs = 0,
    int pausesUsedToday = 0,
    Map<String, String> suggestionByCategory = const {},
    Map<String, int> unfinishedGoals = const {},
    bool protectionEnabled = true,
    bool contentDetectionEnabled = true,
    bool liveTrackingEnabled = true,
    String operatingMode = 'full',
    bool isPaymentModeActive = false,
  }) {
    final today = BudgetRulesService.dateKey(now);
    return {
      'date': today,
      'updatedAtMs': now.millisecondsSinceEpoch,
      'effectiveBudgetSource': effectiveBudgetSource,
      'budgetsMinutes': {
        for (final entry in budgetsMinutes.entries)
          entry.key: entry.value < 0 ? 0 : entry.value,
      },
      'syncedSpentMinutes': {
        for (final entry in syncedSpentMinutes.entries)
          entry.key: entry.value < 0 ? 0 : entry.value,
      },
      'packageCategories': packageCategories,
      'exemptPackages': exemptPackages,
      'allowedRules': [
        for (final r in allowedRules) r.toSnapshotJson(),
      ],
      'syncedPackageMinutes': syncedPackageMinutes,
      'focusTimerActive': focusTimerActive,
      'excludeFromBudgetPackages': excludeFromBudgetPackages,
      'pauseUntilMs': pauseUntilMs,
      'pausesUsedToday': pausesUsedToday < 0 ? 0 : pausesUsedToday,
      'suggestionByCategory': suggestionByCategory,
      'unfinishedGoals': unfinishedGoals,
      'protectionEnabled': protectionEnabled,
      'contentDetectionEnabled': contentDetectionEnabled,
      'liveTrackingEnabled': liveTrackingEnabled,
      'operatingMode': operatingMode,
      'isPaymentModeActive': isPaymentModeActive,
    };
  }

  /// Build, persist to SharedPreferences, and push to the native Accessibility
  /// & Monitor channel.
  static Future<Map<String, dynamic>> buildAndSyncSnapshot({
    required SharedPreferences prefs,
    LocalDbService? db,
    AccessibilityBridgeService? bridge,
    Map<String, int>? explicitSpentMinutes,
    Map<String, String>? extraPackageCategories,
    Map<String, int>? extraPackageMinutes,
    DateTime? now,
    String? uid,
    bool pushToNativeChannel = true,
  }) async {
    final current = (now ?? DateTime.now()).toLocal();
    final today = BudgetRulesService.dateKey(current);
    final resolvedUid = uid ?? prefs.getString(BudgetRulesService.kActiveBudgetUid);

    final budgetSnapshot = await BudgetRulesService.loadSnapshot(
      prefs,
      now: current,
      uid: resolvedUid,
    );
    final effectiveBudgets = BudgetRulesService.effectiveAllocations(
      budgetSnapshot,
    );
    final budgetSource = budgetSnapshot.isLockedToday ? 'committed' : 'draft';

    // Mirror active budgets in root keys for native fallback reconstruction.
    if (budgetSnapshot.isLockedToday) {
      await prefs.setString(
        BudgetRulesService.kCommittedAllocations,
        jsonEncode(effectiveBudgets),
      );
      await prefs.setBool(
        BudgetRulesService.kCommittedWeekendMode,
        budgetSnapshot.committedWeekendMode,
      );
    } else {
      await prefs.setString(
        BudgetRulesService.kAllocations,
        jsonEncode(effectiveBudgets),
      );
    }

    // Merge package -> category map (persisted map + extra + ground-truth user_corrections).
    final pkgMap = _decodeStringMap(prefs.getString(kPackageCategoryMapJson));
    if (extraPackageCategories != null) {
      for (final entry in extraPackageCategories.entries) {
        if (entry.key.isNotEmpty && entry.value.isNotEmpty) {
          pkgMap[entry.key] = entry.value;
        }
      }
    }

    final database = db ?? LocalDbService();
    final ownsDb = db == null;
    Map<String, String> corrections = const {};
    Map<String, int> dbDailyUsage = const {};
    final dbPkgMinutes = <String, int>{};
    List<AllowedAppRule> allowedRules = const [];
    final suggestions = <String, String>{};

    try {
      final dailyApps = await database.getDailyAppUsage(startDate: today);
      for (final row in dailyApps) {
        final pkg = row[LocalDbService.colPackageId]?.toString() ?? '';
        final cat = row[LocalDbService.colCategory]?.toString() ?? '';
        final mins = (row[LocalDbService.colMinutesSpent] as num?)?.toInt() ?? 0;
        if (pkg.isNotEmpty && cat.isNotEmpty && !pkgMap.containsKey(pkg)) {
          pkgMap[pkg] = cat;
        }
        if (pkg.isNotEmpty && mins > 0) {
          dbPkgMinutes[pkg] = (dbPkgMinutes[pkg] ?? 0) + mins;
        }
      }
      corrections = await database.getCorrections();
      for (final entry in corrections.entries) {
        if (entry.key.isNotEmpty && entry.value.isNotEmpty) {
          pkgMap[entry.key] = entry.value;
        }
      }
      allowedRules = await database.getAllowedApps();
      if (explicitSpentMinutes == null) {
        dbDailyUsage = await database.getUsageForDate(today);
      }
    } catch (_) {}

    // Combine DB per-package totals with live aggregated totals without double-counting
    // the same day's rows (prefer explicit live package totals when provided).
    final pkgMinutes = <String, int>{...dbPkgMinutes};
    if (extraPackageMinutes != null) {
      for (final entry in extraPackageMinutes.entries) {
        if (entry.key.isNotEmpty && entry.value >= 0) {
          pkgMinutes[entry.key] = entry.value;
        }
      }
    }

    // Determine effective synced spent minutes for today.
    final spentMap = <String, int>{};
    if (explicitSpentMinutes != null) {
      spentMap.addAll(explicitSpentMinutes);
    } else {
      final prefsDate = prefs.getString(kSpentDate);
      if (prefsDate == today) {
        spentMap.addAll(_decodeIntMap(prefs.getString(kSpentJson)));
      }
      for (final entry in dbDailyUsage.entries) {
        final prev = spentMap[entry.key] ?? 0;
        if (entry.value > prev) {
          spentMap[entry.key] = entry.value;
        }
      }
    }

    final unfinishedDeepWork = ((effectiveBudgets['deep_work'] ?? 0) -
            (spentMap['deep_work'] ?? 0))
        .clamp(0, 1440);
    final unfinishedLearning = ((effectiveBudgets['learning'] ?? 0) -
            (spentMap['learning'] ?? 0))
        .clamp(0, 1440);
    final unfinishedGoals = <String, int>{
      'deep_work': unfinishedDeepWork,
      'learning': unfinishedLearning,
    };

    try {
      const equiv = EquivalentActivityService();
      final engine = SuggestionEngine(database);
      for (final catId in BudgetRulesService.overdrawnEnforcedCategories) {
        final limit = effectiveBudgets[catId] ?? 0;
        final spent = spentMap[catId] ?? 0;
        final overspent = (spent - limit).clamp(0, 1440);
        final res = await engine.pickSuggestion(
          SuggestionContext(
            categoryId: catId,
            riskLevel: spent >= limit ? 'high' : 'medium',
            spentMinutes: spent,
            allocatedMinutes: limit,
            projectedMinutes: spent,
            unfinishedDeepWorkMinutes: unfinishedDeepWork,
            unfinishedLearningMinutes: unfinishedLearning,
            now: current,
            equivalentActivity: equiv.forMinutes(overspent),
          ),
          recordHistory: false,
        );
        suggestions[catId] = res.message;
      }
    } catch (_) {}

    if (ownsDb) {
      try {
        await database.close();
      } catch (_) {}
    }

    final pauseCount = prefs.getInt('$kPauseCountPrefix$today') ?? 0;
    final pauseUntilMs = prefs.getInt(kPauseUntilTs) ?? 0;
    final nowMs = current.millisecondsSinceEpoch;
    final legacyAllowlist = loadAllowlist(prefs);
    final mergedExempt = <String>{
      ...legacyAllowlist,
      for (final r in allowedRules)
        if (r.isActiveAt(nowMs) &&
            r.mode == AllowedAppMode.always &&
            !r.focusOnly)
          r.packageId,
    }.toList()
      ..sort();
    final excludedFromBudget = <String>{
      for (final r in allowedRules)
        if (r.excludeFromBudget && r.isActiveAt(nowMs)) r.packageId,
    }.toList()
      ..sort();
    final timerRunning = prefs.getBool('flutter.focus_timer_running') == true ||
        prefs.getBool('focus_timer_running') == true;
    final timerEndTs = prefs.getInt('focus_timer_end_ts') ?? 0;
    final focusTimerActive =
        timerRunning && (timerEndTs <= 0 || timerEndTs > nowMs);
    final protectionEnabled = prefs.getBool('protection_master_enabled') ?? true;
    final contentDetectionEnabled =
        protectionEnabled && !(prefs.getBool('content_detection_paused') ?? false);
    final liveTrackingEnabled =
        protectionEnabled && (prefs.getBool('notif_fg_monitor_enabled') ?? true);

    await prefs.setString(kPackageCategoryMapJson, jsonEncode(pkgMap));
    await prefs.setString(kSpentJson, jsonEncode(spentMap));
    await prefs.setString(kSpentDate, today);
    await prefs.setString(
      kAllowedRulesSnapshotJson,
      jsonEncode([for (final r in allowedRules) r.toSnapshotJson()]),
    );

    final modeState = ProtectionModePolicy.readFromPrefs(prefs, now: current);
    final snapshotMap = buildSnapshotMap(
      now: current,
      effectiveBudgetSource: budgetSource,
      budgetsMinutes: effectiveBudgets,
      syncedSpentMinutes: spentMap,
      packageCategories: pkgMap,
      exemptPackages: mergedExempt,
      allowedRules: allowedRules,
      syncedPackageMinutes: pkgMinutes,
      focusTimerActive: focusTimerActive,
      excludeFromBudgetPackages: excludedFromBudget,
      pauseUntilMs: pauseUntilMs,
      pausesUsedToday: pauseCount,
      suggestionByCategory: suggestions,
      unfinishedGoals: unfinishedGoals,
      protectionEnabled: protectionEnabled,
      contentDetectionEnabled: contentDetectionEnabled,
      liveTrackingEnabled: liveTrackingEnabled,
      operatingMode: modeState.mode.code,
      isPaymentModeActive: modeState.isPaymentModeActive,
    );
    final encoded = jsonEncode(snapshotMap);
    await prefs.setString(kSnapshotJson, encoded);
    await prefs.setInt(kLastHeartbeatMs, current.millisecondsSinceEpoch);

    if (pushToNativeChannel && bridge != null) {
      await bridge.updateEnforcementRules(
        packageCategories: pkgMap,
        categorySpent: spentMap,
      );
      await bridge.updateEnforcementSnapshot(encoded);
    }

    return snapshotMap;
  }

  /// Drains pending native protection/payment-mode events stored in
  /// SharedPreferences into SQLite `protection_events`.
  static Future<void> drainNativeProtectionEventsToDb({
    required SharedPreferences prefs,
    required LocalDbService db,
    String? fallbackDate,
  }) async {
    try {
      final rawProt = prefs.getString('native_pending_protection_events_json');
      if (rawProt != null && rawProt.isNotEmpty) {
        final decoded = jsonDecode(rawProt);
        if (decoded is List) {
          final fallback = fallbackDate ?? BudgetRulesService.dateKey(DateTime.now().toLocal());
          for (final item in decoded.whereType<Map>()) {
            await db.saveProtectionEvent(
              id: item['id']?.toString(),
              tsMs: (item['tsMs'] as num?)?.toInt(),
              date: item['date']?.toString() ?? fallback,
              feature: item['feature']?.toString() ?? 'protection_enabled',
              fromState: item['fromState']?.toString() ?? 'on',
              toState: item['toState']?.toString() ?? 'off',
              source: item['source']?.toString() ?? 'cooldown_applied',
              note: item['note']?.toString(),
            );
          }
        }
        await prefs.remove('native_pending_protection_events_json');
      }
    } catch (_) {}
  }

  /// Self-heal native enforcement on app resume/startup/worker wake:
  /// 1. Drains native pause + `overdrawn_overlay` events into SQLite `nudge_events`.
  /// 2. Re-pushes snapshot if date changed or heartbeat is older than 10 min.
  /// 3. Restarts `AttentionMonitorService` if dead while monitor should be running.
  static Future<void> selfHealIfStale({
    required SharedPreferences prefs,
    required LocalDbService db,
    required AccessibilityBridgeService bridge,
    AlarmSchedulerService? alarms,
    bool monitorShouldRun = false,
    DateTime? now,
    String? uid,
  }) async {
    final current = (now ?? DateTime.now()).toLocal();
    final today = BudgetRulesService.dateKey(current);

    // 1. Drain native overlay/pause events & native protection cooldown events into SQLite.
    try {
      final events = await bridge.consumePendingPauseEvents();
      for (final e in events) {
        await db.saveNudgeEvent(e);
      }
      await drainNativeProtectionEventsToDb(
        prefs: prefs,
        db: db,
        fallbackDate: today,
      );
    } catch (_) {}

    // 2. Check native health + snapshot freshness.
    bool needsResync = false;
    bool monitorDead = false;
    try {
      final health = await bridge.getNativeHealth();
      final ageMs = current.millisecondsSinceEpoch - health.lastHeartbeatMs;
      if (health.lastHeartbeatMs <= 0 || ageMs > staleThresholdMs) {
        needsResync = true;
      }
      if (monitorShouldRun && !health.monitorRunning) {
        monitorDead = true;
      }
    } catch (_) {
      needsResync = true;
    }

    if (!needsResync) {
      final rawSnap = prefs.getString(kSnapshotJson);
      if (rawSnap == null || rawSnap.isEmpty) {
        needsResync = true;
      } else {
        try {
          final parsed = jsonDecode(rawSnap);
          if (parsed is! Map || parsed['date'] != today) {
            needsResync = true;
          }
        } catch (_) {
          needsResync = true;
        }
      }
    }

    if (needsResync) {
      await buildAndSyncSnapshot(
        prefs: prefs,
        db: db,
        bridge: bridge,
        now: current,
        uid: uid,
      );
    }

    if (monitorDead && alarms != null) {
      try {
        await alarms.startMonitorService();
      } catch (_) {}
    }
  }

  static Map<String, String> _decodeStringMap(String? raw) {
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      return {
        for (final entry in decoded.entries)
          if (entry.key != null && entry.value != null)
            entry.key.toString(): entry.value.toString(),
      };
    } catch (_) {
      return {};
    }
  }

  static Map<String, int> _decodeIntMap(String? raw) {
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      final out = <String, int>{};
      for (final entry in decoded.entries) {
        final v = entry.value;
        if (v is num) out[entry.key.toString()] = v.toInt();
      }
      return out;
    } catch (_) {
      return {};
    }
  }
}
