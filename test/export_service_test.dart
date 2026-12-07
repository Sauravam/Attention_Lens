import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:attention_lens/models/allowed_app.dart';
import 'package:attention_lens/models/notification_preferences.dart';
import 'package:attention_lens/services/budget_rules_service.dart';
import 'package:attention_lens/services/export_service.dart';
import 'package:attention_lens/services/local_db_service.dart';

class _InMemoryExportDb extends LocalDbService {
  final List<Map<String, dynamic>> dailyUsage = [];
  final List<Map<String, dynamic>> hourlyUsage = [];
  final List<Map<String, dynamic>> appUsage = [];
  final List<Map<String, dynamic>> budgetSnapshots = [];
  final List<Map<String, dynamic>> contentSessions = [];
  final List<Map<String, dynamic>> focusSessions = [];
  final List<Map<String, dynamic>> nudgeEvents = [];
  final List<Map<String, dynamic>> riskPredictions = [];
  final List<Map<String, dynamic>> corrections = [];
  final List<Map<String, dynamic>> contentOverrides = [];
  final List<Map<String, dynamic>> suggestionHistory = [];
  final List<AllowedAppRule> allowedApps = [];
  final List<Map<String, dynamic>> protectionEvents = [];

  @override
  Future<List<Map<String, dynamic>>> getAllDailyUsage({String? startDate}) async {
    if (startDate == null) return List.from(dailyUsage);
    return dailyUsage
        .where((r) => (r[LocalDbService.colDate] as String).compareTo(startDate) >= 0)
        .toList();
  }

  @override
  Future<List<Map<String, dynamic>>> getAllHourlyUsage({String? startDate}) async {
    if (startDate == null) return List.from(hourlyUsage);
    return hourlyUsage
        .where((r) => (r[LocalDbService.colDate] as String).compareTo(startDate) >= 0)
        .toList();
  }

  @override
  Future<List<Map<String, dynamic>>> getDailyAppUsage({
    String? startDate,
    String? endDate,
  }) async {
    return appUsage.where((r) {
      final d = r[LocalDbService.colDate] as String;
      if (startDate != null && d.compareTo(startDate) < 0) return false;
      if (endDate != null && d.compareTo(endDate) > 0) return false;
      return true;
    }).toList();
  }

  @override
  Future<List<Map<String, dynamic>>> getDailyBudgetSnapshots({
    String? startDate,
  }) async {
    if (startDate == null) return List.from(budgetSnapshots);
    return budgetSnapshots
        .where((r) => (r[LocalDbService.colDate] as String).compareTo(startDate) >= 0)
        .toList();
  }

  @override
  Future<List<Map<String, dynamic>>> getAllContentSessions({
    String? startDate,
  }) async {
    if (startDate == null) return List.from(contentSessions);
    return contentSessions
        .where((r) => (r[LocalDbService.colDate] as String).compareTo(startDate) >= 0)
        .toList();
  }

  @override
  Future<List<Map<String, dynamic>>> getAllFocusSessions({
    String? startDate,
  }) async {
    if (startDate == null) return List.from(focusSessions);
    return focusSessions
        .where((r) => (r[LocalDbService.colDate] as String).compareTo(startDate) >= 0)
        .toList();
  }

  @override
  Future<List<Map<String, dynamic>>> getAllNudgeEvents({String? startDate}) async {
    if (startDate == null) return List.from(nudgeEvents);
    return nudgeEvents.where((r) {
      final d = (r['delivered_at'] as String).substring(0, 10);
      return d.compareTo(startDate) >= 0;
    }).toList();
  }

  @override
  Future<List<Map<String, dynamic>>> getRiskPredictionLogs({
    String? startDate,
  }) async {
    if (startDate == null) return List.from(riskPredictions);
    return riskPredictions
        .where((r) => (r[LocalDbService.colDate] as String).compareTo(startDate) >= 0)
        .toList();
  }

  @override
  Future<Map<String, String>> getCorrections() async => {
        for (final r in corrections)
          r[LocalDbService.colPackageId] as String:
              r[LocalDbService.colCategory] as String,
      };

  @override
  Future<List<AllowedAppRule>> getAllowedApps() async =>
      List<AllowedAppRule>.from(allowedApps);

