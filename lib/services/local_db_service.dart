import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import '../models/allowed_app.dart';
import '../models/nudge_event.dart';
import 'budget_rules_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Local SQLite database service — the single source of truth for all
/// on-device user history, corrections, coaching history, hourly habits,
/// focus sessions, and content-aware sessions.
///
/// Schema v3:
///   - [tableDailyUsage]
///   - [tableCorrections]
///   - [tableSuggestionHistory]
///   - [tableHourlyUsage]
///   - [tableContentSessions]
///   - [tableContentOverrides]
///   - [tableFocusSessions]
///   - [tableNudgeEvents]
///   - [tableDailyAppUsage]
///   - [tableDailyBudgetSnapshots]
///   - [tableRiskPredictionsLog]
///
/// No data ever leaves the device — 100% offline, zero cloud cost.
class LocalDbService {
  static const String _dbName = 'attention_lens.db';
  static const int _dbVersion = 7;

  // ── Table names ─────────────────────────────────────────────────
  static const String tableDailyUsage = 'daily_usage';
  static const String tableCorrections = 'app_category_corrections';
  static const String tableSuggestionHistory = 'suggestion_history';
  static const String tableHourlyUsage = 'hourly_usage';
  static const String tableContentSessions = 'content_sessions';
  static const String tableContentOverrides = 'content_overrides';
  static const String tableFocusSessions = 'focus_sessions';
  static const String tableNudgeEvents = 'nudge_events';
  static const String tableDailyAppUsage = 'daily_app_usage';
  static const String tableDailyBudgetSnapshots = 'daily_budget_snapshots';
  static const String tableRiskPredictionsLog = 'risk_predictions_log';
  static const String tableAllowedApps = 'allowed_apps';
  static const String tableAllowedAppHistory = 'allowed_app_history';
  static const String tableAllowedSuggestionDismissals =
      'allowed_suggestion_dismissals';
  static const String tableProtectionEvents = 'protection_events';

  // ── Common column names ─────────────────────────────────────────
  static const String colId = 'id';
  static const String colDate = 'date';
  static const String colCategory = 'category';
  static const String colMinutesSpent = 'minutes_spent';
  static const String colDayOfWeek = 'day_of_week';
  static const String colIsOutlier = 'is_outlier';
  static const String colPackageId = 'package_id';
  static const String colCorrectedAt = 'corrected_at';

  static const String colSuggestionId = 'suggestion_id';
  static const String colSuggestionText = 'suggestion_text';
  static const String colShownAt = 'shown_at';
  static const String colUserAction = 'user_action';

  static const String colHour = 'hour';
  static const String colMinutes = 'minutes';

  static const String colSource = 'source';
  static const String colDomain = 'domain';
  static const String colStartTs = 'start_ts';
  static const String colEndTs = 'end_ts';
  static const String colConfidence = 'confidence';
  static const String colContentType = 'content_type';
  static const String colTsMs = 'ts_ms';
  static const String colFeature = 'feature';
  static const String colFromState = 'from_state';
  static const String colToState = 'to_state';
  static const String colNote = 'note';

  static const String colOverrideKey = 'override_key';
  static const String colUpdatedAt = 'updated_at';
  static const String colCompletedAt = 'completed_at';
  static const String colPlannedMinutes = 'planned_minutes';
  static const String colCompleted = 'completed';

  static const String colAppName = 'app_name';
  static const String colCategorySource = 'category_source';
  static const String colIsContentSplit = 'is_content_split';
  static const String colSplitSummary = 'split_summary';
  static const String colLastUsedAt = 'last_used_at';

  static const String colCommitted = 'committed';
  static const String colWeekendMode = 'weekend_mode';
  static const String colAllocationsJson = 'allocations_json';
  static const String colCommittedAt = 'committed_at';

  static const String colPredictedAt = 'predicted_at';
  static const String colRiskLevel = 'risk_level';
  static const String colRiskScore = 'risk_score';
  static const String colColdStartFallback = 'cold_start_fallback';
  static const String colProjectedMinutes = 'projected_minutes';
  static const String colBaselineMinutes = 'baseline_minutes';
  static const String colBudgetMinutes = 'budget_minutes';
  static const String colBurnRateMph = 'burn_rate_mph';
  static const String colReasoningText = 'reasoning_text';
  static const String colDrivingFactor = 'driving_factor';
  static const String colDurationSeconds = 'duration_seconds';

  static const String colMode = 'mode';
  static const String colReason = 'reason';
  static const String colExcludeFromBudget = 'exclude_from_budget';
  static const String colDailyAllowanceMinutes = 'daily_allowance_minutes';
  static const String colFocusOnly = 'focus_only';
  static const String colEffectiveFrom = 'effective_from';
  static const String colCreatedAt = 'created_at';
  static const String colUserRemoved = 'user_removed';
  static const String colRemovedAtMs = 'removed_at_ms';
  static const String colDismissedAtMs = 'dismissed_at_ms';

  Database? _db;
  Map<String, String>? _correctionsCache;
  final Map<String, Map<String, int>> _usageByDateCache = {};

  // ── Singleton-style lazy initializer ───────────────────────────

  Future<Database> get database async {
    _db ??= await _initDb();
    return _db!;
  }

  Future<Database> _initDb() async {
    final dbPath = await getDatabasesPath();
    final path = p.join(dbPath, _dbName);

    return openDatabase(
      path,
      version: _dbVersion,
      onConfigure: _onConfigure,
      onCreate: _onCreate,
      onUpgrade: _onUpgrade,
    );
  }

  Future<void> _onConfigure(Database db) async {
    try {
      await db.rawQuery('PRAGMA journal_mode = WAL');
      await db.rawQuery('PRAGMA synchronous = NORMAL');
    } catch (_) {
      // Safe fallback if a test FFI driver ignores WAL pragmas.
    }
  }

  Future<void> _onCreate(Database db, int version) async {
    await db.execute('''
      CREATE TABLE $tableDailyUsage (
        $colId           INTEGER PRIMARY KEY AUTOINCREMENT,
        $colDate         TEXT    NOT NULL,
        $colCategory     TEXT    NOT NULL,
        $colMinutesSpent INTEGER NOT NULL DEFAULT 0,
        $colDayOfWeek    INTEGER NOT NULL,
        $colIsOutlier    INTEGER NOT NULL DEFAULT 0,
        UNIQUE($colDate, $colCategory)
      )
    ''');

    await db.execute('''
      CREATE INDEX idx_usage_dow_cat
        ON $tableDailyUsage ($colDayOfWeek, $colCategory)
    ''');

    await db.execute('''
      CREATE INDEX idx_usage_date
        ON $tableDailyUsage ($colDate)
    ''');

    await db.execute('''
      CREATE TABLE $tableCorrections (
        $colPackageId  TEXT PRIMARY KEY,
        $colCategory   TEXT NOT NULL,
        $colCorrectedAt TEXT NOT NULL
      )
    ''');

    await _createV2Tables(db);
    await _createV3Tables(db);
    await _ensureV4Columns(db);
    await _ensureV5Indexes(db);
    await _createV6Tables(db);
    await _createV7Tables(db);
  }

