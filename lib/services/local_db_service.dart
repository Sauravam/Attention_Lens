import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

/// Local SQLite database service — the single source of truth for all
/// on-device user history and app-category corrections.
///
/// Schema v1:
///   Table [tableDailyUsage]   — one row per (date × category), tracks
///                               minutes spent and whether the day was
///                               marked as an outlier (sick day, travel, etc.)
///   Table [tableCorrections]  — persists user's manual app→category overrides,
///                               used as ground-truth before TFLite inference.
///
/// No data ever leaves the device — 100% offline, zero cloud cost.
class LocalDbService {
  static const String _dbName = 'attention_lens.db';
  static const int _dbVersion = 1;

  // ── Table & column names ────────────────────────────────────────
  static const String tableDailyUsage = 'daily_usage';
  static const String tableCorrections = 'app_category_corrections';

  static const String colId = 'id';
  static const String colDate = 'date';
  static const String colCategory = 'category';
  static const String colMinutesSpent = 'minutes_spent';
  static const String colDayOfWeek = 'day_of_week';
  static const String colIsOutlier = 'is_outlier';
  static const String colPackageId = 'package_id';
  static const String colCorrectedAt = 'corrected_at';

  Database? _db;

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
      onCreate: _onCreate,
      onUpgrade: _onUpgrade,
    );
  }

  Future<void> _onCreate(Database db, int version) async {
    // ── Table 1: daily_usage ──────────────────────────────────────
    // Stores the minutes a user spent in each category for every calendar day.
    // UNIQUE(date, category) means we can safely upsert (ConflictAlgorithm.replace).
    // is_outlier = 1 means the EMA engine skips this row (sick day / travel / holiday).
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

    // Index: EMA queries filter heavily on day_of_week + category.
    await db.execute('''
      CREATE INDEX idx_usage_dow_cat
        ON $tableDailyUsage ($colDayOfWeek, $colCategory)
    ''');

    // Index: Quick lookup by date for today's sync.
    await db.execute('''
      CREATE INDEX idx_usage_date
        ON $tableDailyUsage ($colDate)
    ''');

    // ── Table 2: app_category_corrections ────────────────────────
    // User's manual overrides. package_id is the PRIMARY KEY so the latest
    // correction for any app replaces the previous one automatically.
    await db.execute('''
      CREATE TABLE $tableCorrections (
        $colPackageId  TEXT PRIMARY KEY,
        $colCategory   TEXT NOT NULL,
        $colCorrectedAt TEXT NOT NULL
      )
    ''');
  }

  /// Schema migrations. Add cases here as the DB version increments.
  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    // Example of a future migration:
    // if (oldVersion < 2) {
    //   await db.execute('ALTER TABLE $tableDailyUsage ADD COLUMN notes TEXT');
    // }
  }

  // ── Daily Usage ─────────────────────────────────────────────────

  /// Upsert today's per-category minutes from Android UsageStatsManager.
  ///
  /// [date]            — ISO-8601 date string: e.g. '2026-08-02'
  /// [categoryMinutes] — Map of categoryId → minutes spent today
  Future<void> saveDailyUsage(
    String date,
    Map<String, int> categoryMinutes,
  ) async {
    final db = await database;
    final dayOfWeek = DateTime.parse(date).weekday; // 1 = Mon … 7 = Sun

    final batch = db.batch();
    for (final entry in categoryMinutes.entries) {
      batch.insert(
        tableDailyUsage,
        {
          colDate: date,
          colCategory: entry.key,
          colMinutesSpent: entry.value,
          colDayOfWeek: dayOfWeek,
          colIsOutlier: 0,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  /// Return all rows from the last 30 days, ordered newest first.
  /// The EMA engine calls this to build its baseline.
  Future<List<Map<String, dynamic>>> getLast30Days() async {
    final db = await database;
    final cutoff = DateTime.now()
        .subtract(const Duration(days: 30))
        .toIso8601String()
        .substring(0, 10); // 'YYYY-MM-DD'

    return db.query(
      tableDailyUsage,
      where: '$colDate >= ?',
      whereArgs: [cutoff],
      orderBy: '$colDate DESC',
    );
  }

  /// Return the last N rows for a specific [category] and [dayOfWeek],
  /// excluding outlier days. Used by the EMA engine.
  ///
  /// [dayOfWeek] — 1 (Monday) … 7 (Sunday)
  Future<List<Map<String, dynamic>>> getHistoricalForCategory({
    required String category,
    required int dayOfWeek,
    int limit = 30,
  }) async {
    final db = await database;
    return db.query(
      tableDailyUsage,
      where:
          '$colCategory = ? AND $colDayOfWeek = ? AND $colIsOutlier = 0',
      whereArgs: [category, dayOfWeek],
      orderBy: '$colDate DESC',
      limit: limit,
    );
  }

  /// Get today's usage as a map of categoryId → minutesSpent.
  Future<Map<String, int>> getTodayUsage() async {
    final db = await database;
    final today = DateTime.now().toIso8601String().substring(0, 10);
    final rows = await db.query(
      tableDailyUsage,
      where: '$colDate = ?',
      whereArgs: [today],
    );
    return {
      for (final row in rows)
        row[colCategory] as String: row[colMinutesSpent] as int,
    };
  }

  /// Mark every row for [date] as an outlier (or clear the flag).
  /// Outlier days are excluded from EMA baseline calculation.
  ///
  /// Useful for: sick days, travel, holidays, special events.
  Future<void> markDayAsOutlier(String date, {required bool isOutlier}) async {
    final db = await database;
    await db.update(
      tableDailyUsage,
      {colIsOutlier: isOutlier ? 1 : 0},
      where: '$colDate = ?',
      whereArgs: [date],
    );
  }

  /// Check whether [date] is marked as an outlier.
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

  // ── App → Category Corrections ──────────────────────────────────

  /// Persist a user's manual category assignment for [packageId].
  /// This is used as hard ground-truth — it always overrides the TFLite model.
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
  }

  /// Delete a correction (e.g. user wants to re-categorize from scratch).
  Future<void> deleteCorrection(String packageId) async {
    final db = await database;
    await db.delete(
      tableCorrections,
      where: '$colPackageId = ?',
      whereArgs: [packageId],
    );
  }

  /// Return all user corrections as a `Map<packageId, category>`.
  /// Called at startup by AutoCategorizationService to warm its override cache.
  Future<Map<String, String>> getCorrections() async {
    final db = await database;
    final rows = await db.query(tableCorrections);
    return {
      for (final row in rows)
        row[colPackageId] as String: row[colCategory] as String,
    };
  }

  /// Return the stored category for a single [packageId], or null if unknown.
  Future<String?> getCorrectionFor(String packageId) async {
    final db = await database;
    final rows = await db.query(
      tableCorrections,
      columns: [colCategory],
      where: '$colPackageId = ?',
      whereArgs: [packageId],
      limit: 1,
    );
    return rows.isEmpty ? null : rows.first[colCategory] as String;
  }

  // ── Backup & Restore ────────────────────────────────────────────

  /// Export the entire database as a JSON string.
  ///
  /// Returns a JSON object with:
  ///   exported_at, schema_version, daily_usage[], corrections[]
  ///
  /// The caller is responsible for writing this string to a file
  /// (e.g. the Downloads folder) via file_picker or path_provider.
  Future<String> exportDatabase() async {
    final db = await database;

    final usageRows = await db.query(tableDailyUsage);
    final correctionRows = await db.query(tableCorrections);

    final export = <String, dynamic>{
      'exported_at': DateTime.now().toIso8601String(),
      'schema_version': _dbVersion,
      'daily_usage': usageRows,
      'corrections': correctionRows,
    };

    return const JsonEncoder.withIndent('  ').convert(export);
  }

  /// Import a JSON string previously created by [exportDatabase].
  ///
  /// Existing rows are NOT overwritten (ConflictAlgorithm.ignore) so
  /// importing old data never erases newer local data.
  /// User corrections ARE replaced (ConflictAlgorithm.replace) because
  /// the user's latest decision should always win.
  Future<ImportResult> importDatabase(String jsonStr) async {
    final db = await database;
    late final Map<String, dynamic> data;

    try {
      data = jsonDecode(jsonStr) as Map<String, dynamic>;
    } catch (_) {
      return ImportResult(success: false, message: 'Invalid JSON file.');
    }

    if (!data.containsKey('daily_usage') ||
        !data.containsKey('corrections')) {
      return ImportResult(
        success: false,
        message: 'File is missing required tables.',
      );
    }

    final batch = db.batch();
    int usageCount = 0;
    int correctionCount = 0;

    for (final raw in (data['daily_usage'] as List)) {
      final row = Map<String, dynamic>.from(raw as Map)
        ..remove(colId); // Let SQLite auto-assign new IDs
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

    await batch.commit(noResult: true);

    return ImportResult(
      success: true,
      message:
          'Imported $usageCount usage rows and $correctionCount corrections.',
    );
  }

  // ── Utilities ───────────────────────────────────────────────────

  /// Wipe all rows from both tables (used for "Reset All Data" in settings).
  Future<void> clearAllData() async {
    final db = await database;
    final batch = db.batch();
    batch.delete(tableDailyUsage);
    batch.delete(tableCorrections);
    await batch.commit(noResult: true);
  }

  /// Count total days recorded (useful for showing "tracking for X days" UI).
  Future<int> totalDaysRecorded() async {
    final db = await database;
    final result = await db.rawQuery(
      'SELECT COUNT(DISTINCT $colDate) AS cnt FROM $tableDailyUsage',
    );
    return (result.first['cnt'] as int?) ?? 0;
  }

  Future<void> close() async {
    await _db?.close();
    _db = null;
  }
}

// ── Result type for import ────────────────────────────────────────

class ImportResult {
  final bool success;
  final String message;

  const ImportResult({required this.success, required this.message});
}

// ── Riverpod provider ─────────────────────────────────────────────

final localDbServiceProvider = Provider<LocalDbService>((ref) {
  final service = LocalDbService();
  ref.onDispose(service.close);
  return service;
});