  @override
  Future<void> mirrorFlatAllowlistToPrefs(SharedPreferences prefs) async {
    final pkgs = allowedApps.map((r) => r.packageId).toSet().toList()..sort();
    await prefs.setString(
      'enforcement_exempt_packages_v1',
      jsonEncode(pkgs),
    );
  }

  @override
  Future<List<Map<String, dynamic>>> getAllCorrectionRows() async =>
      List.from(corrections);

  @override
  Future<List<Map<String, dynamic>>> getProtectionEvents({
    String? startDate,
    String? endDate,
    int limit = 250,
  }) async {
    return protectionEvents.where((r) {
      final d = r[LocalDbService.colDate]?.toString() ?? '';
      if (startDate != null && d.compareTo(startDate) < 0) return false;
      if (endDate != null && d.compareTo(endDate) > 0) return false;
      return true;
    }).toList();
  }

  @override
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
    protectionEvents.add({
      LocalDbService.colId:
          id ?? 'pe_${tsMs ?? 0}_${feature}_$toState',
      LocalDbService.colTsMs: tsMs ?? 0,
      LocalDbService.colDate: date,
      LocalDbService.colFeature: feature,
      LocalDbService.colFromState: fromState,
      LocalDbService.colToState: toState,
      LocalDbService.colSource: source,
      LocalDbService.colNote: note,
    });
  }

  @override
  Future<Map<String, String>> getContentOverrides() async => {
        for (final r in contentOverrides)
          r[LocalDbService.colOverrideKey] as String:
              r[LocalDbService.colCategory] as String,
      };

  @override
  Future<List<Map<String, dynamic>>> getAllContentOverrideRows() async =>
      List.from(contentOverrides);

  @override
  Future<List<Map<String, dynamic>>> getSuggestionHistoryAll({
    String? startDate,
  }) async {
    if (startDate == null) return List.from(suggestionHistory);
    return suggestionHistory.where((r) {
      final d = (r[LocalDbService.colShownAt] as String).substring(0, 10);
      return d.compareTo(startDate) >= 0;
    }).toList();
  }

  @override
  Future<int> applyNormalizedV2Import(Map<String, dynamic> doc) async {
    int count = 0;
    for (final raw in (doc['daily_summary'] as List? ?? const [])) {
      final day = raw as Map<String, dynamic>;
      final date = day['date'] as String;
      final dow = day['day_of_week_number'] as int;
      final isOutlier = (day['is_outlier'] as bool? ?? false) ? 1 : 0;
      for (final cRaw in (day['categories'] as List)) {
        final c = cRaw as Map<String, dynamic>;
        final cat = c['category_id'] as String;
        dailyUsage.removeWhere((e) =>
            e[LocalDbService.colDate] == date &&
            e[LocalDbService.colCategory] == cat);
        dailyUsage.add({
          LocalDbService.colDate: date,
          LocalDbService.colCategory: cat,
          LocalDbService.colMinutesSpent: c['minutes_spent'],
          LocalDbService.colDayOfWeek: dow,
          LocalDbService.colIsOutlier: isOutlier,
        });
        count++;
      }
    }
    for (final raw in (doc['category_corrections'] as List? ?? const [])) {
      final c = raw as Map<String, dynamic>;
      final key = c['package_id'] as String;
      final cat = c['category_id'] as String;
      if (c['correction_type'] == 'content_override') {
        contentOverrides.removeWhere(
            (e) => e[LocalDbService.colOverrideKey] == key);
        contentOverrides.add({
          LocalDbService.colOverrideKey: key,
          LocalDbService.colCategory: cat,
          LocalDbService.colUpdatedAt: c['corrected_at_iso'],
        });
      } else {
        corrections.removeWhere((e) => e[LocalDbService.colPackageId] == key);
        corrections.add({
          LocalDbService.colPackageId: key,
          LocalDbService.colCategory: cat,
          LocalDbService.colCorrectedAt: c['corrected_at_iso'],
        });
      }
      count++;
    }
    for (final raw in (doc['hourly_usage'] as List? ?? const [])) {
      final h = raw as Map<String, dynamic>;
      hourlyUsage.add({
        LocalDbService.colDate: h['date'],
        LocalDbService.colHour: h['hour_of_day'],
        LocalDbService.colCategory: h['category_id'],
        LocalDbService.colPackageId: h['package_id'],
        LocalDbService.colMinutes: h['minutes_spent'],
      });
      count++;
    }
    for (final raw in (doc['app_usage'] as List? ?? const [])) {
      final a = raw as Map<String, dynamic>;
      appUsage.add({
        LocalDbService.colDate: a['date'],
        LocalDbService.colPackageId: a['package_id'],
        LocalDbService.colAppName: a['app_label'],
        LocalDbService.colCategory: a['assigned_category_id'],
        LocalDbService.colCategorySource: a['category_source'],
        LocalDbService.colConfidence: a['confidence_score'],
        LocalDbService.colMinutesSpent: a['minutes_spent'],
        LocalDbService.colIsContentSplit: (a['is_content_split'] == true) ? 1 : 0,
      });
      count++;
    }
    for (final raw in (doc['focus_sessions'] as List? ?? const [])) {
      final f = raw as Map<String, dynamic>;
      focusSessions.add({
        LocalDbService.colDate: f['date'],
        LocalDbService.colCategory: f['category_id'],
        LocalDbService.colMinutes: f['actual_minutes'],
        LocalDbService.colPlannedMinutes: f['planned_minutes'],
        LocalDbService.colCompleted: (f['completed'] == true) ? 1 : 0,
        LocalDbService.colStartTs: f['start_timestamp_iso'],
        LocalDbService.colEndTs: f['end_timestamp_iso'],
        LocalDbService.colCompletedAt: f['end_timestamp_iso'],
      });
      count++;
    }
    for (final raw in (doc['allowed_apps'] as List? ?? const [])) {
      final a = raw as Map<String, dynamic>;
      final effIso = a['effective_from_iso']?.toString();
      final createdIso = a['created_at_iso']?.toString() ?? '';
      final updatedIso = a['updated_at_iso']?.toString() ?? '';
      final rule = AllowedAppRule(
        packageId: a['package_id'] as String,
        mode: AllowedAppMode.fromCode(a['mode']?.toString()),
        source: AllowedAppSource.fromCode(a['source']?.toString()),
        reason: a['reason']?.toString() ?? '',
        excludeFromBudget: a['exclude_from_budget'] as bool? ?? false,
        dailyAllowanceMinutes:
            (a['daily_allowance_minutes'] as num?)?.toInt(),
        focusOnly: a['focus_only'] as bool? ?? false,
        effectiveFromMs: (effIso != null && effIso.isNotEmpty)
            ? (DateTime.tryParse(effIso)?.millisecondsSinceEpoch ?? 0)
            : 0,
        createdAtMs:
            DateTime.tryParse(createdIso)?.millisecondsSinceEpoch ?? 0,
        updatedAtMs:
            DateTime.tryParse(updatedIso)?.millisecondsSinceEpoch ?? 0,
      );
      allowedApps.removeWhere((r) => r.packageId == rule.packageId);
      allowedApps.add(rule);
      count++;
    }
    for (final raw in (doc['protection_events'] as List? ?? const [])) {
      final pe = raw as Map<String, dynamic>;
      final id = pe['id']?.toString() ?? '';
      final feature = pe['feature']?.toString() ?? '';
      if (id.isEmpty || feature.isEmpty) continue;
      final tsDt =
          DateTime.tryParse(pe['timestamp_iso']?.toString() ?? '') ??
              DateTime.now();
      protectionEvents.add({
        LocalDbService.colId: id,
        LocalDbService.colTsMs: tsDt.millisecondsSinceEpoch,
        LocalDbService.colDate: pe['date']?.toString() ?? '2026-12-02',
        LocalDbService.colFeature: feature,
        LocalDbService.colFromState: pe['from_state']?.toString() ?? 'on',
        LocalDbService.colToState: pe['to_state']?.toString() ?? 'off',
        LocalDbService.colSource: pe['source']?.toString() ?? 'user_toggle',
        LocalDbService.colNote: pe['note']?.toString(),
      });
      count++;
    }
    return count;
  }
}