  Future<void> _createV2Tables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableSuggestionHistory (
        $colId           INTEGER PRIMARY KEY AUTOINCREMENT,
        $colCategory     TEXT NOT NULL,
        $colSuggestionId TEXT NOT NULL,
        $colShownAt      TEXT NOT NULL,
        $colUserAction   TEXT
      )
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_suggestion_cat_shown
        ON $tableSuggestionHistory ($colCategory, $colShownAt DESC)
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableHourlyUsage (
        $colId        INTEGER PRIMARY KEY AUTOINCREMENT,
        $colDate      TEXT    NOT NULL,
        $colHour      INTEGER NOT NULL,
        $colCategory  TEXT    NOT NULL,
        $colPackageId TEXT    NOT NULL,
        $colMinutes   INTEGER NOT NULL DEFAULT 0,
        UNIQUE($colDate, $colHour, $colCategory, $colPackageId)
      )
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_hourly_date_hour
        ON $tableHourlyUsage ($colDate, $colHour)
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableContentSessions (
        $colId          INTEGER PRIMARY KEY AUTOINCREMENT,
        $colDate        TEXT    NOT NULL,
        $colPackageId   TEXT    NOT NULL,
        $colSource      TEXT    NOT NULL,
        $colDomain      TEXT,
        $colCategory    TEXT    NOT NULL,
        $colContentType TEXT    NOT NULL DEFAULT 'general',
        $colStartTs     INTEGER NOT NULL,
        $colEndTs       INTEGER NOT NULL,
        $colConfidence  REAL    NOT NULL
      )
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_content_date_pkg
        ON $tableContentSessions ($colDate, $colPackageId)
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableContentOverrides (
        $colOverrideKey TEXT PRIMARY KEY,
        $colCategory    TEXT NOT NULL,
        $colUpdatedAt   TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableFocusSessions (
        $colId          INTEGER PRIMARY KEY AUTOINCREMENT,
        $colDate        TEXT    NOT NULL,
        $colCategory    TEXT    NOT NULL,
        $colMinutes     INTEGER NOT NULL,
        $colCompletedAt TEXT    NOT NULL
      )
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_focus_date_cat
        ON $tableFocusSessions ($colDate, $colCategory)
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableNudgeEvents (
        $colId                 TEXT PRIMARY KEY,
        trigger                TEXT    NOT NULL,
        category_id            TEXT    NOT NULL,
        overspend_minutes      INTEGER NOT NULL,
        severity               TEXT    NOT NULL,
        equivalent_activity    TEXT,
        delivered_at           TEXT    NOT NULL,
        $colUserAction         TEXT
      )
    ''');
  }

  Future<void> _createV3Tables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableDailyAppUsage (
        $colId             INTEGER PRIMARY KEY AUTOINCREMENT,
        $colDate           TEXT    NOT NULL,
        $colPackageId      TEXT    NOT NULL,
        $colAppName        TEXT    NOT NULL,
        $colCategory       TEXT    NOT NULL,
        $colCategorySource TEXT    NOT NULL DEFAULT 'heuristic',
        $colConfidence     REAL    NOT NULL DEFAULT 0.5,
        $colMinutesSpent   INTEGER NOT NULL DEFAULT 0,
        $colIsContentSplit INTEGER NOT NULL DEFAULT 0,
        $colSplitSummary   TEXT,
        $colLastUsedAt     TEXT,
        UNIQUE($colDate, $colPackageId, $colCategory)
      )
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_app_usage_date
        ON $tableDailyAppUsage ($colDate)
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableDailyBudgetSnapshots (
        $colDate            TEXT    PRIMARY KEY,
        $colCommitted       INTEGER NOT NULL DEFAULT 0,
        $colWeekendMode     INTEGER NOT NULL DEFAULT 0,
        $colAllocationsJson TEXT    NOT NULL,
        $colCommittedAt     TEXT,
        $colUpdatedAt       TEXT    NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableRiskPredictionsLog (
        $colId               TEXT    PRIMARY KEY,
        $colDate             TEXT    NOT NULL,
        $colCategory         TEXT    NOT NULL,
        $colRiskLevel        TEXT    NOT NULL,
        $colRiskScore        REAL,
        $colColdStartFallback INTEGER NOT NULL DEFAULT 0,
        $colProjectedMinutes INTEGER,
        $colBaselineMinutes  INTEGER,
        $colBudgetMinutes    INTEGER,
        $colBurnRateMph      REAL,
        $colReasoningText    TEXT,
        $colDrivingFactor    TEXT,
        $colSuggestionId     TEXT,
        $colSuggestionText   TEXT,
        $colPredictedAt      TEXT    NOT NULL
      )
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_risk_pred_date
        ON $tableRiskPredictionsLog ($colDate, $colCategory)
    ''');

