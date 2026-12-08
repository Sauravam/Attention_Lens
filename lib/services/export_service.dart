import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/notification_preferences.dart';
import '../providers/accessibility_provider.dart';
import '../providers/notification_prefs_provider.dart';
import '../providers/timer_provider.dart' show sharedPreferencesProvider;
import 'budget_rules_service.dart';
import 'enforcement_snapshot_service.dart';
import 'local_db_service.dart';
import 'protection_mode_service.dart';

/// Date-range preset for exports.
enum ExportDateRange {
  days7('7d', 'Last 7 Days', 7),
  days30('30d', 'Last 30 Days', 30),
  allTime('all', 'All Time', null);

  final String code;
  final String label;
  final int? days;
  const ExportDateRange(this.code, this.label, this.days);
}

class AccountExportInfo {
  final String uid;
  final String email;
  final String displayName;

  const AccountExportInfo({
    required this.uid,
    required this.email,
    required this.displayName,
  });

  Map<String, String> toMap() => {
        'uid': uid,
        'email': email,
        'display_name': displayName,
      };
}

class ExportOptions {
  final ExportDateRange dateRange;
  final bool compactMode;
  final bool includeAccountInfo;
  final bool includeContentOverrides;
  final AccountExportInfo? accountInfo;

  const ExportOptions({
    this.dateRange = ExportDateRange.days30,
    this.compactMode = true,
    this.includeAccountInfo = false,
    this.includeContentOverrides = false,
    this.accountInfo,
  });

  ExportOptions copyWith({
    ExportDateRange? dateRange,
    bool? compactMode,
    bool? includeAccountInfo,
    bool? includeContentOverrides,
    AccountExportInfo? accountInfo,
  }) =>
      ExportOptions(
        dateRange: dateRange ?? this.dateRange,
        compactMode: compactMode ?? this.compactMode,
        includeAccountInfo: includeAccountInfo ?? this.includeAccountInfo,
        includeContentOverrides:
            includeContentOverrides ?? this.includeContentOverrides,
        accountInfo: accountInfo ?? this.accountInfo,
      );
}

class ExportEstimate {
  final int estimatedBytes;
  final int dayCount;
  final int hourlyRowCount;
  final int totalRecordCount;

  const ExportEstimate({
    required this.estimatedBytes,
    required this.dayCount,
    required this.hourlyRowCount,
    required this.totalRecordCount,
  });