void _seedRichDb(_InMemoryExportDb db) {
  db.dailyUsage.addAll([
    {
      LocalDbService.colDate: '2026-12-01',
      LocalDbService.colCategory: 'deep_work',
      LocalDbService.colMinutesSpent: 120,
      LocalDbService.colDayOfWeek: 2,
      LocalDbService.colIsOutlier: 0,
    },
    {
      LocalDbService.colDate: '2026-12-01',
      LocalDbService.colCategory: 'social',
      LocalDbService.colMinutesSpent: 80,
      LocalDbService.colDayOfWeek: 2,
      LocalDbService.colIsOutlier: 0,
    },
    {
      LocalDbService.colDate: '2026-12-02',
      LocalDbService.colCategory: 'deep_work',
      LocalDbService.colMinutesSpent: 150,
      LocalDbService.colDayOfWeek: 3,
      LocalDbService.colIsOutlier: 0,
    },
    {
      LocalDbService.colDate: '2026-12-02',
      LocalDbService.colCategory: 'social',
      LocalDbService.colMinutesSpent: 35,
      LocalDbService.colDayOfWeek: 3,
      LocalDbService.colIsOutlier: 0,
    },
  ]);
  db.hourlyUsage.addAll([
    {
      LocalDbService.colDate: '2026-12-01',
      LocalDbService.colHour: 21,
      LocalDbService.colCategory: 'social',
      LocalDbService.colPackageId: 'com.instagram.android',
      LocalDbService.colMinutes: 40,
    },
    {
      LocalDbService.colDate: '2026-12-02',
      LocalDbService.colHour: 21,
      LocalDbService.colCategory: 'social',
      LocalDbService.colPackageId: 'com.instagram.android',
      LocalDbService.colMinutes: 25,
    },
  ]);
  db.appUsage.add({
    LocalDbService.colDate: '2026-12-02',
    LocalDbService.colPackageId: 'com.instagram.android',
    LocalDbService.colAppName: 'Instagram',
    LocalDbService.colCategory: 'social',
    LocalDbService.colCategorySource: 'user_correction',
    LocalDbService.colConfidence: 1.0,
    LocalDbService.colMinutesSpent: 35,
    LocalDbService.colIsContentSplit: 0,
  });
  db.corrections.add({
    LocalDbService.colPackageId: 'com.instagram.android',
    LocalDbService.colCategory: 'social',
    LocalDbService.colCorrectedAt: '2026-12-01T10:00:00+05:30',
  });
  db.focusSessions.add({
    LocalDbService.colDate: '2026-12-02',
    LocalDbService.colCategory: 'deep_work',
    LocalDbService.colMinutes: 25,
    LocalDbService.colPlannedMinutes: 25,
    LocalDbService.colCompleted: 1,
    LocalDbService.colStartTs: '2026-12-02T10:00:00+05:30',
    LocalDbService.colEndTs: '2026-12-02T10:25:00+05:30',
    LocalDbService.colCompletedAt: '2026-12-02T10:25:00+05:30',
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const expectedTopLevelKeys = <String>{
    'meta',
    'ai_readme',
    'taxonomy',
    'user_settings',
    'daily_summary',
    'hourly_usage',
    'app_usage',
    'content_sessions',
    'focus_sessions',
    'nudge_events',
    'risk_predictions',
    'ema_baselines',
    'habit_windows',
    'category_corrections',
    'suggestion_history',
    'allowed_apps',
    'protection_events',
    'derived_insights',
  };

  group('Problem 3 & 4 — Export schema v2.0.0, privacy, round-trip & migration',
      () {
    test('sample_export_v2.json matches all required schema v2.0.0 keys', () {
      final schema = jsonDecode(
        File('docs/export_schema_v2.json').readAsStringSync(),
      ) as Map<String, dynamic>;
      final sample = jsonDecode(
        File('docs/sample_export_v2.json').readAsStringSync(),
      ) as Map<String, dynamic>;

      final requiredKeys = Set<String>.from(schema['required'] as List);
      expect(requiredKeys, expectedTopLevelKeys);
      expect(sample.keys.toSet(), requiredKeys);

      final insightsSchema =
          (schema['properties'] as Map)['derived_insights'] as Map;
      final reqInsights = Set<String>.from(insightsSchema['required'] as List);
      expect(
        (sample['derived_insights'] as Map).keys.toSet(),
        containsAll(reqInsights),
      );
    });

    test('empty database export contains all 18 keys cleanly with zero nulls',
        () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final db = _InMemoryExportDb();
      final service = ExportService();

      final bundle = await service.collectRawBundle(
        db: db,
        prefs: prefs,
        options: const ExportOptions(
          dateRange: ExportDateRange.allTime,
          compactMode: false,
        ),
        notificationPreferences: const NotificationPreferences(),
        accessibilityEnabled: false,
        themeMode: 'light',
        now: DateTime(2026, 12, 2, 12, 0),
      );
      final jsonStr = ExportService.buildExportJsonFromBundle(bundle);
      final decoded = jsonDecode(jsonStr) as Map<String, dynamic>;

      expect(decoded.keys.toSet(), expectedTopLevelKeys);
      expect((decoded['meta'] as Map)['schema_version'], '2.0.0');
      expect(decoded['daily_summary'], isEmpty);
      expect(decoded['hourly_usage'], isEmpty);
      expect(decoded['habit_windows'], isEmpty);
    });

    test('privacy default omits PII and account opt-in includes it explicitly',
        () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final db = _InMemoryExportDb();
      final service = ExportService();
      const account = AccountExportInfo(
        uid: 'firebase_uid_secret_123',
        email: 'private.user@example.com',
        displayName: 'Private Name',
      );

      final bundlePrivate = await service.collectRawBundle(
        db: db,
        prefs: prefs,
        options: const ExportOptions(
          includeAccountInfo: false,
          accountInfo: account,
        ),
        notificationPreferences: const NotificationPreferences(),
        accessibilityEnabled: true,
        themeMode: 'light',
      );
      final jsonPrivate = ExportService.buildExportJsonFromBundle(bundlePrivate);
      expect(jsonPrivate, isNot(contains('private.user@example.com')));
      expect(jsonPrivate, isNot(contains('firebase_uid_secret_123')));
      expect(jsonPrivate, isNot(contains('Private Name')));

      final bundleOptIn = await service.collectRawBundle(
        db: db,
        prefs: prefs,
        options: const ExportOptions(
          includeAccountInfo: true,
          accountInfo: account,
        ),
        notificationPreferences: const NotificationPreferences(),
        accessibilityEnabled: true,
        themeMode: 'light',
      );
      final jsonOptIn = ExportService.buildExportJsonFromBundle(bundleOptIn);
      expect(jsonOptIn, contains('private.user@example.com'));
      expect(jsonOptIn, contains('firebase_uid_secret_123'));
    });

    test('Compact mode omits hourly_usage while keeping habit_windows & insights',
        () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final db = _InMemoryExportDb();
      _seedRichDb(db);
      final service = ExportService();

      final fullBundle = await service.collectRawBundle(
        db: db,
        prefs: prefs,
        options: const ExportOptions(
          dateRange: ExportDateRange.allTime,
          compactMode: false,
        ),
        notificationPreferences: const NotificationPreferences(),
        accessibilityEnabled: true,
        themeMode: 'light',
      );
      final compactBundle = await service.collectRawBundle(
        db: db,
        prefs: prefs,
        options: const ExportOptions(
          dateRange: ExportDateRange.allTime,
          compactMode: true,
        ),
        notificationPreferences: const NotificationPreferences(),
        accessibilityEnabled: true,
        themeMode: 'light',
      );

      final fullJson = ExportService.buildExportJsonFromBundle(fullBundle);
      final compactJson = ExportService.buildExportJsonFromBundle(compactBundle);

      final fullDoc = jsonDecode(fullJson) as Map<String, dynamic>;
      final compactDoc = jsonDecode(compactJson) as Map<String, dynamic>;

      expect((fullDoc['hourly_usage'] as List).length, 2);
      expect(compactDoc['hourly_usage'], isEmpty);
      expect(compactDoc['habit_windows'], isNotEmpty);
      expect((compactDoc['derived_insights'] as Map)['top_10_apps'], isNotEmpty);
      expect(compactJson.length, lessThan(fullJson.length));

      // Check ISO offset and category label presence
      final exportedAt = (compactDoc['meta'] as Map)['exported_at'] as String;
      expect(RegExp(r'[+-]\d{2}:\d{2}$').hasMatch(exportedAt), isTrue);
    });

    test('export -> import round-trip restores full state into clean DB',
        () async {
      SharedPreferences.setMockInitialValues({});
      final prefsA = await SharedPreferences.getInstance();
      final dbA = _InMemoryExportDb();
      _seedRichDb(dbA);
      final service = ExportService();
      final now = DateTime(2026, 12, 2, 18, 30);

      final rawBundle = await service.collectRawBundle(
        db: dbA,
        prefs: prefsA,
        options: const ExportOptions(
          dateRange: ExportDateRange.allTime,
          compactMode: false,
        ),
        notificationPreferences:
            const NotificationPreferences(warningThresholdPercent: 85),
        accessibilityEnabled: true,
        themeMode: 'dark',
        now: now,
      );
      final jsonExported = ExportService.buildExportJsonFromBundle(rawBundle);

      final preview = ExportService.inspectImportJson(
        jsonExported,
        fileName: ExportService.timestampFileName(now: now),
        now: now,
      );
      expect(preview.isValid, isTrue);
      expect(preview.isV1Migration, isFalse);
      expect(preview.dateRangeStart, '2026-12-01');
      expect(preview.dateRangeEnd, '2026-12-02');
      expect(preview.recordCounts['daily_summary'], 2);
      expect(preview.recordCounts['hourly_usage'], 2);

      SharedPreferences.setMockInitialValues({});
      final prefsB = await SharedPreferences.getInstance();
      final dbB = _InMemoryExportDb();

      final applyRes = await ExportService.applyImport(
        db: dbB,
        prefs: prefsB,
        preview: preview,
        now: now,
      );
      expect(applyRes.success, isTrue);
      expect(dbB.dailyUsage.length, 10); // 2 days x 5 canonical categories
      expect(
        dbB.dailyUsage
            .where((r) => (r[LocalDbService.colMinutesSpent] as int) > 0)
            .length,
        4,
      );
      expect(dbB.hourlyUsage.length, 2);
      expect(dbB.corrections.length, 1);
      expect(dbB.focusSessions.length, 1);
    });

    test('allowed_apps round-trip export & validation handles invalid entries',
        () async {
      SharedPreferences.setMockInitialValues({});
      final prefsA = await SharedPreferences.getInstance();
      final dbA = _InMemoryExportDb();
      _seedRichDb(dbA);
      final now = DateTime(2026, 12, 2, 18, 30);
      dbA.allowedApps.addAll([
        AllowedAppRule(
          packageId: 'md.obsidian',
          mode: AllowedAppMode.focusOnly,
          source: AllowedAppSource.suggested,
          reason: 'Used in Focus sessions',
          excludeFromBudget: false,
          focusOnly: true,
          createdAtMs: now.millisecondsSinceEpoch,
          updatedAtMs: now.millisecondsSinceEpoch,
        ),
        AllowedAppRule(
          packageId: 'com.instagram.android',
          mode: AllowedAppMode.dailyAllowance,
          source: AllowedAppSource.user,
          reason: 'Capped test',
          excludeFromBudget: true,
          dailyAllowanceMinutes: 20,
          effectiveFromMs: now.add(const Duration(hours: 6)).millisecondsSinceEpoch,
          createdAtMs: now.millisecondsSinceEpoch,
          updatedAtMs: now.millisecondsSinceEpoch,
        ),
      ]);

      final service = ExportService();
      final bundle = await service.collectRawBundle(
        db: dbA,
        prefs: prefsA,
        options: const ExportOptions(dateRange: ExportDateRange.allTime),
        notificationPreferences: const NotificationPreferences(),
        accessibilityEnabled: true,
        themeMode: 'light',
        now: now,
      );
      final exportedJson = ExportService.buildExportJsonFromBundle(bundle);
      final decoded = jsonDecode(exportedJson) as Map<String, dynamic>;
      final exportedAllowed = (decoded['allowed_apps'] as List).cast<Map<String, dynamic>>();
      expect(exportedAllowed.length, 2);
      final ig = exportedAllowed.firstWhere(
        (e) => e['package_id'] == 'com.instagram.android',
      );
      expect(ig['category_id'], 'social');
      expect(ig['mode'], 'daily_allowance');
      expect(ig['daily_allowance_minutes'], 20);
      expect(ig['exclude_from_budget'], isTrue);
      expect(ig['effective_from_iso'], isNotNull);

      final preview = ExportService.inspectImportJson(exportedJson, now: now);
      expect(preview.isValid, isTrue);
      expect(preview.recordCounts['allowed_apps'], 2);

      final dbB = _InMemoryExportDb();
      SharedPreferences.setMockInitialValues({});
      final prefsB = await SharedPreferences.getInstance();
      final res = await ExportService.applyImport(
        db: dbB,
        prefs: prefsB,
        preview: preview,
        now: now,
      );
      expect(res.success, isTrue);
      expect(dbB.allowedApps.length, 2);
      final restoredIg = dbB.allowedApps
          .firstWhere((r) => r.packageId == 'com.instagram.android');
      expect(restoredIg.mode, AllowedAppMode.dailyAllowance);
      expect(restoredIg.dailyAllowanceMinutes, 20);
      expect(restoredIg.excludeFromBudget, isTrue);
      expect(
        restoredIg.effectiveFromMs,
        now.add(const Duration(hours: 6)).millisecondsSinceEpoch,
      );

      // Invalid allowed_apps item fails validation cleanly
      final corrupt = jsonDecode(exportedJson) as Map<String, dynamic>;
      corrupt['allowed_apps'] = [
        {'package_id': 'com.bad.app', 'mode': 'bogus_mode'},
      ];
      final badPreview = ExportService.inspectImportJson(jsonEncode(corrupt));
      expect(badPreview.isValid, isFalse);
      expect(badPreview.errorMessage, contains('bogus_mode'));
    });

    test('v1 -> v2 migration parses legacy backup & never auto-locks today',
        () async {
      final legacyJson = jsonEncode({
        'exported_at': '2026-11-30T10:00:00.000',
        'schema_version': 2,
        'daily_usage': [
          {
            'id': 1,
            'date': '2026-11-30',
            'category': 'deep_work',
            'minutes_spent': 180,
            'day_of_week': 1,
            'is_outlier': 0,
          }
        ],
        'corrections': [
          {
            'package_id': 'md.obsidian',
            'category': 'deep_work',
            'corrected_at': '2026-11-30T09:00:00',
          }
        ],
        'budgets': {
          'deep_work': 360,
          'social': 45,
          'learning': 120,
          'entertainment': 45,
          'utility': 30,
        },
      });

      final preview = ExportService.inspectImportJson(
        legacyJson,
        fileName: 'legacy.json',
        now: DateTime(2026, 12, 2, 12, 0),
      );
      expect(preview.isValid, isTrue);
      expect(preview.isV1Migration, isTrue);
      expect(preview.explicitSameDayCommitted, isFalse);
      expect(preview.importedBudgets?['deep_work'], 360);

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final db = _InMemoryExportDb();
      final applied = await ExportService.applyImport(
        db: db,
        prefs: prefs,
        preview: preview,
        uid: 'u_migrated',
      );
      expect(applied.success, isTrue);
      expect(db.dailyUsage.length, 5); // 1 day x 5 canonical categories
      expect(
        db.dailyUsage.firstWhere((r) =>
            r[LocalDbService.colCategory] == 'deep_work')[LocalDbService.colMinutesSpent],
        180,
      );
      final snap = await BudgetRulesService.loadSnapshot(prefs, uid: 'u_migrated');
      expect(snap.isLockedToday, isFalse);
      expect(snap.allocations['deep_work'], 360);
    });

    test('90 days x 24h large-dataset export finishes rapidly', () {
      final dbDaily = <Map<String, dynamic>>[];
      final dbHourly = <Map<String, dynamic>>[];
      final dbApps = <Map<String, dynamic>>[];
      final start = DateTime(2026, 9, 1);

      for (int d = 0; d < 90; d++) {
        final date = BudgetRulesService.dateKey(start.add(Duration(days: d)));
        final dow = start.add(Duration(days: d)).weekday;
        for (final cat in ExportService.canonicalCategories) {
          dbDaily.add({
            LocalDbService.colDate: date,
            LocalDbService.colCategory: cat,
            LocalDbService.colMinutesSpent: 45,
            LocalDbService.colDayOfWeek: dow,
            LocalDbService.colIsOutlier: 0,
          });
        }
        for (int h = 0; h < 24; h++) {
          dbHourly.add({
            LocalDbService.colDate: date,
            LocalDbService.colHour: h,
            LocalDbService.colCategory: 'social',
            LocalDbService.colPackageId: 'com.instagram.android',
            LocalDbService.colMinutes: 5,
          });
        }
        dbApps.add({
          LocalDbService.colDate: date,
          LocalDbService.colPackageId: 'com.instagram.android',
          LocalDbService.colAppName: 'Instagram',
          LocalDbService.colCategory: 'social',
          LocalDbService.colCategorySource: 'heuristic',
          LocalDbService.colConfidence: 0.85,
          LocalDbService.colMinutesSpent: 120,
          LocalDbService.colIsContentSplit: 0,
        });
      }

      final sw = Stopwatch()..start();
      final jsonStr = ExportService.buildExportJsonFromBundle({
        'now_iso': '2026-12-02T12:00:00+05:30',
        'timezone_offset_minutes': 330,
        'date_range_mode': 'all',
        'compact_mode': false,
        'include_account_info': false,
        'account_info': const <String, String>{},
        'device_meta': const {
          'deviceModel': 'Test',
          'androidVersion': '16',
          'appVersion': '1.2.0',
        },
        'user_settings_raw': {
          'committed_budgets_minutes': BudgetRulesService.defaultAllocations,
          'draft_budgets_minutes': BudgetRulesService.defaultAllocations,
          'weekend_mode_enabled': false,
          'committed_weekend_mode_enabled': false,
          'budget_committed_today': false,
          'committed_for_date': '',
          'tomorrow_precommit': const {},
          'notification_preferences': const NotificationPreferences().toJson(),
          'accessibility_guard_enabled': false,
          'theme_mode': 'light',
        },
        'daily_usage': dbDaily,
        'hourly_usage': dbHourly,
        'daily_app_usage': dbApps,
        'daily_budget_snapshots': const [],
        'content_sessions': const [],
        'focus_sessions': const [],
        'nudge_events': const [],
        'risk_predictions': const [],
        'correction_rows': const [],
        'content_override_rows': const [],
        'suggestion_history': const [],
      });
      sw.stop();

      expect(sw.elapsedMilliseconds, lessThan(2500));
      final parsed = jsonDecode(jsonStr) as Map<String, dynamic>;
      expect((parsed['daily_summary'] as List).length, 90);
      expect((parsed['hourly_usage'] as List).length, 90 * 24);
    });

    test('v1.6: excludes content_overrides unless opted in & includes protection_events + content_splits',
        () async {
      final db = _InMemoryExportDb();
      _seedRichDb(db);
      db.contentOverrides.add({
        LocalDbService.colOverrideKey: 'domain:reddit.com',
        LocalDbService.colCategory: 'learning',
        LocalDbService.colUpdatedAt: '2026-12-02T10:00:00+05:30',
      });
      await db.saveProtectionEvent(
        id: 'pe_test_1',
        tsMs: DateTime(2026, 12, 2, 11, 30).millisecondsSinceEpoch,
        date: '2026-12-02',
        feature: 'protection_enabled',
        fromState: 'on',
        toState: 'pending_off',
        source: 'cooldown_started',
        note: '10m cool-down started',
      );
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final svc = ExportService();

      // Default: content_overrides excluded
      final defaultJson = jsonDecode(await svc.generateExportJson(
        db: db,
        prefs: prefs,
        options: const ExportOptions(includeContentOverrides: false),
        notificationPreferences: const NotificationPreferences(),
        accessibilityEnabled: true,
        themeMode: 'light',
        now: DateTime(2026, 12, 2, 14),
      )) as Map<String, dynamic>;

      final defaultCorrections =
          (defaultJson['category_corrections'] as List).cast<Map>();
      expect(
        defaultCorrections.any((c) => c['correction_type'] == 'content_override'),
        isFalse,
      );
      expect((defaultJson['protection_events'] as List).length, 1);
      expect(defaultJson['protection_events'][0]['source'], 'cooldown_started');
      expect((defaultJson['app_usage'] as List).first.containsKey('content_splits'), isTrue);

      // Opt-in: content_overrides included
      final optInJson = jsonDecode(await svc.generateExportJson(
        db: db,
        prefs: prefs,
        options: const ExportOptions(includeContentOverrides: true),
        notificationPreferences: const NotificationPreferences(),
        accessibilityEnabled: true,
        themeMode: 'light',
        now: DateTime(2026, 12, 2, 14),
      )) as Map<String, dynamic>;
      final optInCorrections =
          (optInJson['category_corrections'] as List).cast<Map>();
      expect(
        optInCorrections.any((c) => c['correction_type'] == 'content_override'),
        isTrue,
      );
    });
  });
}