    await _ensureV3Columns(db);
  }

  Future<void> _ensureV3Columns(Database db) async {
    await _ensureColumn(db, tableFocusSessions, colStartTs, 'TEXT');
    await _ensureColumn(db, tableFocusSessions, colEndTs, 'TEXT');
    await _ensureColumn(db, tableFocusSessions, colPlannedMinutes, 'INTEGER');
    await _ensureColumn(
      db,
      tableFocusSessions,
      colCompleted,
      'INTEGER NOT NULL DEFAULT 1',
    );

    await _ensureColumn(db, tableNudgeEvents, colRiskLevel, 'TEXT');
    await _ensureColumn(db, tableNudgeEvents, colReasoningText, 'TEXT');
    await _ensureColumn(db, tableNudgeEvents, colSuggestionId, 'TEXT');

    await _ensureColumn(db, tableSuggestionHistory, colSuggestionText, 'TEXT');
    await _ensureColumn(
      db,
      tableDailyAppUsage,
      colCategorySource,
      "TEXT NOT NULL DEFAULT 'heuristic'",
    );
    await _ensureColumn(
      db,
      tableDailyAppUsage,
      colConfidence,
      'REAL NOT NULL DEFAULT 0.5',
    );
    await _ensureColumn(db, tableRiskPredictionsLog, colRiskScore, 'REAL');
    await _ensureColumn(
      db,
      tableRiskPredictionsLog,
      colColdStartFallback,
      'INTEGER NOT NULL DEFAULT 0',
    );
  }

  Future<void> _ensureColumn(
    Database db,
    String table,
    String column,
    String definition,
  ) async {
    final cols = await db.rawQuery('PRAGMA table_info($table)');
    final exists = cols.any((row) => row['name'] == column);
    if (!exists) {
      await db.execute('ALTER TABLE $table ADD COLUMN $column $definition');
    }
  }

  Future<void> _ensureV4Columns(Database db) async {
    await _ensureColumn(db, tableNudgeEvents, colPackageId, 'TEXT');
    await _ensureColumn(db, tableNudgeEvents, colDurationSeconds, 'INTEGER');
  }

  Future<void> _ensureV5Indexes(Database db) async {
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_app_usage_date_pkg_cat
        ON $tableDailyAppUsage ($colDate, $colPackageId, $colCategory)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_app_usage_pkg
        ON $tableDailyAppUsage ($colPackageId)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_app_usage_source_conf
        ON $tableDailyAppUsage ($colCategorySource, $colConfidence)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_nudge_events_delivered
        ON $tableNudgeEvents (delivered_at DESC)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_nudge_events_trigger_cat
        ON $tableNudgeEvents (trigger, category_id)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_daily_usage_date_cat
        ON $tableDailyUsage ($colDate, $colCategory)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_hourly_date_cat
        ON $tableHourlyUsage ($colDate, $colCategory)
    ''');
  }

  /// Schema migrations — preserves all existing user data across upgrades.
  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      await _createV2Tables(db);
    }
    if (oldVersion < 3) {
      await _createV3Tables(db);
    }
    if (oldVersion < 4) {
      await _ensureV4Columns(db);
    }
    if (oldVersion < 5) {
      await _ensureV5Indexes(db);
    }
    if (oldVersion < 6) {
      await _createV6Tables(db);
    }
    if (oldVersion < 7) {
      await _createV7Tables(db);
    }
  }

  Future<void> _createV7Tables(Database db) async {
    await _ensureColumn(
      db,
      tableContentSessions,
      colContentType,
      "TEXT NOT NULL DEFAULT 'general'",
    );
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableProtectionEvents (
        $colId        TEXT PRIMARY KEY,
        $colTsMs      INTEGER NOT NULL,
        $colDate      TEXT    NOT NULL,
        $colFeature   TEXT    NOT NULL,
        $colFromState TEXT    NOT NULL,
        $colToState   TEXT    NOT NULL,
        $colSource    TEXT    NOT NULL,
        $colNote      TEXT
      )
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_protection_events_ts
        ON $tableProtectionEvents ($colTsMs DESC)
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_protection_events_date_feature
        ON $tableProtectionEvents ($colDate, $colFeature)
    ''');
  }

  Future<void> _createV6Tables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableAllowedApps (
        $colPackageId             TEXT PRIMARY KEY,
        $colMode                  TEXT    NOT NULL DEFAULT 'always',
        $colSource                TEXT    NOT NULL DEFAULT 'user',
        $colReason                TEXT    NOT NULL DEFAULT '',
        $colExcludeFromBudget     INTEGER NOT NULL DEFAULT 0,
        $colDailyAllowanceMinutes INTEGER,
        $colFocusOnly             INTEGER NOT NULL DEFAULT 0,
        $colEffectiveFrom         INTEGER NOT NULL DEFAULT 0,
        $colCreatedAt             INTEGER NOT NULL DEFAULT 0,
        $colUpdatedAt             INTEGER NOT NULL DEFAULT 0
      )
    ''');
    await db.execute('''
      CREATE INDEX IF NOT EXISTS idx_allowed_apps_source
        ON $tableAllowedApps ($colSource, $colEffectiveFrom)
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableAllowedAppHistory (
        $colPackageId             TEXT PRIMARY KEY,
        $colMode                  TEXT    NOT NULL DEFAULT 'always',
        $colSource                TEXT    NOT NULL DEFAULT 'user',
        $colReason                TEXT    NOT NULL DEFAULT '',
        $colExcludeFromBudget     INTEGER NOT NULL DEFAULT 0,
        $colDailyAllowanceMinutes INTEGER,
        $colFocusOnly             INTEGER NOT NULL DEFAULT 0,
        $colEffectiveFrom         INTEGER NOT NULL DEFAULT 0,
        $colCreatedAt             INTEGER NOT NULL DEFAULT 0,
        $colUpdatedAt             INTEGER NOT NULL DEFAULT 0,
        $colUserRemoved           INTEGER NOT NULL DEFAULT 0,
        $colRemovedAtMs           INTEGER NOT NULL DEFAULT 0
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableAllowedSuggestionDismissals (
        $colPackageId    TEXT PRIMARY KEY,
        $colDismissedAtMs INTEGER NOT NULL
      )
    ''');
  }

  // ── Daily Usage ─────────────────────────────────────────────────

  Future<void> saveDailyUsage(
    String date,
    Map<String, int> categoryMinutes,
  ) async {
    final db = await database;
    final dayOfWeek = DateTime.parse(date).weekday;
    final outlier = await isDayOutlier(date) ? 1 : 0;

    final batch = db.batch();
    for (final entry in categoryMinutes.entries) {
      batch.insert(
        tableDailyUsage,
        {
          colDate: date,
          colCategory: entry.key,
          colMinutesSpent: entry.value,
          colDayOfWeek: dayOfWeek,
          colIsOutlier: outlier,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
    _usageByDateCache[date] = Map<String, int>.from(categoryMinutes);
  }

  Future<List<Map<String, dynamic>>> getLast30Days() async {
    final db = await database;
    final cutoff = DateTime.now()
        .subtract(const Duration(days: 30))
        .toIso8601String()
        .substring(0, 10);

    return db.query(
      tableDailyUsage,
      where: '$colDate >= ?',
      whereArgs: [cutoff],
      orderBy: '$colDate DESC',
    );
  }

  Future<List<Map<String, dynamic>>> getHistoricalForCategory({
    required String category,
    required int dayOfWeek,
    int limit = 30,
  }) async {
    final db = await database;
    return db.query(
      tableDailyUsage,
      where: '$colCategory = ? AND $colDayOfWeek = ? AND $colIsOutlier = 0',
      whereArgs: [category, dayOfWeek],
      orderBy: '$colDate DESC',
      limit: limit,
    );
  }

  Future<Map<String, int>> getTodayUsage() async {
    return getUsageForDate(BudgetRulesService.dateKey(DateTime.now()));
  }

  Future<Map<String, int>> getUsageForDate(String date) async {
    final cached = _usageByDateCache[date];
    if (cached != null) return Map<String, int>.from(cached);
    final db = await database;
    final rows = await db.query(
      tableDailyUsage,
      where: '$colDate = ?',
      whereArgs: [date],
    );
    final result = {
      for (final row in rows)
        row[colCategory] as String: row[colMinutesSpent] as int,
    };
    _usageByDateCache[date] = Map<String, int>.from(result);
    return result;
  }

  Future<void> markDayAsOutlier(String date, {required bool isOutlier}) async {
    final db = await database;
    await db.update(
      tableDailyUsage,
      {colIsOutlier: isOutlier ? 1 : 0},
      where: '$colDate = ?',
      whereArgs: [date],
    );
    _usageByDateCache.remove(date);
  }

  Future<bool> isDayOutlier(String date) async {
    final db = await database;
    final rows = await db.query(
      tableDailyUsage,
      columns: [colIsOutlier],
      where: '$colDate = ?',
      whereArgs: [date],
      limit: 1,
    );
    if (rows.isEmpty) return false;
    return (rows.first[colIsOutlier] as int) == 1;
  }

  Future<Set<String>> getOutlierDatesSince(String startDate) async {
    final db = await database;
    final rows = await db.query(
      tableDailyUsage,
      distinct: true,
      columns: [colDate],
      where: '$colDate >= ? AND $colIsOutlier = 1',
      whereArgs: [startDate],
    );
    return {for (final r in rows) r[colDate] as String};
  }

  // ── App → Category Corrections ──────────────────────────────────

  Future<void> saveCorrection(String packageId, String category) async {
    final db = await database;
    await db.insert(
      tableCorrections,
      {
        colPackageId: packageId,
        colCategory: category,
        colCorrectedAt: DateTime.now().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    if (_correctionsCache != null) {
      _correctionsCache![packageId] = category;
    }
  }

  Future<void> deleteCorrection(String packageId) async {
    final db = await database;
    await db.delete(
      tableCorrections,
      where: '$colPackageId = ?',
      whereArgs: [packageId],
    );
    _correctionsCache?.remove(packageId);
  }

  Future<Map<String, String>> getCorrections() async {
    final cached = _correctionsCache;
    if (cached != null) return Map<String, String>.from(cached);
    final db = await database;
    final rows = await db.query(tableCorrections);
    final map = {
      for (final row in rows)
        row[colPackageId] as String: row[colCategory] as String,
    };
    _correctionsCache = Map<String, String>.from(map);
    return map;
  }

  Future<String?> getCorrectionFor(String packageId) async {
    final corrections = await getCorrections();
    return corrections[packageId];
  }

  // ── Suggestion History (#5) ─────────────────────────────────────

  Future<int> recordSuggestionShown({
    required String category,
    required String suggestionId,
    String? suggestionText,
    String? userAction,
    DateTime? shownAt,
  }) async {
    final db = await database;
    return db.insert(tableSuggestionHistory, {
      colCategory: category,
      colSuggestionId: suggestionId,
      colSuggestionText: suggestionText,
      colShownAt: (shownAt ?? DateTime.now()).toIso8601String(),
      colUserAction: userAction,
    });
  }

  Future<void> updateSuggestionAction({
    required String category,
    required String suggestionId,
    required String userAction,
  }) async {
    final db = await database;
    final latest = await db.query(
      tableSuggestionHistory,
      columns: [colId],
      where: '$colCategory = ? AND $colSuggestionId = ?',
      whereArgs: [category, suggestionId],
      orderBy: '$colShownAt DESC',
      limit: 1,
    );
    if (latest.isNotEmpty) {
      await db.update(
        tableSuggestionHistory,
        {colUserAction: userAction},
        where: '$colId = ?',
        whereArgs: [latest.first[colId]],
      );
    } else {
      await recordSuggestionShown(
        category: category,
        suggestionId: suggestionId,
        userAction: userAction,
      );
    }
  }

  Future<List<Map<String, dynamic>>> getRecentSuggestionHistory(
    String category, {
    int limit = 25,
  }) async {
    final db = await database;
    return db.query(
      tableSuggestionHistory,
      where: '$colCategory = ?',
      whereArgs: [category],
      orderBy: '$colShownAt DESC, $colId DESC',
      limit: limit,
    );
  }

  // ── Hourly Usage (#6) ───────────────────────────────────────────

  Future<void> saveHourlyUsage(
    String date,
    List<({int hour, String category, String packageId, int minutes})> rows,
  ) async {
    if (rows.isEmpty) return;
    final db = await database;
    final batch = db.batch();
    for (final row in rows) {
      if (row.minutes <= 0 || row.hour < 0 || row.hour > 23) continue;
      batch.insert(
        tableHourlyUsage,
        {
          colDate: date,
          colHour: row.hour,
          colCategory: row.category,
          colPackageId: row.packageId,
          colMinutes: row.minutes,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  Future<List<Map<String, dynamic>>> getHourlyUsageSince(
    String startDate,
  ) async {
    final db = await database;
    return db.query(
      tableHourlyUsage,
      where: '$colDate >= ?',
      whereArgs: [startDate],
      orderBy: '$colDate DESC, $colHour ASC',
    );
  }

  // ── Focus Sessions (#7) ─────────────────────────────────────────

  Future<int> addFocusSession({
    required String date,
    required String category,
    required int minutes,
    DateTime? completedAt,
    DateTime? startTime,
    DateTime? endTime,
    int? plannedMinutes,
    bool completed = true,
  }) async {
    final db = await database;
    final doneAt = endTime ?? completedAt ?? DateTime.now();
    final startedAt = startTime ?? doneAt.subtract(Duration(minutes: minutes));
    return db.insert(tableFocusSessions, {
      colDate: date,
      colCategory: category,
      colMinutes: minutes,
      colCompletedAt: doneAt.toIso8601String(),
      colStartTs: startedAt.toIso8601String(),
      colEndTs: doneAt.toIso8601String(),
      colPlannedMinutes: plannedMinutes ?? minutes,
      colCompleted: completed ? 1 : 0,
    });
  }

  Future<Map<String, int>> getFocusMinutesForDate(String date) async {
    final db = await database;
    final rows = await db.query(
      tableFocusSessions,
      where: '$colDate = ?',
      whereArgs: [date],
    );
    final result = <String, int>{};
    for (final r in rows) {
      final cat = r[colCategory] as String;
      final mins = (r[colMinutes] as int?) ?? 0;
      result[cat] = (result[cat] ?? 0) + mins;
    }
    return result;
  }

  // ── Content Sessions & Overrides (#9) ───────────────────────────

  Future<int> saveContentSession({
    required String date,
    required String packageId,
    required String source,
    String? domain,
    required String category,
    String contentType = 'general',
    required int startTs,
    required int endTs,
    required double confidence,
  }) async {
    final db = await database;
    return db.insert(tableContentSessions, {
      colDate: date,
      colPackageId: packageId,
      colSource: source,
      colDomain: domain,
      colCategory: category,
      colContentType: contentType,
      colStartTs: startTs,
      colEndTs: endTs,
      colConfidence: confidence,
    });
  }

  Future<void> updateContentSessionCategory(
    int id,
    String category, {
    double confidence = 1.0,
  }) async {
    final db = await database;
    await db.update(
      tableContentSessions,
      {colCategory: category, colConfidence: confidence},
      where: '$colId = ?',
      whereArgs: [id],
    );
  }

  Future<List<Map<String, dynamic>>> getContentSessionsForDate(
    String date,
  ) async {
    final db = await database;
    return db.query(
      tableContentSessions,
      where: '$colDate = ?',
      whereArgs: [date],
      orderBy: '$colStartTs ASC',
    );
  }

  Future<List<Map<String, dynamic>>> getContentSessionsForRange({
    required String startDate,
    required String endDate,
  }) async {
    final db = await database;
    return db.query(
      tableContentSessions,
      where: '$colDate >= ? AND $colDate <= ?',
      whereArgs: [startDate, endDate],
      orderBy: '$colDate ASC, $colStartTs ASC',
    );
  }

  Future<void> saveProtectionEvent({
    String? id,
    int? tsMs,
    required String date,
    required String feature,
    required String fromState,
    required String toState,
    required String source,
    String? note,
  }) async {
    final db = await database;
    final ts = tsMs ?? DateTime.now().millisecondsSinceEpoch;
    final eventId = id ?? 'pe_${ts}_${feature}_$toState';
    await db.insert(
      tableProtectionEvents,
      {
        colId: eventId,
        colTsMs: ts,
        colDate: date,
        colFeature: feature,
        colFromState: fromState,
        colToState: toState,
        colSource: source,
        colNote: note,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<Map<String, dynamic>>> getProtectionEvents({
    String? startDate,
    String? endDate,
    int limit = 250,
  }) async {
    final db = await database;
    final whereParts = <String>[];
    final args = <Object?>[];
    if (startDate != null) {
      whereParts.add('$colDate >= ?');
      args.add(startDate);
    }
    if (endDate != null) {
      whereParts.add('$colDate <= ?');
      args.add(endDate);
    }
    return db.query(
      tableProtectionEvents,
      where: whereParts.isEmpty ? null : whereParts.join(' AND '),
      whereArgs: args.isEmpty ? null : args,
      orderBy: '$colTsMs DESC',
      limit: limit,
    );
  }

  Future<void> saveContentOverride(String overrideKey, String category) async {
    final db = await database;
    await db.insert(
      tableContentOverrides,
      {
        colOverrideKey: overrideKey,
        colCategory: category,
        colUpdatedAt: DateTime.now().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<Map<String, String>> getContentOverrides() async {
    final db = await database;
    final rows = await db.query(tableContentOverrides);
    return {
      for (final r in rows)
        r[colOverrideKey] as String: r[colCategory] as String,
    };
  }

  Future<void> deleteContentOverride(String overrideKey) async {
    final db = await database;
    await db.delete(
      tableContentOverrides,
      where: '$colOverrideKey = ?',
      whereArgs: [overrideKey],
    );
  }

  // ── Nudge Events (#2, #5) ───────────────────────────────────────

  Future<void> saveNudgeEvent(NudgeEvent event) async {
    final db = await database;
    await db.insert(
      tableNudgeEvents,
      {
        colId: event.id,
        'trigger': event.trigger,
        'category_id': event.categoryId,
        'overspend_minutes': event.overspendMinutes,
        'severity': event.severity,
        'equivalent_activity': event.equivalentActivity,
        'delivered_at': event.deliveredAt.toIso8601String(),
        colUserAction: event.userAction,
        colRiskLevel: event.riskLevel,
        colReasoningText: event.reasoningText,
        colSuggestionId: event.suggestionId,
        colPackageId: event.packageId,
        colDurationSeconds: event.durationSeconds,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> updateNudgeEventAction(String id, String userAction) async {
    final db = await database;
    await db.update(
      tableNudgeEvents,
      {colUserAction: userAction},
      where: '$colId = ?',
      whereArgs: [id],
    );
  }

  Future<List<NudgeEvent>> getRecentNudgeEvents({int limit = 50}) async {
    final db = await database;
    final rows = await db.query(
      tableNudgeEvents,
      orderBy: 'delivered_at DESC',
      limit: limit,
    );
    return rows.map((r) {
      return NudgeEvent(
        id: r[colId] as String,
        trigger: r['trigger'] as String,
        categoryId: r['category_id'] as String,
        overspendMinutes: (r['overspend_minutes'] as int?) ?? 0,
        severity: r['severity'] as String,
        equivalentActivity: r['equivalent_activity'] as String?,
        deliveredAt: DateTime.parse(r['delivered_at'] as String),
        userAction: r[colUserAction] as String?,
        riskLevel: r[colRiskLevel] as String?,
        reasoningText: r[colReasoningText] as String?,
        suggestionId: r[colSuggestionId] as String?,
        packageId: r[colPackageId] as String?,
        durationSeconds: (r[colDurationSeconds] as num?)?.toInt(),
      );
    }).toList();
  }

  // ── Schema v3 Telemetry & Snapshot Tables (AI Export 2.0.0) ─────

  Future<void> saveDailyAppUsage(
    String date,
    List<Map<String, dynamic>> rows, {
    bool replaceForDate = true,
  }) async {
    if (rows.isEmpty) return;
    final db = await database;
    await db.transaction((txn) async {
      if (replaceForDate) {
        await txn.delete(
          tableDailyAppUsage,
          where: '$colDate = ?',
          whereArgs: [date],
        );
      }
      final batch = txn.batch();
      for (final row in rows) {
        batch.insert(
          tableDailyAppUsage,
          {
            colDate: date,
            colPackageId: row[colPackageId],
            colAppName: row[colAppName],
            colCategory: row[colCategory],
            colCategorySource: row[colCategorySource] ?? 'heuristic',
            colConfidence: row[colConfidence] ?? 0.5,
            colMinutesSpent: row[colMinutesSpent] ?? 0,
            colIsContentSplit: row[colIsContentSplit] ?? 0,
            colSplitSummary: row[colSplitSummary],
            colLastUsedAt: row[colLastUsedAt],
          },
          conflictAlgorithm: replaceForDate
              ? ConflictAlgorithm.replace
              : ConflictAlgorithm.ignore,
        );
      }
      await batch.commit(noResult: true);
    });
  }

  Future<List<Map<String, dynamic>>> getDailyAppUsage({
    String? startDate,
    String? endDate,
  }) async {
    final db = await database;
    final whereParts = <String>[];
    final args = <Object?>[];
    if (startDate != null) {
      whereParts.add('$colDate >= ?');
      args.add(startDate);
    }
    if (endDate != null) {
      whereParts.add('$colDate <= ?');
      args.add(endDate);
    }
    return db.query(
      tableDailyAppUsage,
      where: whereParts.isEmpty ? null : whereParts.join(' AND '),
      whereArgs: args.isEmpty ? null : args,
      orderBy: '$colDate ASC, $colMinutesSpent DESC',
    );
  }

  Future<void> saveDailyBudgetSnapshot({
    required String date,
    required bool committed,
    required bool weekendMode,
    required Map<String, int> allocations,
    DateTime? committedAt,
  }) async {
    final db = await database;
    await db.insert(
      tableDailyBudgetSnapshots,
      {
        colDate: date,
        colCommitted: committed ? 1 : 0,
        colWeekendMode: weekendMode ? 1 : 0,
        colAllocationsJson: jsonEncode(allocations),
        colCommittedAt: committed ? (committedAt ?? DateTime.now()).toIso8601String() : null,
        colUpdatedAt: DateTime.now().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<Map<String, dynamic>>> getDailyBudgetSnapshots({
    String? startDate,
  }) async {
    final db = await database;
    return db.query(
      tableDailyBudgetSnapshots,
      where: startDate != null ? '$colDate >= ?' : null,
      whereArgs: startDate != null ? [startDate] : null,
      orderBy: '$colDate ASC',
    );
  }

  Future<void> saveRiskPredictionLog({
    required String id,
    required String date,
    required String category,
    required String riskLevel,
    double? riskScore,
    bool coldStartFallback = false,
    int? projectedMinutes,
    int? baselineMinutes,
    int? budgetMinutes,
    double? burnRateMph,
    String? reasoningText,
    String? drivingFactor,
    String? suggestionId,
    String? suggestionText,
    required DateTime predictedAt,
  }) async {
    final db = await database;
    await db.insert(
      tableRiskPredictionsLog,
      {
        colId: id,
        colDate: date,
        colCategory: category,
        colRiskLevel: riskLevel,
        colRiskScore: riskScore,
        colColdStartFallback: coldStartFallback ? 1 : 0,
        colProjectedMinutes: projectedMinutes,
        colBaselineMinutes: baselineMinutes,
        colBudgetMinutes: budgetMinutes,
        colBurnRateMph: burnRateMph,
        colReasoningText: reasoningText,
        colDrivingFactor: drivingFactor,
        colSuggestionId: suggestionId,
        colSuggestionText: suggestionText,
        colPredictedAt: predictedAt.toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<Map<String, dynamic>>> getRiskPredictionLogs({
    String? startDate,
  }) async {
    final db = await database;
    return db.query(
      tableRiskPredictionsLog,
      where: startDate != null ? '$colDate >= ?' : null,
      whereArgs: startDate != null ? [startDate] : null,
      orderBy: '$colPredictedAt ASC',
    );
  }

  Future<List<Map<String, dynamic>>> getAllDailyUsage({
    String? startDate,
  }) async {
    final db = await database;
    return db.query(
      tableDailyUsage,
      where: startDate != null ? '$colDate >= ?' : null,
      whereArgs: startDate != null ? [startDate] : null,
      orderBy: '$colDate ASC, $colCategory ASC',
    );
  }

  Future<List<Map<String, dynamic>>> getAllHourlyUsage({
    String? startDate,
  }) async {
    final db = await database;
    return db.query(
      tableHourlyUsage,
      where: startDate != null ? '$colDate >= ?' : null,
      whereArgs: startDate != null ? [startDate] : null,
      orderBy: '$colDate ASC, $colHour ASC',
    );
  }

  Future<List<Map<String, dynamic>>> getAllContentSessions({
    String? startDate,
  }) async {
    final db = await database;
    return db.query(
      tableContentSessions,
      where: startDate != null ? '$colDate >= ?' : null,
      whereArgs: startDate != null ? [startDate] : null,
      orderBy: '$colStartTs ASC',
    );
  }

  Future<List<Map<String, dynamic>>> getAllFocusSessions({
    String? startDate,
  }) async {
    final db = await database;
    return db.query(
      tableFocusSessions,
      where: startDate != null ? '$colDate >= ?' : null,
      whereArgs: startDate != null ? [startDate] : null,
      orderBy: '$colDate ASC, $colCompletedAt ASC',
    );
  }

  Future<List<Map<String, dynamic>>> getAllNudgeEvents({
    String? startDate,
  }) async {
    final db = await database;
    final rows = await db.query(
      tableNudgeEvents,
      orderBy: 'delivered_at ASC',
    );
    if (startDate == null) return rows;
    return rows.where((r) {
      final ts = r['delivered_at'] as String?;
      if (ts == null) return false;
      final parsed = DateTime.tryParse(ts);
      if (parsed == null) return false;
      return BudgetRulesService.dateKey(parsed).compareTo(startDate) >= 0;
    }).toList();
  }

  Future<List<Map<String, dynamic>>> getSuggestionHistoryAll({
    String? startDate,
  }) async {
    final db = await database;
    final rows = await db.query(
      tableSuggestionHistory,
      orderBy: '$colShownAt ASC, $colId ASC',
    );
    if (startDate == null) return rows;
    return rows.where((r) {
      final ts = r[colShownAt] as String?;
      if (ts == null) return false;
      final parsed = DateTime.tryParse(ts);
      if (parsed == null) return false;
      return BudgetRulesService.dateKey(parsed).compareTo(startDate) >= 0;
    }).toList();
  }

  Future<List<Map<String, dynamic>>> getAllCorrectionRows() async {
    final db = await database;
    return db.query(tableCorrections, orderBy: '$colPackageId ASC');
  }

  Future<List<Map<String, dynamic>>> getAllContentOverrideRows() async {
    final db = await database;
    return db.query(tableContentOverrides, orderBy: '$colOverrideKey ASC');
  }

  /// Apply a normalized Export Schema 2.0.0 payload atomically inside a
  /// single SQLite transaction, preserving idempotence on autoincrement tables.
  Future<int> applyNormalizedV2Import(Map<String, dynamic> doc) async {
    final db = await database;
    int applied = 0;

    List<Map<String, dynamic>> castList(dynamic raw) {
      if (raw is! List) return const [];
      return raw
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    }

    await db.transaction((txn) async {
      final existingFocusKeys = <String>{};
      for (final r in await txn.query(tableFocusSessions)) {
        existingFocusKeys.add(
          '${r[colDate]}|${r[colCategory]}|${r[colCompletedAt]}',
        );
      }
      final existingContentKeys = <String>{};
      for (final r in await txn.query(tableContentSessions)) {
        existingContentKeys.add(
          '${r[colDate]}|${r[colPackageId]}|${r[colStartTs]}',
        );
      }
      final existingSuggestionKeys = <String>{};
      for (final r in await txn.query(tableSuggestionHistory)) {
        existingSuggestionKeys.add(
          '${r[colCategory]}|${r[colSuggestionId]}|${r[colShownAt]}',
        );
      }

      final batch = txn.batch();

      // 1. Daily summary -> daily_usage + daily_budget_snapshots
      for (final day in castList(doc['daily_summary'])) {
        final date = day['date']?.toString() ?? '';
        if (date.isEmpty) continue;
        final dow = (day['day_of_week_number'] as num?)?.toInt() ??
            DateTime.tryParse(date)?.weekday ??
            1;
        final isOutlier = (day['is_outlier'] as bool? ?? false) ? 1 : 0;
        final snapAlloc = <String, int>{};

        for (final cat in castList(day['categories'])) {
          final catId = cat['category_id']?.toString() ?? '';
          if (catId.isEmpty) continue;
          final spent = (cat['minutes_spent'] as num?)?.toInt() ?? 0;
          final budget = (cat['budget_minutes'] as num?)?.toInt() ??
              (BudgetRulesService.defaultAllocations[catId] ?? 60);
          snapAlloc[catId] = budget;
          batch.insert(
            tableDailyUsage,
            {
              colDate: date,
              colCategory: catId,
              colMinutesSpent: spent,
              colDayOfWeek: dow,
              colIsOutlier: isOutlier,
            },
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
          applied++;
        }

        if (snapAlloc.isNotEmpty) {
          batch.insert(
            tableDailyBudgetSnapshots,
            {
              colDate: date,
              colCommitted: (day['budget_committed'] as bool? ?? false) ? 1 : 0,
              colWeekendMode: (day['is_weekend'] as bool? ?? false) ? 1 : 0,
              colAllocationsJson: jsonEncode(snapAlloc),
              colCommittedAt: null,
              colUpdatedAt: DateTime.now().toIso8601String(),
            },
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
      }

      // 2. Category corrections & content overrides
      for (final c in castList(doc['category_corrections'])) {
        final pkg = c['package_id']?.toString() ?? '';
        final catId = c['category_id']?.toString() ?? '';
        final type = c['correction_type']?.toString() ?? 'app_package';
        final ts = c['corrected_at_iso']?.toString() ??
            DateTime.now().toIso8601String();
        if (pkg.isEmpty || catId.isEmpty) continue;
        if (type == 'content_override') {
          batch.insert(
            tableContentOverrides,
            {
              colOverrideKey: pkg,
              colCategory: catId,
              colUpdatedAt: ts,
            },
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        } else {
          batch.insert(
            tableCorrections,
            {
              colPackageId: pkg,
              colCategory: catId,
              colCorrectedAt: ts,
            },
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
        applied++;
      }

      // 3. Hourly usage
      for (final h in castList(doc['hourly_usage'])) {
        final date = h['date']?.toString() ?? '';
        final pkg = h['package_id']?.toString() ?? '';
        if (date.isEmpty || pkg.isEmpty) continue;
        batch.insert(
          tableHourlyUsage,
          {
            colDate: date,
            colHour: (h['hour_of_day'] as num?)?.toInt() ?? 0,
            colCategory: h['category_id']?.toString() ?? 'utility',
            colPackageId: pkg,
            colMinutes: (h['minutes_spent'] as num?)?.toInt() ?? 0,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        applied++;
      }

      // 4. App usage
      for (final a in castList(doc['app_usage'])) {
        final date = a['date']?.toString() ?? '';
        final pkg = a['package_id']?.toString() ?? '';
        if (date.isEmpty || pkg.isEmpty) continue;
        batch.insert(
          tableDailyAppUsage,
          {
            colDate: date,
            colPackageId: pkg,
            colAppName: a['app_label']?.toString() ?? pkg,
            colCategory: a['assigned_category_id']?.toString() ?? 'utility',
            colCategorySource:
                a['category_source']?.toString() ?? 'heuristic',
            colConfidence: (a['confidence_score'] as num?)?.toDouble() ?? 0.5,
            colMinutesSpent: (a['minutes_spent'] as num?)?.toInt() ?? 0,
            colIsContentSplit:
                (a['is_content_split'] as bool? ?? false) ? 1 : 0,
            colSplitSummary: null,
            colLastUsedAt: null,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        applied++;
      }

      // 5. Content sessions
      for (final cs in castList(doc['content_sessions'])) {
        final date = cs['date']?.toString() ?? '';
        final pkg = cs['package_id']?.toString() ?? '';
        final startDt =
            DateTime.tryParse(cs['start_timestamp_iso']?.toString() ?? '');
        final endDt =
            DateTime.tryParse(cs['end_timestamp_iso']?.toString() ?? '');
        if (date.isEmpty || pkg.isEmpty || startDt == null) continue;
        final startMs = startDt.millisecondsSinceEpoch;
        final endMs = (endDt ?? startDt).millisecondsSinceEpoch;
        final key = '$date|$pkg|$startMs';
        if (existingContentKeys.contains(key)) continue;
        existingContentKeys.add(key);
        batch.insert(tableContentSessions, {
          colDate: date,
          colPackageId: pkg,
          colSource: cs['source']?.toString() ?? 'browser',
          colDomain: cs['domain']?.toString() ?? '',
          colCategory: cs['category_id']?.toString() ?? 'utility',
          colContentType: cs['content_type']?.toString() ?? 'general',
          colStartTs: startMs,
          colEndTs: endMs,
          colConfidence: (cs['confidence_score'] as num?)?.toDouble() ?? 0.6,
        });
        applied++;
      }

      // 6. Focus sessions
      for (final fs in castList(doc['focus_sessions'])) {
        final date = fs['date']?.toString() ?? '';
        final catId = fs['category_id']?.toString() ?? 'deep_work';
        final endIso = fs['end_timestamp_iso']?.toString() ?? '';
        if (date.isEmpty || endIso.isEmpty) continue;
        final key = '$date|$catId|$endIso';
        if (existingFocusKeys.contains(key)) continue;
        existingFocusKeys.add(key);
        batch.insert(tableFocusSessions, {
          colDate: date,
          colCategory: catId,
          colMinutes: (fs['actual_minutes'] as num?)?.toInt() ?? 0,
          colCompletedAt: endIso,
          colStartTs: fs['start_timestamp_iso']?.toString(),
          colEndTs: endIso,
          colPlannedMinutes: (fs['planned_minutes'] as num?)?.toInt() ?? 0,
          colCompleted: (fs['completed'] as bool? ?? true) ? 1 : 0,
        });
        applied++;
      }

      // 7. Nudge events
      for (final ne in castList(doc['nudge_events'])) {
        final id = ne['id']?.toString() ?? '';
        if (id.isEmpty) continue;
        batch.insert(
          tableNudgeEvents,
          {
            colId: id,
            'trigger': ne['type']?.toString() ?? 'overspend',
            'category_id': ne['category_id']?.toString() ?? 'social',
            'overspend_minutes':
                (ne['overspend_minutes'] as num?)?.toInt() ?? 0,
            'severity': ne['severity']?.toString() ?? 'soft',
            'equivalent_activity':
                (ne['equivalent_activity']?.toString().isNotEmpty == true)
                    ? ne['equivalent_activity'].toString()
                    : null,
            'delivered_at': ne['timestamp_iso']?.toString() ??
                DateTime.now().toIso8601String(),
            colUserAction: (ne['user_action']?.toString() == 'ignored')
                ? null
                : ne['user_action']?.toString(),
            colRiskLevel: ne['risk_level']?.toString(),
            colReasoningText: ne['reasoning_text']?.toString(),
            colSuggestionId: ne['suggestion_id']?.toString(),
            colPackageId: ne['package_id']?.toString(),
            colDurationSeconds: (ne['duration_seconds'] as num?)?.toInt(),
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        applied++;
      }

      // 8. Risk predictions
      for (final rp in castList(doc['risk_predictions'])) {
        final id = rp['id']?.toString() ?? '';
        if (id.isEmpty) continue;
        batch.insert(
          tableRiskPredictionsLog,
          {
            colId: id,
            colDate: rp['date']?.toString() ?? '',
            colCategory: rp['category_id']?.toString() ?? 'social',
            colRiskLevel: rp['risk_level']?.toString() ?? 'low',
            colRiskScore: (rp['risk_score'] as num?)?.toDouble(),
            colColdStartFallback:
                (rp['cold_start_fallback_used'] as bool? ?? false) ? 1 : 0,
            colProjectedMinutes:
                (rp['projected_total_minutes'] as num?)?.toInt(),
            colBaselineMinutes:
                (rp['ema_baseline_minutes'] as num?)?.toInt(),
            colBudgetMinutes: (rp['budget_minutes'] as num?)?.toInt(),
            colBurnRateMph:
                (rp['burn_rate_minutes_per_hour'] as num?)?.toDouble(),
            colReasoningText: rp['reasoning_text']?.toString(),
            colDrivingFactor: null,
            colSuggestionId: rp['suggestion_id']?.toString(),
            colSuggestionText: rp['suggestion_text']?.toString(),
            colPredictedAt: rp['timestamp_iso']?.toString() ??
                DateTime.now().toIso8601String(),
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        applied++;
      }

      // 9. Suggestion history
      for (final sh in castList(doc['suggestion_history'])) {
        final catId = sh['category_id']?.toString() ?? 'social';
        final sugId = sh['suggestion_id']?.toString() ?? '';
        final shownIso = sh['shown_at_iso']?.toString() ?? '';
        if (sugId.isEmpty || shownIso.isEmpty) continue;
        final key = '$catId|$sugId|$shownIso';
        if (existingSuggestionKeys.contains(key)) continue;
        existingSuggestionKeys.add(key);
        batch.insert(tableSuggestionHistory, {
          colCategory: catId,
          colSuggestionId: sugId,
          colSuggestionText: sh['suggestion_text']?.toString(),
          colShownAt: shownIso,
          colUserAction: (sh['user_action']?.toString() == 'none')
              ? null
              : sh['user_action']?.toString(),
        });
        applied++;
      }

      // 10. Allowed apps rules (never downgrades an existing locked system entry)
      final existingAllowed = <String, String>{};
      for (final r in await txn.query(tableAllowedApps)) {
        final pkg = r[colPackageId]?.toString() ?? '';
        final src = r[colSource]?.toString() ?? 'user';
        if (pkg.isNotEmpty) existingAllowed[pkg] = src;
      }
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      for (final raw in castList(doc['allowed_apps'])) {
        final pkg = raw['package_id']?.toString().trim() ?? '';
        if (pkg.isEmpty) continue;
        final incomingSource = raw['source']?.toString() ?? 'user';
        if (existingAllowed[pkg] == 'system' && incomingSource != 'system') {
          continue;
        }
        final modeStr = raw['mode']?.toString() ?? 'always';
        final focusBool = (raw['focus_only'] as bool? ?? false) ||
            modeStr == 'focus_only';
        final effIso = raw['effective_from_iso']?.toString();
        final effDt = (effIso != null && effIso.isNotEmpty)
            ? DateTime.tryParse(effIso)
            : null;
        final createdDt =
            DateTime.tryParse(raw['created_at_iso']?.toString() ?? '');
        final updatedDt =
            DateTime.tryParse(raw['updated_at_iso']?.toString() ?? '');
        final dailyLimit = (raw['daily_allowance_minutes'] as num?)?.toInt();

        batch.insert(
          tableAllowedApps,
          {
            colPackageId: pkg,
            colMode: modeStr,
            colSource: incomingSource,
            colReason: raw['reason']?.toString() ?? '',
            colExcludeFromBudget:
                (raw['exclude_from_budget'] as bool? ?? false) ? 1 : 0,
            colDailyAllowanceMinutes:
                (dailyLimit != null && dailyLimit > 0) ? dailyLimit : null,
            colFocusOnly: focusBool ? 1 : 0,
            colEffectiveFrom: effDt?.millisecondsSinceEpoch ?? 0,
            colCreatedAt: createdDt?.millisecondsSinceEpoch ?? nowMs,
            colUpdatedAt: updatedDt?.millisecondsSinceEpoch ?? nowMs,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        applied++;
      }

      // 11. Protection events audit trail
      for (final pe in castList(doc['protection_events'])) {
        final id = pe['id']?.toString() ?? '';
        final feature = pe['feature']?.toString() ?? '';
        if (id.isEmpty || feature.isEmpty) continue;
        final tsDt =
            DateTime.tryParse(pe['timestamp_iso']?.toString() ?? '') ??
                DateTime.now();
        batch.insert(
          tableProtectionEvents,
          {
            colId: id,
            colTsMs: tsDt.millisecondsSinceEpoch,
            colDate: pe['date']?.toString() ??
                tsDt.toIso8601String().substring(0, 10),
            colFeature: feature,
            colFromState: pe['from_state']?.toString() ?? 'on',
            colToState: pe['to_state']?.toString() ?? 'off',
            colSource: pe['source']?.toString() ?? 'user_toggle',
            colNote: pe['note']?.toString(),
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        applied++;
      }

      await batch.commit(noResult: true);
    });

    _correctionsCache = null;
    _usageByDateCache.clear();
    return applied;
  }

  // ── Backup & Restore ────────────────────────────────────────────

  Future<String> exportDatabase({Map<String, int>? budgetAllocations}) async {
    final db = await database;

    final usageRows = await db.query(tableDailyUsage);
    final correctionRows = await db.query(tableCorrections);
    final hourlyRows = await db.query(tableHourlyUsage);
    final overrideRows = await db.query(tableContentOverrides);
    final focusRows = await db.query(tableFocusSessions);
    final nudgeRows = await db.query(tableNudgeEvents);
    final protectionRows = await db.query(tableProtectionEvents);

    final export = <String, dynamic>{
      'exported_at': DateTime.now().toIso8601String(),
      'schema_version': _dbVersion,
      'daily_usage': usageRows,
      'corrections': correctionRows,
      'hourly_usage': hourlyRows,
      'content_overrides': overrideRows,
      'focus_sessions': focusRows,
      'nudge_events': nudgeRows,
      'protection_events': protectionRows,
      'budgets': ?budgetAllocations,
    };

    return const JsonEncoder.withIndent('  ').convert(export);
  }

  Future<ImportResult> importDatabase(String jsonStr) async {
    final db = await database;
    late final Map<String, dynamic> data;

    try {
      data = jsonDecode(jsonStr) as Map<String, dynamic>;
    } catch (_) {
      return const ImportResult(success: false, message: 'Invalid JSON file.');
    }

    if (!data.containsKey('daily_usage') || !data.containsKey('corrections')) {
      return const ImportResult(
        success: false,
        message: 'File is missing required tables.',
      );
    }

    // Validate optional budgets block against v1.1 limits (10h/4h/24h)
    Map<String, int>? validatedBudgets;
    if (data.containsKey('budgets') && data['budgets'] is Map) {
      final rawBudgets = Map<String, dynamic>.from(data['budgets'] as Map);
      final parsed = <String, int>{};
      for (final catId in BudgetRulesService.defaultAllocations.keys) {
        final v = rawBudgets[catId];
        if (v is! num) {
          return ImportResult(
            success: false,
            message: 'Invalid budget entry for $catId.',
          );
        }
        parsed[catId] = v.round();
      }
      final check = BudgetRulesService.validateAllocations(parsed);
      if (!check.isValid) {
        return ImportResult(
          success: false,
          message: check.errorMessage ?? 'Imported budgets fail validation.',
        );
      }
      validatedBudgets = parsed;
    }

    final batch = db.batch();
    int usageCount = 0;
    int correctionCount = 0;

    for (final raw in (data['daily_usage'] as List)) {
      final row = Map<String, dynamic>.from(raw as Map)..remove(colId);
      batch.insert(
        tableDailyUsage,
        row,
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
      usageCount++;
    }

    for (final raw in (data['corrections'] as List)) {
      final row = Map<String, dynamic>.from(raw as Map);
      batch.insert(
        tableCorrections,
        row,
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      correctionCount++;
    }

    if (data['hourly_usage'] is List) {
      for (final raw in (data['hourly_usage'] as List)) {
        final row = Map<String, dynamic>.from(raw as Map)..remove(colId);
        batch.insert(
          tableHourlyUsage,
          row,
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
    }

    if (data['content_overrides'] is List) {
      for (final raw in (data['content_overrides'] as List)) {
        final row = Map<String, dynamic>.from(raw as Map);
        batch.insert(
          tableContentOverrides,
          row,
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    }

    if (data['focus_sessions'] is List) {
      for (final raw in (data['focus_sessions'] as List)) {
        final row = Map<String, dynamic>.from(raw as Map)..remove(colId);
        batch.insert(
          tableFocusSessions,
          row,
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
    }

    if (data['protection_events'] is List) {
      for (final raw in (data['protection_events'] as List)) {
        final row = Map<String, dynamic>.from(raw as Map);
        batch.insert(
          tableProtectionEvents,
          row,
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    }

    await batch.commit(noResult: true);
    _correctionsCache = null;
    _usageByDateCache.clear();

    return ImportResult(
      success: true,
      message:
          'Imported $usageCount usage rows and $correctionCount corrections.',
      importedBudgets: validatedBudgets,
    );
  }

  // ── Utilities ───────────────────────────────────────────────────

  Future<void> clearAllData() async {
    final db = await database;
    final batch = db.batch();
    batch.delete(tableDailyUsage);
    batch.delete(tableCorrections);
    batch.delete(tableSuggestionHistory);
    batch.delete(tableHourlyUsage);
    batch.delete(tableContentSessions);
    batch.delete(tableContentOverrides);
    batch.delete(tableFocusSessions);
    batch.delete(tableNudgeEvents);
    batch.delete(tableDailyAppUsage);
    batch.delete(tableDailyBudgetSnapshots);
    batch.delete(tableRiskPredictionsLog);
    batch.delete(tableAllowedApps);
    batch.delete(tableAllowedAppHistory);
    batch.delete(tableAllowedSuggestionDismissals);
    await batch.commit(noResult: true);
    _correctionsCache = null;
    _usageByDateCache.clear();
  }

  // ── Allowed Apps (SQLite v6) ────────────────────────────────────

  static const String _kLegacyExemptPackages = 'enforcement_exempt_packages_v1';
  static const String _kLegacyMigratedFlag = 'allowed_legacy_migrated_v6';

  /// One-time non-destructive migration from pre-v1.5 SharedPreferences list
  /// (`enforcement_exempt_packages_v1`, JSON array or StringList) into `allowed_apps`.
  Future<int> migrateLegacyAllowlistIfNeeded(SharedPreferences prefs) async {
    if (prefs.getBool(_kLegacyMigratedFlag) == true) return 0;
    final rawObj = prefs.get(_kLegacyExemptPackages);
    final items = <String>[];
    if (rawObj is String && rawObj.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawObj);
        if (decoded is List) {
          for (final item in decoded) {
            items.add(item.toString());
          }
        }
      } catch (_) {}
    } else if (rawObj is List) {
      for (final item in rawObj) {
        items.add(item.toString());
      }
    }
    final db = await database;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    int migrated = 0;

    await db.transaction((txn) async {
      for (final item in items) {
        final pkg = item.trim();
        if (pkg.isEmpty) continue;
        final inserted = await txn.insert(
          tableAllowedApps,
          AllowedAppRule(
            packageId: pkg,
            mode: AllowedAppMode.always,
            source: AllowedAppSource.user,
            reason: 'Migrated from allowlist',
            excludeFromBudget: false,
            dailyAllowanceMinutes: null,
            focusOnly: false,
            effectiveFromMs: 0,
            createdAtMs: nowMs,
            updatedAtMs: nowMs,
          ).toDbMap(),
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
        if (inserted > 0) migrated++;
      }
    });
    await prefs.setBool(_kLegacyMigratedFlag, true);
    return migrated;
  }

  Future<List<AllowedAppRule>> getAllowedApps() async {
    final db = await database;
    final rows = await db.query(tableAllowedApps, orderBy: '$colUpdatedAt DESC');
    return rows.map(AllowedAppRule.fromDbMap).toList();
  }

  Future<void> upsertAllowedApp(AllowedAppRule rule) async {
    final db = await database;
    await db.insert(
      tableAllowedApps,
      rule.toDbMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> upsertAllowedAppsBatch(List<AllowedAppRule> rules) async {
    if (rules.isEmpty) return;
    final db = await database;
    final batch = db.batch();
    for (final rule in rules) {
      batch.insert(
        tableAllowedApps,
        rule.toDbMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  Future<void> deleteAllowedApp(String packageId) async {
    final db = await database;
    await db.delete(
      tableAllowedApps,
      where: '$colPackageId = ?',
      whereArgs: [packageId],
    );
  }

  Future<void> deleteAllowedAppsBatch(List<String> packageIds) async {
    if (packageIds.isEmpty) return;
    final db = await database;
    final batch = db.batch();
    for (final pkg in packageIds) {
      batch.delete(
        tableAllowedApps,
        where: '$colPackageId = ?',
        whereArgs: [pkg],
      );
    }
    await batch.commit(noResult: true);
  }

  Future<void> recordAllowedHistory(
    AllowedAppRule rule, {
    required bool userRemoved,
    required int nowMs,
  }) async {
    final db = await database;
    final map = rule.toDbMap()
      ..[colUserRemoved] = userRemoved ? 1 : 0
      ..[colRemovedAtMs] = nowMs;
    await db.insert(
      tableAllowedAppHistory,
      map,
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<({AllowedAppRule rule, bool userRemoved, int removedAtMs})>>
      getRestorableHistoryWithinDays(
    Iterable<String> packageIds, {
    required int nowMs,
    int maxAgeDays = 30,
  }) async {
    final ids = packageIds.where((e) => e.isNotEmpty).toList();
    if (ids.isEmpty) return const [];
    final db = await database;
    final cutoff = nowMs - maxAgeDays * Duration.millisecondsPerDay;
    final rows = await db.query(
      tableAllowedAppHistory,
      where: '$colRemovedAtMs >= ?',
      whereArgs: [cutoff],
    );
    final idSet = ids.toSet();
    final out = <({AllowedAppRule rule, bool userRemoved, int removedAtMs})>[];
    for (final r in rows) {
      final pkg = (r[colPackageId] ?? '').toString();
      if (!idSet.contains(pkg)) continue;
      out.add((
        rule: AllowedAppRule.fromDbMap(r),
        userRemoved: ((r[colUserRemoved] as num?)?.toInt() ?? 0) == 1,
        removedAtMs: (r[colRemovedAtMs] as num?)?.toInt() ?? 0,
      ));
    }
    return out;
  }

  Future<void> deleteAllowedHistoryPackages(List<String> packageIds) async {
    if (packageIds.isEmpty) return;
    final db = await database;
    final batch = db.batch();
    for (final pkg in packageIds) {
      batch.delete(
        tableAllowedAppHistory,
        where: '$colPackageId = ?',
        whereArgs: [pkg],
      );
    }
    await batch.commit(noResult: true);
  }

  Future<void> dismissAllowedSuggestion(String packageId, int nowMs) async {
    final db = await database;
    await db.insert(
      tableAllowedSuggestionDismissals,
      {
        colPackageId: packageId,
        colDismissedAtMs: nowMs,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> clearSuggestionDismissal(String packageId) async {
    final db = await database;
    await db.delete(
      tableAllowedSuggestionDismissals,
      where: '$colPackageId = ?',
      whereArgs: [packageId],
    );
  }

  Future<Map<String, int>> getDismissedSuggestionsWithinDays({
    required int nowMs,
    int maxAgeDays = 30,
  }) async {
    final db = await database;
    final cutoff = nowMs - maxAgeDays * Duration.millisecondsPerDay;
    final rows = await db.query(
      tableAllowedSuggestionDismissals,
      where: '$colDismissedAtMs >= ?',
      whereArgs: [cutoff],
    );
    return {
      for (final r in rows)
        (r[colPackageId] ?? '').toString():
            (r[colDismissedAtMs] as num?)?.toInt() ?? 0,
    };
  }

  /// Syncs a compatible flat exempt list (JSON string) into SharedPreferences
  /// matching [EnforcementSnapshotService.kExemptPackages].
  Future<void> mirrorFlatAllowlistToPrefs(SharedPreferences prefs) async {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final rules = await getAllowedApps();
    final activeAlways = rules
        .where((r) =>
            r.isActiveAt(nowMs) &&
            r.mode == AllowedAppMode.always &&
            !r.focusOnly)
        .map((r) => r.packageId)
        .toSet()
        .toList()
      ..sort();
    await prefs.setString(_kLegacyExemptPackages, jsonEncode(activeAlways));
  }

  Future<List<({String packageId, String appName})>>
      getAutoCategorizedAppPackages() async {
    final db = await database;
    final rows = await db.rawQuery('''
      SELECT $colPackageId, MAX($colAppName) AS $colAppName
      FROM $tableDailyAppUsage
      WHERE $colPackageId NOT IN (SELECT $colPackageId FROM $tableCorrections)
        AND $colCategorySource != 'user_correction'
      GROUP BY $colPackageId
    ''');
    return rows
        .map((r) => (
              packageId: (r[colPackageId] as String?) ?? '',
              appName: (r[colAppName] as String?) ?? '',
            ))
        .where((e) => e.packageId.isNotEmpty)
        .toList();
  }

  /// Updates non-user-corrected rows in `daily_app_usage` after a categorizer upgrade.
  Future<int> updateAutoCategorizedPackages(
    Map<String, ({String category, String source, double confidence})> updates,
  ) async {
    if (updates.isEmpty) return 0;
    final db = await database;
    int updated = 0;
    await db.transaction((txn) async {
      for (final entry in updates.entries) {
        final count = await txn.rawUpdate('''
          UPDATE $tableDailyAppUsage
          SET $colCategory = ?, $colCategorySource = ?, $colConfidence = ?
          WHERE $colPackageId = ?
            AND $colPackageId NOT IN (SELECT $colPackageId FROM $tableCorrections)
            AND $colCategorySource != 'user_correction'
        ''', [
          entry.value.category,
          entry.value.source,
          entry.value.confidence,
          entry.key,
        ]);
        if (count > 0) updated++;
      }
    });
    if (updated > 0) _usageByDateCache.clear();
    return updated;
  }

  Future<int> totalDaysRecorded() async {
    final db = await database;
    final result = await db.rawQuery(
      'SELECT COUNT(DISTINCT $colDate) AS cnt FROM $tableDailyUsage',
    );
    return (result.first['cnt'] as int?) ?? 0;
  }

  Future<void> close() async {
    _correctionsCache = null;
    _usageByDateCache.clear();
    await _db?.close();
    _db = null;
  }
}

class ImportResult {
  final bool success;
  final String message;
  final Map<String, int>? importedBudgets;

  const ImportResult({
    required this.success,
    required this.message,
    this.importedBudgets,
  });
}

final localDbServiceProvider = Provider<LocalDbService>((ref) {
  final service = LocalDbService();
  ref.onDispose(service.close);
  return service;
});