  String get formattedSize {
    if (estimatedBytes < 1024) return '$estimatedBytes B';
    if (estimatedBytes < 1024 * 1024) {
      return '${(estimatedBytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(estimatedBytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }
}

class ExportSavedFile {
  final String uri;
  final String fileName;
  final String displayPath;
  final String mimeType;
  final int bytesWritten;

  const ExportSavedFile({
    required this.uri,
    required this.fileName,
    required this.displayPath,
    required this.mimeType,
    required this.bytesWritten,
  });
}

class ImportDocumentSelection {
  final String uri;
  final String fileName;
  final String content;

  const ImportDocumentSelection({
    required this.uri,
    required this.fileName,
    required this.content,
  });
}

class ImportPreview {
  final bool isValid;
  final String? errorMessage;
  final String fileName;
  final String schemaVersion;
  final bool isV1Migration;
  final String? dateRangeStart;
  final String? dateRangeEnd;
  final Map<String, int> recordCounts;
  final Map<String, int>? importedBudgets;
  final bool? importedWeekendMode;
  final bool explicitSameDayCommitted;
  final String? importedCommittedDate;
  final NotificationPreferences? importedNotificationPrefs;
  final Map<String, dynamic> normalizedV2Document;

  const ImportPreview({
    required this.isValid,
    this.errorMessage,
    required this.fileName,
    required this.schemaVersion,
    required this.isV1Migration,
    this.dateRangeStart,
    this.dateRangeEnd,
    required this.recordCounts,
    this.importedBudgets,
    this.importedWeekendMode,
    this.explicitSameDayCommitted = false,
    this.importedCommittedDate,
    this.importedNotificationPrefs,
    required this.normalizedV2Document,
  });
}

class ImportApplyResult {
  final bool success;
  final String message;
  final int totalRowsApplied;

  const ImportApplyResult({
    required this.success,
    required this.message,
    required this.totalRowsApplied,
  });
}

/// Platform MethodChannel wrapper + local-AI Export v2.0.0 & SAF Importer.
class ExportService {
  static const MethodChannel _channel = MethodChannel('com.attentionlens/export');
  static const String schemaVersion = '2.0.0';

  static const List<String> canonicalCategories = [
    'deep_work',
    'social',
    'learning',
    'entertainment',
    'utility',
  ];

  static const Set<String> limitCategories = {
    'social',
    'entertainment',
    'utility',
  };

  static const Set<String> alertableCategories = {
    'social',
    'entertainment',
  };

  static const Map<String, String> _categoryNames = {
    'deep_work': 'Deep Work',
    'social': 'Social',
    'learning': 'Learning',
    'entertainment': 'Entertainment',
    'utility': 'Utility',
  };

  static const Map<String, String> _categoryMeanings = {
    'deep_work':
        'Goal-oriented focused work sessions, coding, writing, study IDEs, or productive tools. Higher minutes represent positive deep output.',
    'learning':
        'Goal-oriented skill building, courses, documentation reading, and educational video/web content.',
    'social':
        'Limit-tracked messaging, social feeds, short-form social reels, and community chat apps. Overspending triggers interruptive nudges.',
    'entertainment':
        'Limit-tracked streaming, gaming, and leisure feeds. Overspending triggers interruptive nudges.',
    'utility':
        'Neutral system utilities, tools, and uncategorised support apps.',
  };

  // ── Time formatting ────────────────────────────────────────────────────────

  static String formatIso8601WithOffset(DateTime dt, {int? overrideOffsetMinutes}) {
    final local = dt.isUtc ? dt.toLocal() : dt;
    final offMinutes = overrideOffsetMinutes ?? local.timeZoneOffset.inMinutes;
    final sign = offMinutes < 0 ? '-' : '+';
    final abs = offMinutes.abs();
    final hh = (abs ~/ 60).toString().padLeft(2, '0');
    final mm = (abs % 60).toString().padLeft(2, '0');
    final y = local.year.toString().padLeft(4, '0');
    final m = local.month.toString().padLeft(2, '0');
    final d = local.day.toString().padLeft(2, '0');
    final hr = local.hour.toString().padLeft(2, '0');
    final min = local.minute.toString().padLeft(2, '0');
    final sec = local.second.toString().padLeft(2, '0');
    return '$y-$m-${d}T$hr:$min:$sec$sign$hh:$mm';
  }

  static String timestampFileName({DateTime? now}) {
    final dt = (now ?? DateTime.now()).toLocal();
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return 'attention_lens_export_$y-$m-${d}_$hh$mm.json';
  }

  static String _dayName(int weekday) {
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
    return (weekday >= 1 && weekday <= 7) ? names[weekday] : 'Unknown';
  }

  // ── Native Channel Calls ───────────────────────────────────────────────────

  Future<Map<String, dynamic>> getDeviceMetadata() async {
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>('getDeviceMetadata');
      if (raw != null) return raw;
    } catch (_) {}
    final now = DateTime.now();
    return {
      'deviceModel': 'Android Device',
      'androidVersion': 'Unknown',
      'sdkInt': 0,
      'appVersion': '1.2.0',
      'appVersionCode': 2,
      'timezone': now.timeZoneName,
      'timezoneOffsetMinutes': now.timeZoneOffset.inMinutes,
      'locale': 'en-US',
    };
  }

  Future<ExportSavedFile> saveToDownloads({
    required String jsonContent,
    required String fileName,
  }) async {
    final raw = await _channel.invokeMapMethod<String, dynamic>(
      'saveToDownloads',
      {
        'content': jsonContent,
        'fileName': fileName,
      },
    );
    if (raw == null) {
      throw StateError('Storage bridge returned empty response.');
    }
    return ExportSavedFile(
      uri: raw['uri'] as String? ?? '',
      fileName: raw['fileName'] as String? ?? fileName,
      displayPath: raw['displayPath'] as String? ?? 'Downloads/$fileName',
      mimeType: raw['mimeType'] as String? ?? 'application/json',
      bytesWritten: (raw['bytesWritten'] as num?)?.toInt() ??
          utf8.encode(jsonContent).length,
    );
  }

  Future<bool> openExportedFile(ExportSavedFile file) async {
    try {
      final res = await _channel.invokeMethod<bool>(
        'openExportedFile',
        {
          'uri': file.uri,
          'mimeType': file.mimeType,
        },
      );
      return res ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<void> shareExportedFile(ExportSavedFile file) async {
    await _channel.invokeMethod<void>(
      'shareExportedFile',
      {
        'uri': file.uri,
        'mimeType': file.mimeType,
        'fileName': file.fileName,
      },
    );
  }

  Future<ImportDocumentSelection?> pickJsonFile() async {
    final raw = await _channel.invokeMapMethod<String, dynamic>('pickJsonFile');
    if (raw == null) return null;
    final content = raw['content'] as String?;
    if (content == null) return null;
    return ImportDocumentSelection(
      uri: raw['uri'] as String? ?? '',
      fileName: raw['fileName'] as String? ?? 'backup.json',
      content: content,
    );
  }

  // ── Snapshot Collection & Estimation ───────────────────────────────────────

  Future<ExportEstimate> estimateExportSize({
    required LocalDbService db,
    required ExportOptions options,
    DateTime? now,
  }) async {
    final current = (now ?? DateTime.now()).toLocal();
    final cutoff = _cutoffDate(options.dateRange, current);
    final daily = await db.getAllDailyUsage(startDate: cutoff);
    final hourly = await db.getAllHourlyUsage(startDate: cutoff);
    final apps = await db.getDailyAppUsage(startDate: cutoff);
    final content = await db.getAllContentSessions(startDate: cutoff);
    final focus = await db.getAllFocusSessions(startDate: cutoff);
    final nudges = await db.getAllNudgeEvents(startDate: cutoff);
    final risks = await db.getRiskPredictionLogs(startDate: cutoff);
    final corrections = await db.getCorrections();
    final suggestions = await db.getSuggestionHistoryAll(startDate: cutoff);

    final uniqueDays = <String>{};
    for (final r in daily) {
      final d = r[LocalDbService.colDate] as String?;
      if (d != null) uniqueDays.add(d);
    }

    final hourlyContribution = options.compactMode ? 0 : hourly.length * 195;
    final estimatedBytes = 7800 + // meta + ai_readme + taxonomy + settings + insights
        uniqueDays.length * 950 +
        hourlyContribution +
        apps.length * 240 +
        content.length * 230 +
        focus.length * 230 +
        nudges.length * 280 +
        risks.length * 340 +
        corrections.length * 140 +
        suggestions.length * 220;

    return ExportEstimate(
      estimatedBytes: estimatedBytes,
      dayCount: uniqueDays.length,
      hourlyRowCount: hourly.length,
      totalRecordCount: daily.length +
          (options.compactMode ? 0 : hourly.length) +
          apps.length +
          content.length +
          focus.length +
          nudges.length +
          risks.length +
          corrections.length +
          suggestions.length,
    );
  }

  /// Collect raw DB + preference snapshots on the main isolate, then serialize
  /// and aggregate inside a background isolate via [compute].
  Future<String> generateExportJson({
    required LocalDbService db,
    required SharedPreferences prefs,
    required ExportOptions options,
    required NotificationPreferences notificationPreferences,
    required bool accessibilityEnabled,
    required String themeMode,
    String? activeUid,
    DateTime? now,
  }) async {
    final current = (now ?? DateTime.now()).toLocal();
    final bundle = await collectRawBundle(
      db: db,
      prefs: prefs,
      options: options,
      notificationPreferences: notificationPreferences,
      accessibilityEnabled: accessibilityEnabled,
      themeMode: themeMode,
      activeUid: activeUid,
      now: current,
    );
    return compute(buildExportJsonFromBundle, bundle);
  }

  /// Collect serializable raw data map suitable for [buildExportJsonFromBundle].
  Future<Map<String, dynamic>> collectRawBundle({
    required LocalDbService db,
    required SharedPreferences prefs,
    required ExportOptions options,
    required NotificationPreferences notificationPreferences,
    required bool accessibilityEnabled,
    required String themeMode,
    String? activeUid,
    DateTime? now,
  }) async {
    final current = (now ?? DateTime.now()).toLocal();
    final cutoff = _cutoffDate(options.dateRange, current);
    final deviceMeta = await getDeviceMetadata();
    final budgetSnapshot =
        await BudgetRulesService.loadSnapshot(prefs, now: current, uid: activeUid);

    final dailyUsage = await db.getAllDailyUsage(startDate: cutoff);
    final hourlyUsage = await db.getAllHourlyUsage(startDate: cutoff);
    final dailyAppUsage = await db.getDailyAppUsage(startDate: cutoff);
    final budgetSnapshots = await db.getDailyBudgetSnapshots(startDate: cutoff);
    final contentSessions = await db.getAllContentSessions(startDate: cutoff);
    final focusSessions = await db.getAllFocusSessions(startDate: cutoff);
    final nudgeEvents = await db.getAllNudgeEvents(startDate: cutoff);
    final riskPredictions = await db.getRiskPredictionLogs(startDate: cutoff);
    final corrections = await db.getCorrections();
    final contentOverrides = await db.getContentOverrides();
    final suggestionHistory = await db.getSuggestionHistoryAll(startDate: cutoff);

    final correctionRows = await db.getAllCorrectionRows();
    final overrideRows = options.includeContentOverrides
        ? await db.getAllContentOverrideRows()
        : const <Map<String, dynamic>>[];
    await EnforcementSnapshotService.drainNativeProtectionEventsToDb(
      prefs: prefs,
      db: db,
      fallbackDate: BudgetRulesService.dateKey(current),
    );
    final allowedApps = await db.getAllowedApps();
    final allowedAppRows = [
      for (final a in allowedApps) a.toDbMap(),
    ];
    final protectionEvents = await db.getProtectionEvents(startDate: cutoff);
    final modeState = ProtectionModePolicy.readFromPrefs(prefs, now: current);

    return <String, dynamic>{
      'now_iso': formatIso8601WithOffset(current),
      'now_date_key': BudgetRulesService.dateKey(current),
      'timezone_offset_minutes': current.timeZoneOffset.inMinutes,
      'date_range_mode': options.dateRange.code,
      'compact_mode': options.compactMode,
      'include_account_info': options.includeAccountInfo,
      'include_content_overrides': options.includeContentOverrides,
      'account_info': (options.includeAccountInfo && options.accountInfo != null)
          ? options.accountInfo!.toMap()
          : <String, String>{},
      'device_meta': deviceMeta,
      'user_settings_raw': {
        'committed_budgets_minutes': budgetSnapshot.committedAllocations,
        'draft_budgets_minutes': budgetSnapshot.draftAllocations,
        'weekend_mode_enabled': budgetSnapshot.weekendMode,
        'committed_weekend_mode_enabled': budgetSnapshot.committedWeekendMode,
        'budget_committed_today': budgetSnapshot.isLockedToday,
        'committed_for_date': budgetSnapshot.committedDate ?? '',
        'tomorrow_precommit': {
          'is_committed': budgetSnapshot.isTomorrowCommitted,
          'target_date': budgetSnapshot.tomorrowTargetDate,
          'weekend_mode_enabled': budgetSnapshot.tomorrowWeekendMode,
          'budgets_minutes': budgetSnapshot.tomorrowAllocations,
        },
        'notification_preferences': notificationPreferences.toJson(),
        'accessibility_guard_enabled': accessibilityEnabled,
        'operating_mode': modeState.mode.code,
        'payment_mode_used_today': modeState.paymentUsedToday,
        'theme_mode': themeMode,
      },
      'daily_usage': dailyUsage,
      'hourly_usage': hourlyUsage,
      'daily_app_usage': dailyAppUsage,
      'daily_budget_snapshots': budgetSnapshots,
      'content_sessions': contentSessions,
      'focus_sessions': focusSessions,
      'nudge_events': nudgeEvents,
      'risk_predictions': riskPredictions,
      'protection_events': protectionEvents,
      'correction_rows': correctionRows.isNotEmpty
          ? correctionRows
          : corrections.entries
              .map((e) => {
                    LocalDbService.colPackageId: e.key,
                    LocalDbService.colCategory: e.value,
                    LocalDbService.colCorrectedAt: formatIso8601WithOffset(current),
                  })
              .toList(),
      'content_override_rows': options.includeContentOverrides
          ? (overrideRows.isNotEmpty
              ? overrideRows
              : contentOverrides.entries
                  .map((e) => {
                        LocalDbService.colOverrideKey: e.key,
                        LocalDbService.colCategory: e.value,
                        LocalDbService.colUpdatedAt:
                            formatIso8601WithOffset(current),
                      })
                  .toList())
          : const <Map<String, dynamic>>[],
      'suggestion_history': suggestionHistory,
      'allowed_apps': allowedAppRows,
    };
  }

  static String? _cutoffDate(ExportDateRange range, DateTime now) {
    final days = range.days;
    if (days == null) return null;
    final start = DateTime(now.year, now.month, now.day).subtract(
      Duration(days: days - 1),
    );
    return BudgetRulesService.dateKey(start);
  }

  // ── Pure-Dart Isolate Entrypoint ───────────────────────────────────────────

  /// Builds the formatted Schema `2.0.0` JSON document cleanly inside `compute()`.
  static String buildExportJsonFromBundle(Map<String, dynamic> bundle) {
    final doc = buildExportDocumentFromBundle(bundle);
    return const JsonEncoder.withIndent('  ').convert(doc);
  }

  /// Pure-Dart builder producing the exact 16-key v2.0.0 structure.
  static Map<String, dynamic> buildExportDocumentFromBundle(
    Map<String, dynamic> bundle,
  ) {
    final nowIso = bundle['now_iso'] as String? ?? formatIso8601WithOffset(DateTime.now());
    final offsetMinutes = (bundle['timezone_offset_minutes'] as num?)?.toInt() ??
        DateTime.now().timeZoneOffset.inMinutes;
    final dateRangeMode = bundle['date_range_mode'] as String? ?? '30d';
    final compactMode = bundle['compact_mode'] as bool? ?? false;
    final includeAccountInfo = bundle['include_account_info'] as bool? ?? false;
    final rawAccount = (bundle['account_info'] is Map && includeAccountInfo)
        ? Map<String, dynamic>.from(bundle['account_info'] as Map)
        : <String, dynamic>{};

    final deviceMeta = Map<String, dynamic>.from(
      (bundle['device_meta'] as Map?) ?? const {},
    );
    final rawSettings = Map<String, dynamic>.from(
      (bundle['user_settings_raw'] as Map?) ?? const {},
    );

    final dailyUsageRows = _castRows(bundle['daily_usage']);
    final hourlyUsageRows = _castRows(bundle['hourly_usage']);
    final appUsageRows = _castRows(bundle['daily_app_usage']);
    final snapshotRows = _castRows(bundle['daily_budget_snapshots']);
    final contentRows = _castRows(bundle['content_sessions']);
    final focusRows = _castRows(bundle['focus_sessions']);
    final nudgeRows = _castRows(bundle['nudge_events']);
    final riskRows = _castRows(bundle['risk_predictions']);
    final correctionRows = _castRows(bundle['correction_rows']);
    final includeContentOverrides =
        bundle['include_content_overrides'] as bool? ?? false;
    final overrideRows = includeContentOverrides
        ? _castRows(bundle['content_override_rows'])
        : const <Map<String, dynamic>>[];
    final suggestionRows = _castRows(bundle['suggestion_history']);
    final allowedAppRows = _castRows(bundle['allowed_apps']);
    final protectionEventRows = _castRows(bundle['protection_events']);

    final defaultBudgets = _normalizeBudgetMap(rawSettings['committed_budgets_minutes']);
    final draftBudgets = _normalizeBudgetMap(rawSettings['draft_budgets_minutes']);
    final weekendModeEnabled = rawSettings['weekend_mode_enabled'] as bool? ?? false;

    // Group helper structures by date
    final snapshotByDate = <String, Map<String, dynamic>>{};
    for (final s in snapshotRows) {
      final d = s[LocalDbService.colDate]?.toString();
      if (d != null && d.isNotEmpty) snapshotByDate[d] = s;
    }

    final usageByDate = <String, Map<String, int>>{};
    final outlierByDate = <String, bool>{};
    for (final row in dailyUsageRows) {
      final date = row[LocalDbService.colDate]?.toString() ?? '';
      final cat = row[LocalDbService.colCategory]?.toString() ?? '';
      final mins = (row[LocalDbService.colMinutesSpent] as num?)?.toInt() ?? 0;
      if (date.isEmpty || cat.isEmpty) continue;
      usageByDate.putIfAbsent(date, () => <String, int>{})[cat] = mins;
      if (((row[LocalDbService.colIsOutlier] as num?)?.toInt() ?? 0) == 1) {
        outlierByDate[date] = true;
      }
    }

    final focusMinutesByDate = <String, int>{};
    final focusCountByDate = <String, int>{};
    for (final row in focusRows) {
      final date = row[LocalDbService.colDate]?.toString() ?? '';
      if (date.isEmpty) continue;
      focusCountByDate[date] = (focusCountByDate[date] ?? 0) + 1;
      focusMinutesByDate[date] =
          (focusMinutesByDate[date] ?? 0) + ((row[LocalDbService.colMinutes] as num?)?.toInt() ?? 0);
    }

    final nudgeCountByDate = <String, int>{};
    for (final row in nudgeRows) {
      final date = _extractDate(row['delivered_at']?.toString());
      if (date.isNotEmpty) {
        nudgeCountByDate[date] = (nudgeCountByDate[date] ?? 0) + 1;
      }
    }

    // All distinct chronological dates
    final allDates = <String>{
      ...usageByDate.keys,
      ...snapshotByDate.keys,
    }.toList()
      ..sort();

    // ── 5. daily_summary[] ───────────────────────────────────────────────────
    final dailySummary = <Map<String, dynamic>>[];
    for (final date in allDates) {
      final parsedDate = DateTime.tryParse(date);
      final dow = parsedDate?.weekday ?? 1;
      final isWeekend = dow == DateTime.saturday || dow == DateTime.sunday;
      final isOutlier = outlierByDate[date] ?? false;

      final snap = snapshotByDate[date];
      final snapCommitted = snap != null && ((snap[LocalDbService.colCommitted] as num?)?.toInt() ?? 0) == 1;
      final snapBudgets = _decodeAllocJson(snap?[LocalDbService.colAllocationsJson]?.toString()) ??
          defaultBudgets;

      final dayCats = usageByDate[date] ?? const <String, int>{};
      int totalSpent = 0;
      int totalBudget = 0;
      final exceeded = <Map<String, String>>[];
      final catBreakdown = <Map<String, dynamic>>[];

      for (final catId in canonicalCategories) {
        final spent = dayCats[catId] ?? 0;
        final budget = snapBudgets[catId] ?? BudgetRulesService.defaultAllocations[catId]!;
        totalSpent += spent;
        totalBudget += budget;
        final pct = budget > 0
            ? double.parse(((spent * 100.0) / budget).toStringAsFixed(1))
            : 0.0;
        final rem = math.max(0, budget - spent);
        final over = math.max(0, spent - budget);
        final isExceeded = over > 0 && limitCategories.contains(catId);
        if (isExceeded) {
          exceeded.add({
            'category_id': catId,
            'category_name': _categoryNames[catId] ?? catId,
          });
        }
        catBreakdown.add({
          'category_id': catId,
          'category_name': _categoryNames[catId] ?? catId,
          'minutes_spent': spent,
          'budget_minutes': budget,
          'remaining_minutes': rem,
          'overspend_minutes': over,
          'percent_of_budget': pct,
          'budget_exceeded': isExceeded,
        });
      }

      final dwSpent = dayCats['deep_work'] ?? 0;
      final dwBudget = snapBudgets['deep_work'] ?? BudgetRulesService.defaultAllocations['deep_work']!;
      final learnSpent = dayCats['learning'] ?? 0;
      final learnBudget = snapBudgets['learning'] ?? BudgetRulesService.defaultAllocations['learning']!;

      dailySummary.add({
        'date': date,
        'day_of_week_number': dow,
        'day_of_week_name': _dayName(dow),
        'is_weekend': isWeekend,
        'is_outlier': isOutlier,
        'budget_committed': snapCommitted,
        'total_screen_minutes': totalSpent,
        'total_budget_minutes': totalBudget,
        'focus_sessions_count': focusCountByDate[date] ?? 0,
        'focus_minutes_logged': focusMinutesByDate[date] ?? 0,
        'nudge_events_count': nudgeCountByDate[date] ?? 0,
        'deep_work_completion_percent': dwBudget > 0
            ? double.parse(((dwSpent * 100.0) / dwBudget).toStringAsFixed(1))
            : 0.0,
        'learning_completion_percent': learnBudget > 0
            ? double.parse(((learnSpent * 100.0) / learnBudget).toStringAsFixed(1))
            : 0.0,
        'budgets_exceeded': exceeded,
        'categories': catBreakdown,
      });
    }

    // ── 6. hourly_usage[] (empty in Compact mode) ────────────────────────────
    final appLabelMap = <String, String>{};
    for (final row in appUsageRows) {
      final pkg = row[LocalDbService.colPackageId]?.toString() ?? '';
      final name = row[LocalDbService.colAppName]?.toString() ?? '';
      if (pkg.isNotEmpty && name.isNotEmpty) {
        appLabelMap.putIfAbsent(pkg, () => name.split(' · ').first);
      }
    }

    final sortedHourly = List<Map<String, dynamic>>.from(hourlyUsageRows)
      ..sort((a, b) {
        final cmpDate = (a[LocalDbService.colDate]?.toString() ?? '')
            .compareTo(b[LocalDbService.colDate]?.toString() ?? '');
        if (cmpDate != 0) return cmpDate;
        final cmpHour = ((a[LocalDbService.colHour] as num?)?.toInt() ?? 0)
            .compareTo((b[LocalDbService.colHour] as num?)?.toInt() ?? 0);
        if (cmpHour != 0) return cmpHour;
        return (a[LocalDbService.colPackageId]?.toString() ?? '')
            .compareTo(b[LocalDbService.colPackageId]?.toString() ?? '');
      });

    final hourlyUsageOut = compactMode
        ? <Map<String, dynamic>>[]
        : sortedHourly.map((r) {
            final pkg = r[LocalDbService.colPackageId]?.toString() ?? '';
            final catId = r[LocalDbService.colCategory]?.toString() ?? 'utility';
            return {
              'date': r[LocalDbService.colDate]?.toString() ?? '',
              'hour_of_day': (r[LocalDbService.colHour] as num?)?.toInt() ?? 0,
              'category_id': catId,
              'category_name': _categoryNames[catId] ?? catId,
              'package_id': pkg,
              'app_label': appLabelMap[pkg] ?? _friendlyPackageName(pkg),
              'minutes_spent': (r[LocalDbService.colMinutes] as num?)?.toInt() ?? 0,
            };
          }).toList();

    // ── 7. app_usage[] ───────────────────────────────────────────────────────
    final splitsByDatePkg = <String, List<Map<String, dynamic>>>{};
    for (final row in appUsageRows) {
      final date = row[LocalDbService.colDate]?.toString() ?? '';
      final pkg = row[LocalDbService.colPackageId]?.toString() ?? '';
      final catId = row[LocalDbService.colCategory]?.toString() ?? 'utility';
      final mins = (row[LocalDbService.colMinutesSpent] as num?)?.toInt() ?? 0;
      splitsByDatePkg.putIfAbsent('$date|$pkg', () => []).add({
        'category_id': catId,
        'category_name': _categoryNames[catId] ?? catId,
        'minutes_spent': mins,
      });
    }

    final sortedAppRows = List<Map<String, dynamic>>.from(appUsageRows)
      ..sort((a, b) {
        final cmpDate = (a[LocalDbService.colDate]?.toString() ?? '')
            .compareTo(b[LocalDbService.colDate]?.toString() ?? '');
        if (cmpDate != 0) return cmpDate;
        final cmpMin = ((b[LocalDbService.colMinutesSpent] as num?)?.toInt() ?? 0)
            .compareTo((a[LocalDbService.colMinutesSpent] as num?)?.toInt() ?? 0);
        if (cmpMin != 0) return cmpMin;
        return (a[LocalDbService.colPackageId]?.toString() ?? '')
            .compareTo(b[LocalDbService.colPackageId]?.toString() ?? '');
      });

    final appUsageOut = sortedAppRows.map((r) {
      final date = r[LocalDbService.colDate]?.toString() ?? '';
      final pkg = r[LocalDbService.colPackageId]?.toString() ?? '';
      final catId = r[LocalDbService.colCategory]?.toString() ?? 'utility';
      final label = r[LocalDbService.colAppName]?.toString() ?? _friendlyPackageName(pkg);
      final source = r[LocalDbService.colCategorySource]?.toString() ?? 'heuristic';
      final conf = (r[LocalDbService.colConfidence] as num?)?.toDouble() ?? 0.5;
      final mins = (r[LocalDbService.colMinutesSpent] as num?)?.toInt() ?? 0;
      final splitRows = splitsByDatePkg['$date|$pkg'] ?? const [];
      final isSplit = ((r[LocalDbService.colIsContentSplit] as num?)?.toInt() ?? 0) == 1 ||
          splitRows.length > 1;
      return {
        'date': date,
        'package_id': pkg,
        'app_label': label,
        'assigned_category_id': catId,
        'assigned_category_name': _categoryNames[catId] ?? catId,
        'category_source': source,
        'confidence_score': double.parse(conf.toStringAsFixed(3)),
        'minutes_spent': mins,
        'is_content_split': isSplit,
        'content_splits': splitRows,
      };
    }).toList();

    // ── 8. content_sessions[] (privacy preserved: zero titles/URLs) ──────────
    final sortedContent = List<Map<String, dynamic>>.from(contentRows)
      ..sort((a, b) => ((a[LocalDbService.colStartTs] as num?)?.toInt() ?? 0)
          .compareTo((b[LocalDbService.colStartTs] as num?)?.toInt() ?? 0));

    final contentSessionsOut = sortedContent.map((r) {
      final catId = r[LocalDbService.colCategory]?.toString() ?? 'utility';
      final startMs = (r[LocalDbService.colStartTs] as num?)?.toInt() ?? 0;
      final endMs = (r[LocalDbService.colEndTs] as num?)?.toInt() ?? startMs;
      final startDt = DateTime.fromMillisecondsSinceEpoch(startMs);
      final endDt = DateTime.fromMillisecondsSinceEpoch(math.max(startMs, endMs));
      final durMinutes = math.max(1, ((endMs - startMs) / 60000.0).round());
      final conf = (r[LocalDbService.colConfidence] as num?)?.toDouble() ?? 0.6;
      return {
        'date': r[LocalDbService.colDate]?.toString() ?? BudgetRulesService.dateKey(startDt),
        'package_id': r[LocalDbService.colPackageId]?.toString() ?? '',
        'source': r[LocalDbService.colSource]?.toString() ?? 'browser',
        'domain': r[LocalDbService.colDomain]?.toString() ?? '',
        'content_type': r[LocalDbService.colContentType]?.toString() ?? 'general',
        'category_id': catId,
        'category_name': _categoryNames[catId] ?? catId,
        'start_timestamp_iso':
            formatIso8601WithOffset(startDt, overrideOffsetMinutes: offsetMinutes),
        'end_timestamp_iso':
            formatIso8601WithOffset(endDt, overrideOffsetMinutes: offsetMinutes),
        'duration_minutes': durMinutes,
        'confidence_score': double.parse(conf.toStringAsFixed(3)),
      };
    }).toList();

    // ── 9. focus_sessions[] ──────────────────────────────────────────────────
    final sortedFocus = List<Map<String, dynamic>>.from(focusRows)
      ..sort((a, b) => (a[LocalDbService.colCompletedAt]?.toString() ?? '')
          .compareTo(b[LocalDbService.colCompletedAt]?.toString() ?? ''));

    final focusSessionsOut = sortedFocus.map((r) {
      final catId = r[LocalDbService.colCategory]?.toString() ?? 'deep_work';
      final mins = (r[LocalDbService.colMinutes] as num?)?.toInt() ?? 0;
      final planned = (r[LocalDbService.colPlannedMinutes] as num?)?.toInt() ?? mins;
      final completed = ((r[LocalDbService.colCompleted] as num?)?.toInt() ?? 1) == 1;
      final endRaw = r[LocalDbService.colEndTs]?.toString() ??
          r[LocalDbService.colCompletedAt]?.toString();
      final endDt = DateTime.tryParse(endRaw ?? '') ?? DateTime.now();
      final startRaw = r[LocalDbService.colStartTs]?.toString();
      final startDt = DateTime.tryParse(startRaw ?? '') ??
          endDt.subtract(Duration(minutes: mins));
      return {
        'date': r[LocalDbService.colDate]?.toString() ?? BudgetRulesService.dateKey(endDt),
        'start_timestamp_iso':
            formatIso8601WithOffset(startDt, overrideOffsetMinutes: offsetMinutes),
        'end_timestamp_iso':
            formatIso8601WithOffset(endDt, overrideOffsetMinutes: offsetMinutes),
        'planned_minutes': planned,
        'actual_minutes': mins,
        'completed': completed,
        'category_id': catId,
        'category_name': _categoryNames[catId] ?? catId,
        'counted_toward_category_id': catId,
        'counted_toward_category_name': _categoryNames[catId] ?? catId,
      };
    }).toList();

    // ── 10. nudge_events[] ───────────────────────────────────────────────────
    final sortedNudges = List<Map<String, dynamic>>.from(nudgeRows)
      ..sort((a, b) => (a['delivered_at']?.toString() ?? '')
          .compareTo(b['delivered_at']?.toString() ?? ''));

    final nudgeEventsOut = sortedNudges.map((r) {
      final catId = r['category_id']?.toString() ?? 'social';
      final delivered = DateTime.tryParse(r['delivered_at']?.toString() ?? '') ??
          DateTime.now();
      final severity = r['severity']?.toString() ?? 'soft';
      return {
        'id': r[LocalDbService.colId]?.toString() ?? '',
        'date': BudgetRulesService.dateKey(delivered),
        'timestamp_iso':
            formatIso8601WithOffset(delivered, overrideOffsetMinutes: offsetMinutes),
        'type': r['trigger']?.toString() ?? severity,
        'severity': severity,
        'category_id': catId,
        'category_name': _categoryNames[catId] ?? catId,
        'overspend_minutes': (r['overspend_minutes'] as num?)?.toInt() ?? 0,
        'risk_level': r[LocalDbService.colRiskLevel]?.toString() ?? '',
        'reasoning_text': r[LocalDbService.colReasoningText]?.toString() ?? '',
        'suggestion_id': r[LocalDbService.colSuggestionId]?.toString() ?? '',
        'equivalent_activity': r['equivalent_activity']?.toString() ?? '',
        'user_action': r[LocalDbService.colUserAction]?.toString() ?? 'ignored',
        if (r[LocalDbService.colPackageId] != null)
          'package_id': r[LocalDbService.colPackageId].toString(),
        if (r[LocalDbService.colDurationSeconds] != null)
          'duration_seconds':
              (r[LocalDbService.colDurationSeconds] as num?)?.toInt() ?? 0,
      };
    }).toList();

    // ── 11. risk_predictions[] ───────────────────────────────────────────────
    final sortedRisks = List<Map<String, dynamic>>.from(riskRows)
      ..sort((a, b) => (a[LocalDbService.colPredictedAt]?.toString() ?? '')
          .compareTo(b[LocalDbService.colPredictedAt]?.toString() ?? ''));

    final riskPredictionsOut = sortedRisks.map((r) {
      final catId = r[LocalDbService.colCategory]?.toString() ?? 'social';
      final predDt = DateTime.tryParse(r[LocalDbService.colPredictedAt]?.toString() ?? '') ??
          DateTime.now();
      final fallback =
          ((r[LocalDbService.colColdStartFallback] as num?)?.toInt() ?? 0) == 1;
      return {
        'id': r[LocalDbService.colId]?.toString() ?? '',
        'date': r[LocalDbService.colDate]?.toString() ?? BudgetRulesService.dateKey(predDt),
        'timestamp_iso':
            formatIso8601WithOffset(predDt, overrideOffsetMinutes: offsetMinutes),
        'category_id': catId,
        'category_name': _categoryNames[catId] ?? catId,
        'ema_baseline_minutes': (r[LocalDbService.colBaselineMinutes] as num?)?.toInt() ?? 0,
        'projected_total_minutes': (r[LocalDbService.colProjectedMinutes] as num?)?.toInt() ?? 0,
        'budget_minutes': (r[LocalDbService.colBudgetMinutes] as num?)?.toInt() ?? 0,
        'burn_rate_minutes_per_hour':
            double.parse(((r[LocalDbService.colBurnRateMph] as num?)?.toDouble() ?? 0.0).toStringAsFixed(2)),
        'risk_score': double.parse(((r[LocalDbService.colRiskScore] as num?)?.toDouble() ?? 0.0).toStringAsFixed(3)),
        'risk_level': r[LocalDbService.colRiskLevel]?.toString() ?? 'low',
        'cold_start_fallback_used': fallback,
        'reasoning_text': r[LocalDbService.colReasoningText]?.toString() ?? '',
        'suggestion_id': r[LocalDbService.colSuggestionId]?.toString() ?? '',
        'suggestion_text': r[LocalDbService.colSuggestionText]?.toString() ?? '',
      };
    }).toList();

    // ── 12. ema_baselines ────────────────────────────────────────────────────
    final emaBaselines = _computeEmaBaselines(
      dailyUsageRows: dailyUsageRows,
      offsetMinutes: offsetMinutes,
    );

    // ── 13. habit_windows[] (computed from hourly usage even in Compact) ────
    final habitWindows = _computeHabitWindows(
      hourlyUsageRows: sortedHourly,
      appLabelMap: appLabelMap,
    );

    // ── 14. category_corrections[] ───────────────────────────────────────────
    final categoryCorrectionsOut = <Map<String, dynamic>>[];
    for (final r in correctionRows) {
      final pkg = r[LocalDbService.colPackageId]?.toString() ?? '';
      final catId = r[LocalDbService.colCategory]?.toString() ?? 'utility';
      final ts = DateTime.tryParse(r[LocalDbService.colCorrectedAt]?.toString() ?? '');
      categoryCorrectionsOut.add({
        'correction_type': 'app_package',
        'package_id': pkg,
        'category_id': catId,
        'category_name': _categoryNames[catId] ?? catId,
        'corrected_at_iso': ts != null
            ? formatIso8601WithOffset(ts, overrideOffsetMinutes: offsetMinutes)
            : nowIso,
      });
    }
    for (final r in overrideRows) {
      final key = r[LocalDbService.colOverrideKey]?.toString() ?? '';
      final catId = r[LocalDbService.colCategory]?.toString() ?? 'utility';
      final ts = DateTime.tryParse(r[LocalDbService.colUpdatedAt]?.toString() ?? '');
      categoryCorrectionsOut.add({
        'correction_type': 'content_override',
        'package_id': key,
        'category_id': catId,
        'category_name': _categoryNames[catId] ?? catId,
        'corrected_at_iso': ts != null
            ? formatIso8601WithOffset(ts, overrideOffsetMinutes: offsetMinutes)
            : nowIso,
      });
    }
    categoryCorrectionsOut.sort((a, b) => (a['corrected_at_iso'] as String)
        .compareTo(b['corrected_at_iso'] as String));

    // ── 15. suggestion_history[] ─────────────────────────────────────────────
    final sortedSuggestions = List<Map<String, dynamic>>.from(suggestionRows)
      ..sort((a, b) => (a[LocalDbService.colShownAt]?.toString() ?? '')
          .compareTo(b[LocalDbService.colShownAt]?.toString() ?? ''));

    final suggestionHistoryOut = sortedSuggestions.map((r) {
      final catId = r[LocalDbService.colCategory]?.toString() ?? 'social';
      final shownDt = DateTime.tryParse(r[LocalDbService.colShownAt]?.toString() ?? '') ??
          DateTime.now();
      return {
        'category_id': catId,
        'category_name': _categoryNames[catId] ?? catId,
        'suggestion_id': r[LocalDbService.colSuggestionId]?.toString() ?? '',
        'suggestion_text': r[LocalDbService.colSuggestionText]?.toString() ?? '',
        'shown_at_iso':
            formatIso8601WithOffset(shownDt, overrideOffsetMinutes: offsetMinutes),
        'user_action': r[LocalDbService.colUserAction]?.toString() ?? 'none',
      };
    }).toList();

    final protectionEventsOut = protectionEventRows.map((r) {
      final tsMs = (r[LocalDbService.colTsMs] as num?)?.toInt() ?? 0;
      final dt = DateTime.fromMillisecondsSinceEpoch(tsMs);
      return {
        'id': r[LocalDbService.colId]?.toString() ?? '',
        'date': r[LocalDbService.colDate]?.toString() ?? BudgetRulesService.dateKey(dt),
        'timestamp_iso':
            formatIso8601WithOffset(dt, overrideOffsetMinutes: offsetMinutes),
        'feature': r[LocalDbService.colFeature]?.toString() ?? '',
        'from_state': r[LocalDbService.colFromState]?.toString() ?? 'on',
        'to_state': r[LocalDbService.colToState]?.toString() ?? 'off',
        'source': r[LocalDbService.colSource]?.toString() ?? 'user_toggle',
        'note': r[LocalDbService.colNote]?.toString() ?? '',
      };
    }).toList();

    // Build package category lookup (latest app_usage + explicit user_corrections)
    final pkgCategoryMap = <String, String>{};
    for (final r in sortedAppRows) {
      final pkg = r[LocalDbService.colPackageId]?.toString() ?? '';
      final cat = r[LocalDbService.colCategory]?.toString() ?? '';
      if (pkg.isNotEmpty && cat.isNotEmpty) {
        pkgCategoryMap.putIfAbsent(pkg, () => cat);
      }
    }
    for (final r in correctionRows) {
      final pkg = r[LocalDbService.colPackageId]?.toString() ?? '';
      final cat = r[LocalDbService.colCategory]?.toString() ?? '';
      if (pkg.isNotEmpty && cat.isNotEmpty) {
        pkgCategoryMap[pkg] = cat;
      }
    }

    // ── 16. allowed_apps[] ──────────────────────────────────────────────────
    final sortedAllowedRows = List<Map<String, dynamic>>.from(allowedAppRows)
      ..sort((a, b) => (a[LocalDbService.colPackageId]?.toString() ?? '')
          .compareTo(b[LocalDbService.colPackageId]?.toString() ?? ''));
    final allowedAppsOut = sortedAllowedRows.map((r) {
      final pkg = r[LocalDbService.colPackageId]?.toString() ?? '';
      final basePkg = pkg.contains('#u') ? pkg.substring(0, pkg.indexOf('#u')) : pkg;
      final catId = pkgCategoryMap[pkg] ?? pkgCategoryMap[basePkg] ?? 'utility';
      final mode = r[LocalDbService.colMode]?.toString() ?? 'always';
      final source = r[LocalDbService.colSource]?.toString() ?? 'user';
      final effMs = (r[LocalDbService.colEffectiveFrom] as num?)?.toInt() ?? 0;
      final createdMs = (r[LocalDbService.colCreatedAt] as num?)?.toInt() ?? 0;
      final updatedMs = (r[LocalDbService.colUpdatedAt] as num?)?.toInt() ?? createdMs;
      final dailyLimit =
          (r[LocalDbService.colDailyAllowanceMinutes] as num?)?.toInt();
      final focusOnly =
          ((r[LocalDbService.colFocusOnly] as num?)?.toInt() ?? 0) == 1 ||
              mode == 'focus_only';
      final excludeBudget =
          ((r[LocalDbService.colExcludeFromBudget] as num?)?.toInt() ?? 0) == 1;

      String isoOrNow(int ms) => ms > 0
          ? formatIso8601WithOffset(
              DateTime.fromMillisecondsSinceEpoch(ms),
              overrideOffsetMinutes: offsetMinutes,
            )
          : nowIso;

      return {
        'package_id': pkg,
        'app_label': appLabelMap[pkg] ??
            appLabelMap[basePkg] ??
            _friendlyPackageName(basePkg),
        'category_id': catId,
        'category_name': _categoryNames[catId] ?? catId,
        'mode': mode,
        'source': source,
        'reason': r[LocalDbService.colReason]?.toString() ?? '',
        'exclude_from_budget': excludeBudget,
        'daily_allowance_minutes': dailyLimit,
        'focus_only': focusOnly,
        'effective_from_iso': effMs > 0 ? isoOrNow(effMs) : null,
        'created_at_iso': isoOrNow(createdMs),
        'updated_at_iso': isoOrNow(updatedMs),
      };
    }).toList();

    // ── 17. derived_insights ─────────────────────────────────────────────────
    final derivedInsights = _computeDerivedInsights(
      dailySummary: dailySummary,
      hourlyUsageRows: sortedHourly,
      appUsageRows: sortedAppRows,
      appLabelMap: appLabelMap,
      currentBudgets: defaultBudgets,
    );

    final notifJson = Map<String, dynamic>.from(
      (rawSettings['notification_preferences'] as Map?) ?? const {},
    );

    final firstDay = allDates.isNotEmpty ? allDates.first : '';
    final lastDay = allDates.isNotEmpty ? allDates.last : '';

    return <String, dynamic>{
      'meta': {
        'schema_version': schemaVersion,
        'exported_at': nowIso,
        'app_version': deviceMeta['appVersion']?.toString() ?? '1.2.0',
        'device': {
          'model': deviceMeta['deviceModel']?.toString() ?? 'Android Device',
          'android_version': deviceMeta['androidVersion']?.toString() ?? 'Unknown',
        },
        'timezone': deviceMeta['timezone']?.toString() ?? 'Local',
        'timezone_offset_minutes': offsetMinutes,
        'locale': deviceMeta['locale']?.toString() ?? 'en-US',
        'export_mode': compactMode ? 'compact' : 'full',
        'includes_account_info': includeAccountInfo,
        'account_info': rawAccount,
        'date_range': {
          'mode': dateRangeMode,
          'first_day': firstDay,
          'last_day': lastDay,
        },
        'record_counts': {
          'daily_summary_count': dailySummary.length,
          'hourly_usage_count': hourlyUsageOut.length,
          'app_usage_count': appUsageOut.length,
          'content_sessions_count': contentSessionsOut.length,
          'focus_sessions_count': focusSessionsOut.length,
          'nudge_events_count': nudgeEventsOut.length,
          'risk_predictions_count': riskPredictionsOut.length,
          'habit_windows_count': habitWindows.length,
          'category_corrections_count': categoryCorrectionsOut.length,
          'suggestion_history_count': suggestionHistoryOut.length,
          'allowed_apps_count': allowedAppsOut.length,
          'protection_events_count': protectionEventsOut.length,
        },
      },
      'ai_readme':
          'This JSON file is a self-describing, on-device behavioral and screen-time telemetry export produced by Attention Lens (schema 2.0.0). '
          'All durations are integers in minutes unless explicitly named *_percent, *_hours, or *_minutes_per_hour. All timestamps use ISO-8601 format with the local timezone offset. '
          'Categories are asymmetric: deep_work and learning are productive goal-type targets (up to 600 minutes/day each; higher completion_percent is better), while social, entertainment, and utility are limit-type categories monitored for overspending (exceeding budget_minutes triggers soft/hard nudges and pre-exhaustion warnings only on social and entertainment). '
          'Daily budgets follow a committed vs draft lifecycle: edits remain in draft until committed for a local calendar day, which locks Today until 12:00 AM local midnight; Tomorrow can be pre-committed independently. '
          'Risk predictions use a per-weekday Exponential Moving Average (EMA, decay=0.85) excluding days flagged is_outlier=true (such as travel or sick days), falling back to real-time burn rate when fewer than 3 matching non-outlier days exist. '
          'Questions a local AI can answer from this file include: Which hours or weekdays consistently cause Social or Entertainment overspend? Does Weekend Mode reduce total overshoot? Which apps or content splits derail Deep Work goals? Which nudge types or suggestions most often result in pivoted vs dismissed actions?',
      'taxonomy': {
        'categories': canonicalCategories.map((id) {
          final isGoal = id == 'deep_work' || id == 'learning';
          final alertable = alertableCategories.contains(id);
          return {
            'category_id': id,
            'category_name': _categoryNames[id] ?? id,
            'category_type': isGoal ? 'goal_type' : 'limit_type',
            'alertable': alertable,
            'min_budget_minutes': BudgetRulesService.minCategoryMinutes,
            'max_budget_minutes': BudgetRulesService.maxMinutesForCategory(id),
            'default_budget_minutes': BudgetRulesService.defaultAllocations[id]!,
            'meaning': _categoryMeanings[id] ?? '',
          };
        }).toList(),
        'nudge_triggers': [
          'pre_exhaustion',
          'near_limit',
          'overspend',
          'habit_window',
          'coach',
          'block_overlay_escape',
        ],
        'classification_tiers': [
          'user_correction',
          'tflite',
          'heuristic',
          'keyword',
          'content_detection',
        ],
      },
      'user_settings': {
        'committed_budgets_minutes': defaultBudgets,
        'draft_budgets_minutes': draftBudgets,
        'budgets_by_day_type': {
          'weekday': {
            'committed_budgets_minutes': defaultBudgets,
            'draft_budgets_minutes': draftBudgets,
          },
          'weekend': {
            'weekend_mode_enabled': weekendModeEnabled,
            'committed_budgets_minutes': defaultBudgets,
            'draft_budgets_minutes': draftBudgets,
          },
        },
        'budget_committed_today': rawSettings['budget_committed_today'] as bool? ?? false,
        'committed_for_date': rawSettings['committed_for_date']?.toString() ?? '',
        'tomorrow_precommit': rawSettings['tomorrow_precommit'] ?? const {},
        'weekend_mode_enabled': weekendModeEnabled,
        'notification_preferences': {
          'master_nudges_enabled': notifJson['masterNudgesEnabled'] as bool? ?? true,
          'budget_alerts_enabled': notifJson['budgetAlerts'] as bool? ?? true,
          'contextual_nudges_enabled': notifJson['contextualNudges'] as bool? ?? true,
          'weekly_summaries_enabled': notifJson['weeklySummaries'] as bool? ?? true,
          'critical_focus_overrides_enabled': notifJson['criticalFocusOverrides'] as bool? ?? false,
          'habit_prevention_enabled': notifJson['habitPreventionEnabled'] as bool? ?? true,
          'coach_enabled': notifJson['coachEnabled'] as bool? ?? true,
          'foreground_monitor_enabled': notifJson['foregroundMonitorEnabled'] as bool? ?? true,
          'warning_threshold_percent': (notifJson['warningThresholdPercent'] as num?)?.toInt() ?? 80,
        },
        'quiet_hours': {
          'enabled': notifJson['quietHoursEnabled'] as bool? ?? false,
          'start_time': notifJson['dndStartTime']?.toString() ?? '22:00',
          'end_time': notifJson['dndEndTime']?.toString() ?? '07:00',
        },
        'content_detection_enabled': !(notifJson['contentDetectionPaused'] as bool? ?? false),
        'protection_enabled': notifJson['protectionEnabled'] as bool? ?? true,
        'treat_focus_music_as_deep_work':
            notifJson['treatFocusMusicAsDeepWork'] as bool? ?? false,
        'protections': {
          'accessibility_guard_enabled': rawSettings['accessibility_guard_enabled'] as bool? ?? false,
          'foreground_monitor_enabled': notifJson['foregroundMonitorEnabled'] as bool? ?? true,
          'operating_mode': rawSettings['operating_mode']?.toString() ?? 'full',
          'payment_mode_used_today':
              (rawSettings['payment_mode_used_today'] as num?)?.toInt() ?? 0,
        },
        'theme_mode': rawSettings['theme_mode']?.toString() ?? 'light',
      },
      'daily_summary': dailySummary,
      'hourly_usage': hourlyUsageOut,
      'app_usage': appUsageOut,
      'content_sessions': contentSessionsOut,
      'focus_sessions': focusSessionsOut,
      'nudge_events': nudgeEventsOut,
      'risk_predictions': riskPredictionsOut,
      'ema_baselines': emaBaselines,
      'habit_windows': habitWindows,
      'category_corrections': categoryCorrectionsOut,
      'suggestion_history': suggestionHistoryOut,
      'allowed_apps': allowedAppsOut,
      'protection_events': protectionEventsOut,
      'derived_insights': derivedInsights,
    };
  }

  // ── Longitudinal Helpers ───────────────────────────────────────────────────

  static Map<String, dynamic> _computeEmaBaselines({
    required List<Map<String, dynamic>> dailyUsageRows,
    required int offsetMinutes,
  }) {
    final result = <String, dynamic>{};
    for (final catId in canonicalCategories) {
      final byDow = <int, List<Map<String, dynamic>>>{};
      for (final row in dailyUsageRows) {
        if (row[LocalDbService.colCategory]?.toString() != catId) continue;
        if (((row[LocalDbService.colIsOutlier] as num?)?.toInt() ?? 0) == 1) {
          continue;
        }
        final dateStr = row[LocalDbService.colDate]?.toString() ?? '';
        final dt = DateTime.tryParse(dateStr);
        final dow = (row[LocalDbService.colDayOfWeek] as num?)?.toInt() ??
            dt?.weekday ??
            1;
        byDow.putIfAbsent(dow, () => []).add(row);
      }

      final weekdaysOut = <String, dynamic>{};
      for (int dow = 1; dow <= 7; dow++) {
        final rows = List<Map<String, dynamic>>.from(byDow[dow] ?? const [])
          ..sort((a, b) => (b[LocalDbService.colDate]?.toString() ?? '')
              .compareTo(a[LocalDbService.colDate]?.toString() ?? ''));
        double weighted = 0.0;
        double weights = 0.0;
        double w = 1.0;
        for (final r in rows) {
          final mins = (r[LocalDbService.colMinutesSpent] as num?)?.toDouble() ?? 0.0;
          weighted += mins * w;
          weights += w;
          w *= 0.85;
        }
        final ema = weights > 0 ? weighted / weights : 0.0;
        final latestDate = rows.isNotEmpty
            ? (rows.first[LocalDbService.colDate]?.toString() ?? '')
            : '';
        final parsedLatest = DateTime.tryParse(latestDate);
        weekdaysOut[dow.toString()] = {
          'day_of_week_number': dow,
          'day_of_week_name': _dayName(dow),
          'ema_minutes': double.parse(ema.toStringAsFixed(1)),
          'sample_count': rows.length,
          'last_updated_iso': parsedLatest != null
              ? formatIso8601WithOffset(parsedLatest, overrideOffsetMinutes: offsetMinutes)
              : '',
        };
      }

      result[catId] = {
        'category_id': catId,
        'category_name': _categoryNames[catId] ?? catId,
        'weekdays': weekdaysOut,
      };
    }
    return result;
  }

  static List<Map<String, dynamic>> _computeHabitWindows({
    required List<Map<String, dynamic>> hourlyUsageRows,
    required Map<String, String> appLabelMap,
  }) {
    // Group by (category, hour) for recent distinct dates
    final distinctDates = hourlyUsageRows
        .map((r) => r[LocalDbService.colDate]?.toString() ?? '')
        .where((d) => d.isNotEmpty)
        .toSet()
        .toList()
      ..sort();
    final recent7 = distinctDates.length <= 7
        ? distinctDates.toSet()
        : distinctDates.sublist(distinctDates.length - 7).toSet();

    final byCatHour = <String, Map<String, int>>{};
    final pkgTotalsByCatHour = <String, Map<String, int>>{};
    for (final row in hourlyUsageRows) {
      final date = row[LocalDbService.colDate]?.toString() ?? '';
      if (!recent7.contains(date)) continue;
      final catId = row[LocalDbService.colCategory]?.toString() ?? 'utility';
      final hour = (row[LocalDbService.colHour] as num?)?.toInt() ?? 0;
      final mins = (row[LocalDbService.colMinutes] as num?)?.toInt() ?? 0;
      final pkg = row[LocalDbService.colPackageId]?.toString() ?? '';
      if (mins <= 0) continue;
      final key = '$catId|$hour';
      final perDay = byCatHour.putIfAbsent(key, () => {});
      perDay[date] = (perDay[date] ?? 0) + mins;
      if (pkg.isNotEmpty) {
        final pkgMap = pkgTotalsByCatHour.putIfAbsent(key, () => {});
        pkgMap[pkg] = (pkgMap[pkg] ?? 0) + mins;
      }
    }

    final out = <Map<String, dynamic>>[];
    for (final entry in byCatHour.entries) {
      final activeDays = entry.value.values.where((m) => m >= 10).length;
      if (activeDays < 2) continue;
      final parts = entry.key.split('|');
      final catId = parts[0];
      final hour = int.tryParse(parts[1]) ?? 0;
      final totalMins = entry.value.values.fold<int>(0, (s, v) => s + v);
      final avgMins = totalMins / entry.value.length;
      final topPkgs = (pkgTotalsByCatHour[entry.key]?.entries.toList() ?? [])
        ..sort((a, b) => b.value.compareTo(a.value));
      final hh = hour.toString().padLeft(2, '0');
      final nextHh = ((hour + 1) % 24).toString().padLeft(2, '0');

      out.add({
        'category_id': catId,
        'category_name': _categoryNames[catId] ?? catId,
        'hour_window_start_hour': hour,
        'hour_window_label': '$hh:00-$nextHh:00',
        'days_matched_out_of_7': activeDays,
        'avg_minutes_per_day': double.parse(avgMins.toStringAsFixed(1)),
        'top_apps': topPkgs.take(3).map((e) {
          return {
            'package_id': e.key,
            'app_label': appLabelMap[e.key] ?? _friendlyPackageName(e.key),
            'minutes_spent': e.value,
          };
        }).toList(),
      });
    }

    out.sort((a, b) {
      final cDays = (b['days_matched_out_of_7'] as int)
          .compareTo(a['days_matched_out_of_7'] as int);
      if (cDays != 0) return cDays;
      return (b['avg_minutes_per_day'] as double)
          .compareTo(a['avg_minutes_per_day'] as double);
    });
    return out;
  }

  static Map<String, dynamic> _computeDerivedInsights({
    required List<Map<String, dynamic>> dailySummary,
    required List<Map<String, dynamic>> hourlyUsageRows,
    required List<Map<String, dynamic>> appUsageRows,
    required Map<String, String> appLabelMap,
    required Map<String, int> currentBudgets,
  }) {
    if (dailySummary.isEmpty) {
      return {
        'weekly_averages_minutes': <Map<String, dynamic>>[],
        'best_day': <String, dynamic>{},
        'worst_day': <String, dynamic>{},
        'peak_usage_hours': <Map<String, dynamic>>[],
        'longest_budget_streaks': <Map<String, dynamic>>[],
        'category_trends_7d': <Map<String, dynamic>>[],
        'category_trends_30d': <Map<String, dynamic>>[],
        'top_10_apps': <Map<String, dynamic>>[],
        'productive_totals': {
          'deep_work_total_minutes': 0,
          'deep_work_target_minutes': 0,
          'learning_total_minutes': 0,
          'learning_target_minutes': 0,
          'combined_productive_minutes': 0,
          'combined_target_minutes': 0,
          'combined_completion_percent': 0.0,
        },
        'most_overspent_categories': <Map<String, dynamic>>[],
      };
    }

    final recent7 = dailySummary.length <= 7
        ? dailySummary
        : dailySummary.sublist(dailySummary.length - 7);
    final catSums7 = <String, int>{for (final c in canonicalCategories) c: 0};
    for (final day in recent7) {
      for (final c in (day['categories'] as List)) {
        final m = c as Map<String, dynamic>;
        final id = m['category_id'] as String;
        catSums7[id] = (catSums7[id] ?? 0) + (m['minutes_spent'] as int);
      }
    }
    final weeklyAverages = canonicalCategories.map((id) {
      final avg = (catSums7[id] ?? 0) / recent7.length;
      return {
        'category_id': id,
        'category_name': _categoryNames[id] ?? id,
        'avg_daily_minutes': double.parse(avg.toStringAsFixed(1)),
      };
    }).toList();

    // Best and worst day based on productive completion vs limit overspend
    Map<String, dynamic> bestDay = dailySummary.first;
    Map<String, dynamic> worstDay = dailySummary.first;
    double bestScore = -1e9;
    double worstScore = 1e9;
    int dwTotal = 0;
    int dwTarget = 0;
    int learnTotal = 0;
    int learnTarget = 0;

    final overspendTotals = <String, int>{};
    final overspendDays = <String, int>{};
    final currentStreaks = <String, int>{};
    final longestStreaks = <String, int>{};

    for (final day in dailySummary) {
      int prodMins = 0;
      int overMins = 0;
      for (final raw in (day['categories'] as List)) {
        final c = raw as Map<String, dynamic>;
        final id = c['category_id'] as String;
        final spent = c['minutes_spent'] as int;
        final budget = c['budget_minutes'] as int;
        final over = c['overspend_minutes'] as int;
        if (id == 'deep_work' || id == 'learning') {
          prodMins += spent;
        }
        if (id == 'deep_work') {
          dwTotal += spent;
          dwTarget += budget;
        } else if (id == 'learning') {
          learnTotal += spent;
          learnTarget += budget;
        }
        if (limitCategories.contains(id)) {
          if (over > 0) {
            overMins += over;
            overspendTotals[id] = (overspendTotals[id] ?? 0) + over;
            overspendDays[id] = (overspendDays[id] ?? 0) + 1;
            currentStreaks[id] = 0;
          } else {
            final next = (currentStreaks[id] ?? 0) + 1;
            currentStreaks[id] = next;
            if (next > (longestStreaks[id] ?? 0)) {
              longestStreaks[id] = next;
            }
          }
        }
      }
      final dayScore = prodMins - (overMins * 2.0);
      if (dayScore > bestScore) {
        bestScore = dayScore;
        bestDay = day;
      }
      if (dayScore < worstScore) {
        worstScore = dayScore;
        worstDay = day;
      }
    }

    // Peak usage hours
    final hourTotals = <int, int>{};
    for (final r in hourlyUsageRows) {
      final h = (r[LocalDbService.colHour] as num?)?.toInt() ?? 0;
      final m = (r[LocalDbService.colMinutes] as num?)?.toInt() ?? 0;
      hourTotals[h] = (hourTotals[h] ?? 0) + m;
    }
    final sortedHours = hourTotals.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final dayDenom = math.max(1, dailySummary.length);
    final peakHours = sortedHours.take(3).map((e) {
      final hh = e.key.toString().padLeft(2, '0');
      return {
        'hour_of_day': e.key,
        'hour_label': '$hh:00',
        'total_minutes': e.value,
        'avg_minutes_per_day': double.parse((e.value / dayDenom).toStringAsFixed(1)),
      };
    }).toList();

    // Top 10 apps overall
    final appTotals = <String, ({String name, String catId, int mins})>{};
    for (final r in appUsageRows) {
      final pkg = r[LocalDbService.colPackageId]?.toString() ?? '';
      final catId = r[LocalDbService.colCategory]?.toString() ?? 'utility';
      final mins = (r[LocalDbService.colMinutesSpent] as num?)?.toInt() ?? 0;
      final label = r[LocalDbService.colAppName]?.toString().split(' · ').first ??
          appLabelMap[pkg] ??
          _friendlyPackageName(pkg);
      if (pkg.isEmpty || mins <= 0) continue;
      final prev = appTotals[pkg];
      appTotals[pkg] = (
        name: prev?.name ?? label,
        catId: catId,
        mins: (prev?.mins ?? 0) + mins,
      );
    }
    final topApps = appTotals.entries.toList()
      ..sort((a, b) => b.value.mins.compareTo(a.value.mins));

    // Most overspent categories
    final overspentList = limitCategories.map((id) {
      return {
        'category_id': id,
        'category_name': _categoryNames[id] ?? id,
        'total_overspend_minutes': overspendTotals[id] ?? 0,
        'days_exceeded_count': overspendDays[id] ?? 0,
      };
    }).toList()
      ..sort((a, b) => (b['total_overspend_minutes'] as int)
          .compareTo(a['total_overspend_minutes'] as int));

    final combinedProd = dwTotal + learnTotal;
    final combinedTarget = dwTarget + learnTarget;

    return {
      'weekly_averages_minutes': weeklyAverages,
      'best_day': {
        'date': bestDay['date'],
        'total_screen_minutes': bestDay['total_screen_minutes'],
        'deep_work_completion_percent': bestDay['deep_work_completion_percent'],
        'learning_completion_percent': bestDay['learning_completion_percent'],
      },
      'worst_day': {
        'date': worstDay['date'],
        'total_screen_minutes': worstDay['total_screen_minutes'],
        'budgets_exceeded': worstDay['budgets_exceeded'],
      },
      'peak_usage_hours': peakHours,
      'longest_budget_streaks': limitCategories.map((id) {
        return {
          'category_id': id,
          'category_name': _categoryNames[id] ?? id,
          'longest_streak_days': longestStreaks[id] ?? 0,
        };
      }).toList(),
      'category_trends_7d': _computeTrends(dailySummary, windowDays: 7),
      'category_trends_30d': _computeTrends(dailySummary, windowDays: 30),
      'top_10_apps': topApps.take(10).map((e) {
        return {
          'package_id': e.key,
          'app_label': e.value.name,
          'category_id': e.value.catId,
          'category_name': _categoryNames[e.value.catId] ?? e.value.catId,
          'total_minutes_spent': e.value.mins,
        };
      }).toList(),
      'productive_totals': {
        'deep_work_total_minutes': dwTotal,
        'deep_work_target_minutes': dwTarget > 0 ? dwTarget : (currentBudgets['deep_work'] ?? 120),
        'learning_total_minutes': learnTotal,
        'learning_target_minutes': learnTarget > 0 ? learnTarget : (currentBudgets['learning'] ?? 60),
        'combined_productive_minutes': combinedProd,
        'combined_target_minutes': combinedTarget,
        'combined_completion_percent': combinedTarget > 0
            ? double.parse(((combinedProd * 100.0) / combinedTarget).toStringAsFixed(1))
            : 0.0,
      },
      'most_overspent_categories': overspentList,
    };
  }

  static List<Map<String, dynamic>> _computeTrends(
    List<Map<String, dynamic>> dailySummary, {
    required int windowDays,
  }) {
    final slice = dailySummary.length <= windowDays
        ? dailySummary
        : dailySummary.sublist(dailySummary.length - windowDays);
    if (slice.length < 2) {
      return canonicalCategories
          .map((id) => {
                'category_id': id,
                'category_name': _categoryNames[id] ?? id,
                'direction': 'flat',
                'delta_percent': 0.0,
              })
          .toList();
    }
    final mid = slice.length ~/ 2;
    final firstHalf = slice.sublist(0, mid);
    final secondHalf = slice.sublist(mid);

    return canonicalCategories.map((id) {
      double avgFor(List<Map<String, dynamic>> list) {
        int sum = 0;
        for (final day in list) {
          for (final raw in (day['categories'] as List)) {
            final c = raw as Map<String, dynamic>;
            if (c['category_id'] == id) sum += c['minutes_spent'] as int;
          }
        }
        return sum / math.max(1, list.length);
      }

      final a = avgFor(firstHalf);
      final b = avgFor(secondHalf);
      final deltaPct = a <= 0.1
          ? (b > 5 ? 100.0 : 0.0)
          : ((b - a) * 100.0) / a;
      final dir = deltaPct >= 5.0
          ? 'up'
          : (deltaPct <= -5.0 ? 'down' : 'flat');
      return {
        'category_id': id,
        'category_name': _categoryNames[id] ?? id,
        'direction': dir,
        'delta_percent': double.parse(deltaPct.toStringAsFixed(1)),
      };
    }).toList();
  }

  // ── Schema Validation, Preview & v1 -> v2 Migration ────────────────────────

  /// Parse and validate any exported JSON (v1 legacy or v2.0.0) and produce
  /// an [ImportPreview] ready for user confirmation.
  static ImportPreview inspectImportJson(
    String rawJson, {
    String fileName = 'backup.json',
    DateTime? now,
  }) {
    late final dynamic decoded;
    try {
      decoded = jsonDecode(rawJson);
    } catch (_) {
      return ImportPreview(
        isValid: false,
        errorMessage: 'Selected file is not valid JSON.',
        fileName: fileName,
        schemaVersion: 'unknown',
        isV1Migration: false,
        recordCounts: const {},
        normalizedV2Document: const {},
      );
    }

    if (decoded is! Map) {
      return ImportPreview(
        isValid: false,
        errorMessage: 'Backup root must be a JSON object.',
        fileName: fileName,
        schemaVersion: 'unknown',
        isV1Migration: false,
        recordCounts: const {},
        normalizedV2Document: const {},
      );
    }

    final root = Map<String, dynamic>.from(decoded);

    // Case A: Schema 2.x.x document
    if (root['meta'] is Map &&
        (root['meta'] as Map)['schema_version']?.toString().startsWith('2.') == true) {
      final meta = Map<String, dynamic>.from(root['meta'] as Map);
      final schemaVer = meta['schema_version']?.toString() ?? '2.0.0';
      if (root['daily_summary'] is! List || root['category_corrections'] is! List) {
        return ImportPreview(
          isValid: false,
          errorMessage: 'v2 backup is missing required daily_summary or category_corrections.',
          fileName: fileName,
          schemaVersion: schemaVer,
          isV1Migration: false,
          recordCounts: const {},
          normalizedV2Document: const {},
        );
      }

      Map<String, int>? importedBudgets;
      bool? weekendMode;
      bool explicitSameDayCommitted = false;
      String? committedForDate;
      NotificationPreferences? importedNotif;

      if (root['user_settings'] is Map) {
        final us = Map<String, dynamic>.from(root['user_settings'] as Map);
        final rawBudgets = us['draft_budgets_minutes'] ?? us['committed_budgets_minutes'];
        if (rawBudgets is Map) {
          final parsed = <String, int>{};
          for (final catId in canonicalCategories) {
            final v = rawBudgets[catId];
            if (v is! num) {
              return ImportPreview(
                isValid: false,
                errorMessage: 'Invalid budget entry for "$catId" in backup.',
                fileName: fileName,
                schemaVersion: schemaVer,
                isV1Migration: false,
                recordCounts: const {},
                normalizedV2Document: const {},
              );
            }
            parsed[catId] = v.round();
          }
          final check = BudgetRulesService.validateAllocations(parsed);
          if (!check.isValid) {
            return ImportPreview(
              isValid: false,
              errorMessage: check.errorMessage ?? 'Imported budgets fail validation.',
              fileName: fileName,
              schemaVersion: schemaVer,
              isV1Migration: false,
              recordCounts: const {},
              normalizedV2Document: const {},
            );
          }
          importedBudgets = parsed;
        }
        weekendMode = us['weekend_mode_enabled'] as bool?;
        explicitSameDayCommitted = us['budget_committed_today'] as bool? ?? false;
        final cfd = us['committed_for_date']?.toString().trim();
        committedForDate = (cfd != null && cfd.isNotEmpty) ? cfd : null;

        if (us['notification_preferences'] is Map) {
          final np = Map<String, dynamic>.from(us['notification_preferences'] as Map);
          final qh = (us['quiet_hours'] is Map)
              ? Map<String, dynamic>.from(us['quiet_hours'] as Map)
              : const <String, dynamic>{};
          importedNotif = NotificationPreferences(
            protectionEnabled:
                us['protection_enabled'] as bool? ?? true,
            masterNudgesEnabled: np['master_nudges_enabled'] as bool? ?? true,
            budgetAlerts: np['budget_alerts_enabled'] as bool? ?? true,
            contextualNudges: np['contextual_nudges_enabled'] as bool? ?? true,
            weeklySummaries: np['weekly_summaries_enabled'] as bool? ?? true,
            criticalFocusOverrides:
                np['critical_focus_overrides_enabled'] as bool? ?? false,
            habitPreventionEnabled: np['habit_prevention_enabled'] as bool? ?? true,
            coachEnabled: np['coach_enabled'] as bool? ?? true,
            foregroundMonitorEnabled:
                np['foreground_monitor_enabled'] as bool? ?? true,
            contentDetectionPaused:
                !(us['content_detection_enabled'] as bool? ?? true),
            warningThresholdPercent:
                (np['warning_threshold_percent'] as num?)?.toInt() ?? 80,
            quietHoursEnabled: qh['enabled'] as bool? ?? false,
            dndStartTime: qh['start_time']?.toString() ?? '22:00',
            dndEndTime: qh['end_time']?.toString() ?? '07:00',
          );
        }
      }

      // Validate optional allowed_apps section if present
      if (root.containsKey('allowed_apps')) {
        final err = _validateAllowedAppsList(root['allowed_apps']);
        if (err != null) {
          return ImportPreview(
            isValid: false,
            errorMessage: err,
            fileName: fileName,
            schemaVersion: schemaVer,
            isV1Migration: false,
            recordCounts: const {},
            normalizedV2Document: const {},
          );
        }
      }

      final counts = <String, int>{
        'daily_summary': (root['daily_summary'] as List).length,
        'app_usage': _listLen(root['app_usage']),
        'hourly_usage': _listLen(root['hourly_usage']),
        'content_sessions': _listLen(root['content_sessions']),
        'focus_sessions': _listLen(root['focus_sessions']),
        'nudge_events': _listLen(root['nudge_events']),
        'category_corrections': (root['category_corrections'] as List).length,
        'allowed_apps': _listLen(root['allowed_apps']),
        'protection_events': _listLen(root['protection_events']),
      };

      final dailyList = _castRows(root['daily_summary']);
      final dr = meta['date_range'] is Map
          ? Map<String, dynamic>.from(meta['date_range'] as Map)
          : const <String, dynamic>{};
      final start = (dr['first_day']?.toString().isNotEmpty == true)
          ? dr['first_day'].toString()
          : (dailyList.isNotEmpty ? dailyList.first['date']?.toString() : null);
      final end = (dr['last_day']?.toString().isNotEmpty == true)
          ? dr['last_day'].toString()
          : (dailyList.isNotEmpty ? dailyList.last['date']?.toString() : null);

      return ImportPreview(
        isValid: true,
        fileName: fileName,
        schemaVersion: schemaVer,
        isV1Migration: false,
        dateRangeStart: start,
        dateRangeEnd: end,
        recordCounts: counts,
        importedBudgets: importedBudgets,
        importedWeekendMode: weekendMode,
        explicitSameDayCommitted: explicitSameDayCommitted,
        importedCommittedDate: committedForDate,
        importedNotificationPrefs: importedNotif,
        normalizedV2Document: root,
      );
    }

    // Case B: Legacy v1 / v1.1 export migration (`daily_usage` + `corrections`)
    if (root['daily_usage'] is List && root['corrections'] is List) {
      return _migrateV1ToPreview(root, fileName: fileName, now: now ?? DateTime.now());
    }

    return ImportPreview(
      isValid: false,
      errorMessage: 'Unrecognized backup format. Expected Attention Lens v1 or v2 JSON.',
      fileName: fileName,
      schemaVersion: root['schema_version']?.toString() ?? 'unknown',
      isV1Migration: false,
      recordCounts: const {},
      normalizedV2Document: const {},
    );
  }

  static ImportPreview _migrateV1ToPreview(
    Map<String, dynamic> v1, {
    required String fileName,
    required DateTime now,
  }) {
    final legacyVer = v1['schema_version']?.toString() ?? '1';
    Map<String, int>? validatedBudgets;
    if (v1['budgets'] is Map) {
      final rawB = Map<String, dynamic>.from(v1['budgets'] as Map);
      final parsed = <String, int>{};
      for (final catId in canonicalCategories) {
        final val = rawB[catId];
        if (val is! num) {
          return ImportPreview(
            isValid: false,
            errorMessage: 'Invalid budget entry for "$catId" in v1 backup.',
            fileName: fileName,
            schemaVersion: legacyVer,
            isV1Migration: true,
            recordCounts: const {},
            normalizedV2Document: const {},
          );
        }
        parsed[catId] = val.round();
      }
      final check = BudgetRulesService.validateAllocations(parsed);
      if (!check.isValid) {
        return ImportPreview(
          isValid: false,
          errorMessage: check.errorMessage ?? 'Imported v1 budgets fail validation.',
          fileName: fileName,
          schemaVersion: legacyVer,
          isV1Migration: true,
          recordCounts: const {},
          normalizedV2Document: const {},
        );
      }
      validatedBudgets = parsed;
    }

    final bundle = <String, dynamic>{
      'now_iso': formatIso8601WithOffset(now),
      'now_date_key': BudgetRulesService.dateKey(now),
      'timezone_offset_minutes': now.timeZoneOffset.inMinutes,
      'date_range_mode': 'all',
      'compact_mode': false,
      'include_account_info': false,
      'account_info': const <String, String>{},
      'device_meta': const {
        'deviceModel': 'Migrated Backup',
        'androidVersion': 'Unknown',
        'appVersion': '1.x',
      },
      'user_settings_raw': {
        'committed_budgets_minutes':
            validatedBudgets ?? BudgetRulesService.defaultAllocations,
        'draft_budgets_minutes':
            validatedBudgets ?? BudgetRulesService.defaultAllocations,
        'weekend_mode_enabled': false,
        'committed_weekend_mode_enabled': false,
        'budget_committed_today': false, // Never auto-lock Today from v1 migration!
        'committed_for_date': '',
        'tomorrow_precommit': const {},
        'notification_preferences': const NotificationPreferences().toJson(),
        'accessibility_guard_enabled': false,
        'theme_mode': 'light',
      },
      'daily_usage': v1['daily_usage'] ?? const [],
      'hourly_usage': v1['hourly_usage'] ?? const [],
      'daily_app_usage': const [],
      'daily_budget_snapshots': const [],
      'content_sessions': const [],
      'focus_sessions': v1['focus_sessions'] ?? const [],
      'nudge_events': v1['nudge_events'] ?? const [],
      'risk_predictions': const [],
      'correction_rows': v1['corrections'] ?? const [],
      'content_override_rows': v1['content_overrides'] ?? const [],
      'suggestion_history': const [],
      'allowed_apps': const [],
    };

    final v2Doc = buildExportDocumentFromBundle(bundle);
    final dailyList = _castRows(v2Doc['daily_summary']);
    final counts = <String, int>{
      'daily_summary': dailyList.length,
      'app_usage': 0,
      'hourly_usage': _listLen(v2Doc['hourly_usage']),
      'content_sessions': 0,
      'focus_sessions': _listLen(v2Doc['focus_sessions']),
      'nudge_events': _listLen(v2Doc['nudge_events']),
      'category_corrections': _listLen(v2Doc['category_corrections']),
      'allowed_apps': _listLen(v2Doc['allowed_apps']),
    };

    return ImportPreview(
      isValid: true,
      fileName: fileName,
      schemaVersion: '$legacyVer -> 2.0.0',
      isV1Migration: true,
      dateRangeStart: dailyList.isNotEmpty ? dailyList.first['date']?.toString() : null,
      dateRangeEnd: dailyList.isNotEmpty ? dailyList.last['date']?.toString() : null,
      recordCounts: counts,
      importedBudgets: validatedBudgets,
      importedWeekendMode: false,
      explicitSameDayCommitted: false,
      importedCommittedDate: null,
      normalizedV2Document: v2Doc,
    );
  }

  /// Apply a validated [ImportPreview] cleanly into SQLite & SharedPreferences.
  /// Never auto-locks Today unless both committed flags and today's local date match.
  static Future<ImportApplyResult> applyImport({
    required LocalDbService db,
    required SharedPreferences prefs,
    required ImportPreview preview,
    String? uid,
    DateTime? now,
  }) async {
    if (!preview.isValid) {
      return ImportApplyResult(
        success: false,
        message: preview.errorMessage ?? 'Invalid backup preview.',
        totalRowsApplied: 0,
      );
    }

    final doc = preview.normalizedV2Document;
    final applied = await db.applyNormalizedV2Import(doc);

    if (preview.importedBudgets != null) {
      await BudgetRulesService.applyImportedBudgets(
        prefs,
        allocations: preview.importedBudgets!,
        weekendMode: preview.importedWeekendMode ?? false,
        explicitSameDayCommitted: preview.explicitSameDayCommitted,
        committedForDate: preview.importedCommittedDate,
        now: now,
        uid: uid,
      );
    }

    if (preview.importedNotificationPrefs != null) {
      await prefs.setString(
        'notification_preferences_v1',
        jsonEncode(preview.importedNotificationPrefs!.toJson()),
      );
    }

    try {
      await db.mirrorFlatAllowlistToPrefs(prefs);
      await EnforcementSnapshotService.buildAndSyncSnapshot(
        prefs: prefs,
        db: db,
        now: now,
        uid: uid,
        pushToNativeChannel: false,
      );
    } catch (_) {}

    return ImportApplyResult(
      success: true,
      message: preview.isV1Migration
          ? 'Migrated v1 backup and restored $applied records.'
          : 'Restored $applied records from v2 export.',
      totalRowsApplied: applied,
    );
  }

  // ── Internal Parsing Helpers ───────────────────────────────────────────────

  static List<Map<String, dynamic>> _castRows(dynamic raw) {
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
  }

  static int _listLen(dynamic raw) => raw is List ? raw.length : 0;

  static const Set<String> _validAllowedModes = {
    'always',
    'focus_only',
    'daily_allowance',
  };
  static const Set<String> _validAllowedSources = {
    'system',
    'default',
    'preset',
    'suggested',
    'user',
  };

  static String? _validateAllowedAppsList(dynamic raw) {
    if (raw is! List) {
      return 'Invalid allowed_apps section: expected a JSON array.';
    }
    for (int i = 0; i < raw.length; i++) {
      final item = raw[i];
      if (item is! Map) {
        return 'Invalid allowed_apps[$i]: expected an object.';
      }
      final pkg = item['package_id']?.toString().trim() ?? '';
      if (pkg.isEmpty) {
        return 'Invalid allowed_apps[$i]: package_id must be non-empty.';
      }
      final mode = item['mode']?.toString() ?? 'always';
      if (!_validAllowedModes.contains(mode)) {
        return 'Invalid allowed_apps[$i]: unsupported mode "$mode".';
      }
      final src = item['source']?.toString() ?? 'user';
      if (!_validAllowedSources.contains(src)) {
        return 'Invalid allowed_apps[$i]: unsupported source "$src".';
      }
      final limit = item['daily_allowance_minutes'];
      if (limit != null && (limit is! num || limit.toInt() <= 0)) {
        return 'Invalid allowed_apps[$i]: daily_allowance_minutes must be > 0 or null.';
      }
      final effIso = item['effective_from_iso'];
      if (effIso != null &&
          effIso.toString().isNotEmpty &&
          DateTime.tryParse(effIso.toString()) == null) {
        return 'Invalid allowed_apps[$i]: effective_from_iso is not valid ISO-8601.';
      }
    }
    return null;
  }

  static Map<String, int> _normalizeBudgetMap(dynamic raw) {
    final fallback = Map<String, int>.from(BudgetRulesService.defaultAllocations);
    if (raw is! Map) return fallback;
    final m = <String, int>{};
    for (final k in canonicalCategories) {
      final v = raw[k];
      m[k] = (v is num)
          ? BudgetRulesService.clampMinutes(k, v.round())
          : fallback[k]!;
    }
    return m;
  }

  static Map<String, int>? _decodeAllocJson(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final dec = jsonDecode(raw);
      if (dec is! Map) return null;
      return _normalizeBudgetMap(dec);
    } catch (_) {
      return null;
    }
  }

  static String _extractDate(String? iso) {
    if (iso == null || iso.isEmpty) return '';
    if (iso.length >= 10 && RegExp(r'^\d{4}-\d{2}-\d{2}').hasMatch(iso)) {
      return iso.substring(0, 10);
    }
    final parsed = DateTime.tryParse(iso);
    return parsed != null ? BudgetRulesService.dateKey(parsed) : '';
  }

  static String _friendlyPackageName(String pkg) {
    if (pkg.isEmpty) return 'Unknown App';
    final segs = pkg.split('.');
    final last = segs.lastWhere((s) => s.isNotEmpty, orElse: () => pkg);
    if (last.isEmpty) return pkg;
    return last[0].toUpperCase() + last.substring(1);
  }

  /// Helper wrapping Riverpod-driven full export + native Downloads save.
  static Future<ExportSavedFile> runExportToDownloads({
    required WidgetRef ref,
    required ExportOptions options,
  }) async {
    final db = ref.read(localDbServiceProvider);
    final prefs = ref.read(sharedPreferencesProvider);
    final notif = ref.read(notificationPrefsProvider);
    final accEnabled =
        ref.read(accessibilityEnabledProvider).valueOrNull ?? false;
    final uid = prefs.getString(BudgetRulesService.kActiveBudgetUid);
    final service = ExportService();

    final jsonStr = await service.generateExportJson(
      db: db,
      prefs: prefs,
      options: options,
      notificationPreferences: notif,
      accessibilityEnabled: accEnabled,
      themeMode: prefs.getString('attention_lens_theme_mode') ?? 'light',
      activeUid: uid,
    );

    return service.saveToDownloads(
      jsonContent: jsonStr,
      fileName: timestampFileName(),
    );
  }
}

final exportServiceProvider = Provider<ExportService>((ref) => ExportService());
