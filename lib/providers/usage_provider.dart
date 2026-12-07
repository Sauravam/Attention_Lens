import 'package:flutter/foundation.dart' show compute;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/allowed_app.dart';
import '../models/app_usage_entry.dart';
import '../models/usage_log.dart';
import '../services/budget_rules_service.dart';
import '../services/usage_aggregation_service.dart';
import '../services/usage_overlap_calculator.dart';
import '../services/usage_tracking_service.dart';
import '../services/auto_categorization_service.dart';
import '../services/local_db_service.dart';
import 'accessibility_provider.dart';
import 'notification_prefs_provider.dart';
import '../services/enforcement_snapshot_service.dart';
import 'timer_provider.dart'
    show focusSessionRevisionProvider, sharedPreferencesProvider;

export '../services/usage_tracking_service.dart'
    show usageTrackingServiceProvider;

// ── Unified Today Usage Aggregation (Single Source of Truth) ─────────────────

final todayAggregatedUsageProvider =
    FutureProvider<AggregatedDayUsage>((ref) async {
  ref.watch(focusSessionRevisionProvider);
  final tracker = ref.watch(usageTrackingServiceProvider);
  final categorizationService = ref.watch(autoCategorizationServiceProvider);
  final db = ref.watch(localDbServiceProvider);
  final bridge = ref.watch(accessibilityBridgeServiceProvider);
  final notifPrefs = ref.watch(notificationPrefsProvider);
  final coordinator = ref.watch(contentCoordinatorProvider);

  final now = DateTime.now();
  final today = BudgetRulesService.dateKey(now);
  final nowMs = now.millisecondsSinceEpoch;
  final contentAllowed = notifPrefs.contentDetectionEnabled;

  final parallel = await Future.wait<dynamic>([
    tracker.fetchTodayUsage(),
    tracker.fetchTodayIntervals(),
    db.getFocusMinutesForDate(today),
    if (contentAllowed)
      db.getContentSessionsForDate(today)
    else
      Future.value(const <Map<String, dynamic>>[]),
    db.getAllowedApps(),
  ]);

  final logs = parallel[0] as List<UsageLog>;
  final intervals = parallel[1] as List<ForegroundAppInterval>;
  final focusMinutes = parallel[2] as Map<String, int>;
  final rawSessions = parallel[3] as List<Map<String, dynamic>>;
  final allowedRules = parallel[4] as List<AllowedAppRule>;

  final excludedPkgs = <String>{
    for (final r in allowedRules)
      if (r.excludeFromBudget && r.isActiveAt(nowMs)) r.packageId,
  };

  final merged = UsageAggregationService.mergeLogsByPackage(logs);
  final appsByPackage = <String, AppMetadataInput>{};
  final pkgToSource = <String, String>{};
  final pkgToConf = <String, double>{};

  for (final log in merged.values) {
    final label = _labelForLog(log);
    final suggestion = await categorizationService.suggest(
      appName: label,
      packageId: log.packageId,
      osCategory: log.osCategory,
    );
    final cat = suggestion?.suggestedCategory ?? 'utility';
    final src = suggestion?.source ?? 'default_utility';
    final conf = suggestion?.confidenceScore ?? 0.5;
    pkgToSource[log.packageId] = src;
    pkgToConf[log.packageId] = conf;

    appsByPackage[log.packageId] = AppMetadataInput(
      packageId: log.packageId,
      appName: label,
      totalMinutes: log.durationMinutes,
      defaultCategory: cat,
      categorySource: src,
      categoryConfidence: conf,
      lastUsedAt: log.lastTimeUsed ?? now,
    );
  }

  for (final iv in intervals) {
    if (!appsByPackage.containsKey(iv.packageId) &&
        !excludedPkgs.contains(iv.packageId)) {
      final label = _friendlyName(iv.packageId);
      final s = await categorizationService.suggest(
        appName: label,
        packageId: iv.packageId,
      );
      final cat = s?.suggestedCategory ?? 'utility';
      appsByPackage[iv.packageId] = AppMetadataInput(
        packageId: iv.packageId,
        appName: label,
        totalMinutes: 0,
        defaultCategory: cat,
        categorySource: s?.source ?? 'heuristic',
        categoryConfidence: s?.confidenceScore ?? 0.5,
        lastUsedAt: DateTime.fromMillisecondsSinceEpoch(iv.endMs),
      );
    }
  }

  final storedSessions = [
    for (final r in rawSessions) StoredContentSession.fromDbRow(r),
  ];

  // Offload large day computations cleanly when interval+session arrays grow
  AggregatedDayUsage aggregated;
  if (intervals.length + storedSessions.length > 80) {
    aggregated = await compute(_aggregateInBackground, {
      'dateStr': today,
      'apps': {
        for (final e in appsByPackage.entries)
          e.key: {
            'packageId': e.value.packageId,
            'appName': e.value.appName,
            'totalMinutes': e.value.totalMinutes,
            'defaultCategory': e.value.defaultCategory,
            'categorySource': e.value.categorySource,
            'categoryConfidence': e.value.categoryConfidence,
            'lastUsedMs': e.value.lastUsedAt.millisecondsSinceEpoch,
          },
      },
      'intervals': [
        for (final iv in intervals)
          {'p': iv.packageId, 's': iv.startMs, 'e': iv.endMs},
      ],
      'sessions': rawSessions,
      'focusMinutes': focusMinutes,
      'excluded': excludedPkgs.toList(),
      'overrides': coordinator.latestOverrideKeyByPackage,
      'contentAllowed': contentAllowed,
    });
  } else {
    aggregated = UsageAggregationService.aggregateDay(
      dateStr: today,
      appsByPackage: appsByPackage,
      intervals: intervals,
      contentSessions: storedSessions,
      focusMinutes: focusMinutes,
      excludedFromBudgetPackages: excludedPkgs,
      latestOverrideKeyByPackage: coordinator.latestOverrideKeyByPackage,
      contentDetectionEnabled: contentAllowed,
    );
  }

  // Persist aggregated category + app rows cleanly for insights, ML & backup
  final budgetCats = aggregated.categoryMinutesForBudget;
  if (budgetCats.isNotEmpty) {
    await db.saveDailyUsage(today, budgetCats);
  }

  if (aggregated.flatEntries.isNotEmpty) {
    try {
      await db.saveDailyAppUsage(
        today,
        aggregated.flatEntries
            .map((e) => {
                  LocalDbService.colPackageId: e.packageId,
                  LocalDbService.colAppName: e.appName,
                  LocalDbService.colCategory: e.categoryId,
                  LocalDbService.colCategorySource: e.isContentSplit
                      ? 'content_detection'
                      : (pkgToSource[e.packageId] ?? 'heuristic'),
                  LocalDbService.colConfidence: e.confidence ??
                      (pkgToConf[e.packageId] ?? 0.5),
                  LocalDbService.colMinutesSpent: e.minutesSpent,
                  LocalDbService.colIsContentSplit: e.isContentSplit ? 1 : 0,
                  LocalDbService.colSplitSummary: e.splitSummary,
                  LocalDbService.colLastUsedAt: e.timestamp.toIso8601String(),
                })
            .toList(),
        replaceForDate: true,
      );
    } catch (_) {}

    try {
      final hourlyRows = await tracker.fetchHourlyAppUsage();
      if (hourlyRows.isNotEmpty) {
        final resolvedHourlyCats =
            Map<String, String>.from(aggregated.packageCategories);
        final mapped =
            <({int hour, String category, String packageId, int minutes})>[];
        for (final r in hourlyRows) {
          var cat = resolvedHourlyCats[r.packageName];
          if (cat == null) {
            cat = (await categorizationService.suggest(
                  appName: _friendlyName(r.packageName),
                  packageId: r.packageName,
                ))
                    ?.suggestedCategory ??
                'utility';
            resolvedHourlyCats[r.packageName] = cat;
          }
          mapped.add((
            hour: r.hour,
            category: cat,
            packageId: r.packageName,
            minutes: r.minutes,
          ));
        }
        await db.saveHourlyUsage(today, mapped);
      }
    } catch (_) {}
  }

  // Sync unified enforcement snapshot cleanly from the same truth
  await bridge.updateEnforcementRules(
    packageCategories: aggregated.packageCategories,
    categorySpent: budgetCats,
  );
  try {
    final prefs = ref.read(sharedPreferencesProvider);
    await EnforcementSnapshotService.buildAndSyncSnapshot(
      prefs: prefs,
      db: db,
      bridge: bridge,
      explicitSpentMinutes: budgetCats,
      extraPackageCategories: aggregated.packageCategories,
      extraPackageMinutes: aggregated.packageTotalMinutes,
    );
  } catch (_) {}

  return aggregated;
});

AggregatedDayUsage _aggregateInBackground(Map<String, dynamic> payload) {
  final appsRaw = (payload['apps'] as Map).cast<String, dynamic>();
  final apps = <String, AppMetadataInput>{};
  for (final e in appsRaw.entries) {
    final v = Map<String, dynamic>.from(e.value as Map);
    apps[e.key] = AppMetadataInput(
      packageId: v['packageId'] as String,
      appName: v['appName'] as String,
      totalMinutes: v['totalMinutes'] as int,
      defaultCategory: v['defaultCategory'] as String,
      categorySource: v['categorySource'] as String,
      categoryConfidence: (v['categoryConfidence'] as num).toDouble(),
      lastUsedAt: DateTime.fromMillisecondsSinceEpoch(v['lastUsedMs'] as int),
    );
  }
  final ivRaw = (payload['intervals'] as List).cast<Map<dynamic, dynamic>>();
  final intervals = [
    for (final m in ivRaw)
      ForegroundAppInterval(
        packageId: m['p'] as String,
        startMs: m['s'] as int,
        endMs: m['e'] as int,
      ),
  ];
  final sessRaw = (payload['sessions'] as List).cast<Map<dynamic, dynamic>>();
  final sessions = [
    for (final r in sessRaw)
      StoredContentSession.fromDbRow(Map<String, dynamic>.from(r)),
  ];
  return UsageAggregationService.aggregateDay(
    dateStr: payload['dateStr'] as String,
    appsByPackage: apps,
    intervals: intervals,
    contentSessions: sessions,
    focusMinutes: (payload['focusMinutes'] as Map).cast<String, int>(),
    excludedFromBudgetPackages:
        Set<String>.from(payload['excluded'] as List<dynamic>),
    latestOverrideKeyByPackage:
        (payload['overrides'] as Map).cast<String, String>(),
    contentDetectionEnabled: payload['contentAllowed'] as bool,
  );
}

final todayAppGroupsProvider =
    FutureProvider<List<AggregatedAppGroup>>((ref) async {
  final agg = await ref.watch(todayAggregatedUsageProvider.future);
  return agg.appGroups;
});

/// Today's flattened usage entries, derived directly from [todayAggregatedUsageProvider].
final todayEntriesProvider = FutureProvider<List<AppUsageEntry>>((ref) async {
  final agg = await ref.watch(todayAggregatedUsageProvider.future);
  return agg.flatEntries;
});

/// Yesterday's real per-app usage entries (never synthetic category-only stubs
/// unless per-app logs are completely unavailable).
final yesterdayEntriesProvider =
    FutureProvider<List<AppUsageEntry>>((ref) async {
  final db = ref.watch(localDbServiceProvider);
  final tracker = ref.watch(usageTrackingServiceProvider);
  final categorizationService = ref.watch(autoCategorizationServiceProvider);
  final notifPrefs = ref.watch(notificationPrefsProvider);

  final yesterday = DateTime.now().subtract(const Duration(days: 1));
  final dateStr = BudgetRulesService.dateKey(yesterday);

  // 1. Prefer real per-app rows persisted in `daily_app_usage` + `content_sessions`
  final appRows = await db.getDailyAppUsage(startDate: dateStr, endDate: dateStr);
  if (appRows.isNotEmpty) {
    final rawSessions = notifPrefs.contentDetectionEnabled
        ? await db.getContentSessionsForDate(dateStr)
        : const <Map<String, dynamic>>[];
    final storedSessions = [
      for (final r in rawSessions) StoredContentSession.fromDbRow(r),
    ];

    // If `daily_app_usage` already recorded per-package rows, return grouped entries
    // preserving real `packageId` so AppIcon renders real app icons for Yesterday!
    final byPkg = <String, int>{};
    final nameByPkg = <String, String>{};
    final catByPkg = <String, String>{};
    final confByPkg = <String, double>{};
    final srcByPkg = <String, String>{};
    final tsByPkg = <String, DateTime>{};

    for (final row in appRows) {
      final pkg = row[LocalDbService.colPackageId]?.toString() ?? '';
      final mins = (row[LocalDbService.colMinutesSpent] as num?)?.toInt() ?? 0;
      if (pkg.isEmpty || mins <= 0) continue;
      final rawName = row[LocalDbService.colAppName]?.toString() ?? _friendlyName(pkg);
      // Strip old content suffix so aggregation cleanly re-groups splits
      final cleanName = rawName.split(' · ').first;
      byPkg[pkg] = (byPkg[pkg] ?? 0) + mins;
      nameByPkg.putIfAbsent(pkg, () => cleanName);
      final cat = row[LocalDbService.colCategory]?.toString() ?? 'utility';
      if (!catByPkg.containsKey(pkg) ||
          row[LocalDbService.colCategorySource]?.toString() == 'user_correction') {
        catByPkg[pkg] = cat;
      }
      srcByPkg[pkg] =
          row[LocalDbService.colCategorySource]?.toString() ?? 'heuristic';
      confByPkg[pkg] =
          (row[LocalDbService.colConfidence] as num?)?.toDouble() ?? 0.5;
      final parsedTs = DateTime.tryParse(
          row[LocalDbService.colLastUsedAt]?.toString() ?? '');
      if (parsedTs != null) tsByPkg[pkg] = parsedTs;
    }

    if (byPkg.isNotEmpty) {
      final apps = <String, AppMetadataInput>{
        for (final e in byPkg.entries)
          e.key: AppMetadataInput(
            packageId: e.key,
            appName: nameByPkg[e.key] ?? _friendlyName(e.key),
            totalMinutes: e.value,
            defaultCategory: catByPkg[e.key] ?? 'utility',
            categorySource: srcByPkg[e.key] ?? 'heuristic',
            categoryConfidence: confByPkg[e.key] ?? 0.5,
            lastUsedAt: tsByPkg[e.key] ?? yesterday.copyWith(hour: 23, minute: 59),
          ),
      };
      final agg = UsageAggregationService.aggregateDay(
        dateStr: dateStr,
        appsByPackage: apps,
        contentSessions: storedSessions,
        contentDetectionEnabled: notifPrefs.contentDetectionEnabled,
      );
      return [
        for (final g in agg.appGroups) g.toParentEntry(dateStr),
      ];
    }
  }

  // 2. Otherwise query native UsageStatsManager for yesterday and persist real packages
  final logs = await tracker.fetchYesterdayUsage();
  if (logs.isNotEmpty) {
    final merged = UsageAggregationService.mergeLogsByPackage(logs);
    final apps = <String, AppMetadataInput>{};
    for (final log in merged.values) {
      final label = _labelForLog(log);
      final suggestion = await categorizationService.suggest(
        appName: label,
        packageId: log.packageId,
        osCategory: log.osCategory,
      );
      apps[log.packageId] = AppMetadataInput(
        packageId: log.packageId,
        appName: label,
        totalMinutes: log.durationMinutes,
        defaultCategory: suggestion?.suggestedCategory ?? 'utility',
        categorySource: suggestion?.source ?? 'default_utility',
        categoryConfidence: suggestion?.confidenceScore ?? 0.5,
        lastUsedAt: log.lastTimeUsed ?? yesterday,
      );
    }

    final rawSessions = notifPrefs.contentDetectionEnabled
        ? await db.getContentSessionsForDate(dateStr)
        : const <Map<String, dynamic>>[];
    final storedSessions = [
      for (final r in rawSessions) StoredContentSession.fromDbRow(r),
    ];
    final agg = UsageAggregationService.aggregateDay(
      dateStr: dateStr,
      appsByPackage: apps,
      contentSessions: storedSessions,
      contentDetectionEnabled: notifPrefs.contentDetectionEnabled,
    );

    if (agg.categoryMinutesForBudget.isNotEmpty) {
      await db.saveDailyUsage(dateStr, agg.categoryMinutesForBudget);
      try {
        await db.saveDailyAppUsage(
          dateStr,
          agg.flatEntries
              .map((e) => {
                    LocalDbService.colPackageId: e.packageId,
                    LocalDbService.colAppName: e.appName,
                    LocalDbService.colCategory: e.categoryId,
                    LocalDbService.colCategorySource: e.isContentSplit
                        ? 'content_detection'
                        : (apps[e.packageId]?.categorySource ?? 'heuristic'),
                    LocalDbService.colConfidence: e.confidence ??
                        (apps[e.packageId]?.categoryConfidence ?? 0.5),
                    LocalDbService.colMinutesSpent: e.minutesSpent,
                    LocalDbService.colIsContentSplit: e.isContentSplit ? 1 : 0,
                    LocalDbService.colSplitSummary: e.splitSummary,
                    LocalDbService.colLastUsedAt: e.timestamp.toIso8601String(),
                  })
              .toList(),
          replaceForDate: true,
        );
      } catch (_) {}
    }

    return [
      for (final g in agg.appGroups) g.toParentEntry(dateStr),
    ];
  }

  // 3. Final fallback only when OS logs are completely unavailable: historical category totals
  final allRows = await db.getLast30Days();
  final yesterdayRows = allRows
      .where((r) => (r['date'] as String?) == dateStr)
      .toList()
    ..sort((a, b) =>
        (b['minutes_spent'] as int? ?? 0)
            .compareTo(a['minutes_spent'] as int? ?? 0));

  return yesterdayRows.map((row) {
    final catId = row['category'] as String? ?? 'utility';
    final mins = row['minutes_spent'] as int? ?? 0;
    final isPositive = catId == 'deep_work' || catId == 'learning';
    return AppUsageEntry(
      id: '${catId}_$dateStr',
      appName: _categoryFriendlyName(catId),
      packageId: '',
      categoryId: catId,
      minutesSpent: mins,
      isPositive: isPositive,
      timestamp: yesterday.copyWith(hour: 23, minute: 59),
    );
  }).toList();
});

final hourlyUsageProvider = FutureProvider<List<int>>((ref) async {
  final tracker = ref.watch(usageTrackingServiceProvider);
  return tracker.fetchHourlyBuckets();
});

/// Single authoritative per-category minutes spent today (Dashboard, Wallets,
/// Budget checks, Native snapshot) — derived directly from [todayAggregatedUsageProvider].
final categoryMinutesTodayProvider =
    FutureProvider<Map<String, int>>((ref) async {
  final agg = await ref.watch(todayAggregatedUsageProvider.future);
  return agg.categoryMinutesForBudget;
});

final totalMinutesTodayProvider = FutureProvider<int>((ref) async {
  final agg = await ref.watch(todayAggregatedUsageProvider.future);
  return agg.totalBudgetSpentMinutes;
});

final weeklyDailyTotalsProvider = FutureProvider<List<int>>((ref) async {
  final db = ref.watch(localDbServiceProvider);
  final rows = await db.getLast30Days();
  final now = DateTime.now();
  final totals = List<int>.filled(7, 0);

  for (final row in rows) {
    final dateStr = row['date'] as String? ?? '';
    final date = DateTime.tryParse(dateStr);
    if (date == null) continue;
    final daysAgo = DateTime(now.year, now.month, now.day)
        .difference(DateTime(date.year, date.month, date.day))
        .inDays;
    if (daysAgo >= 0 && daysAgo < 7) {
      final idx = 6 - daysAgo;
      totals[idx] += (row['minutes_spent'] as int? ?? 0);
    }
  }
  return totals;
});

final weeklyCategoryTotalsProvider =
    FutureProvider<Map<String, int>>((ref) async {
  final db = ref.watch(localDbServiceProvider);
  final rows = await db.getLast30Days();
  final now = DateTime.now();
  final map = <String, int>{};

  for (final row in rows) {
    final dateStr = row['date'] as String? ?? '';
    final date = DateTime.tryParse(dateStr);
    if (date == null) continue;
    final daysAgo = DateTime(now.year, now.month, now.day)
        .difference(DateTime(date.year, date.month, date.day))
        .inDays;
    if (daysAgo >= 0 && daysAgo < 7) {
      final rawCat = row['category'] as String? ?? 'utility';
      final cat = _normalizeCategory(rawCat);
      map[cat] = (map[cat] ?? 0) + (row['minutes_spent'] as int? ?? 0);
    }
  }
  return map;
});

// ── Helpers ───────────────────────────────────────────────────────────────────

String _normalizeCategory(String raw) {
  switch (raw.toLowerCase().replaceAll(' ', '_')) {
    case 'deep_work':
      return 'deep_work';
    case 'social':
      return 'social';
    case 'learning':
      return 'learning';
    case 'entertainment':
      return 'entertainment';
    case 'utility':
      return 'utility';
    default:
      return raw.toLowerCase().replaceAll(' ', '_');
  }
}

String _labelForLog(dynamic log, {String? fallbackPkg}) {
  if (log is UsageLog) {
    final l = log.appLabel?.trim();
    if (l != null && l.isNotEmpty && l != log.packageId) return l;
    return _friendlyName(log.packageId);
  }
  return _friendlyName(fallbackPkg ?? '');
}

String _friendlyName(String packageId) {
  const known = {
    'com.instagram.android': 'Instagram',
    'com.google.android.youtube': 'YouTube',
    'com.whatsapp': 'WhatsApp',
    'com.google.android.gm': 'Gmail',
    'com.google.android.apps.maps': 'Maps',
    'com.twitter.android': 'Twitter / X',
    'com.spotify.music': 'Spotify',
    'com.duolingo': 'Duolingo',
    'notion.id': 'Notion',
    'com.facebook.katana': 'Facebook',
    'com.snapchat.android': 'Snapchat',
    'com.netflix.mediaclient': 'Netflix',
    'com.amazon.avod.thirdpartyclient': 'Prime Video',
    'com.google.android.apps.photos': 'Google Photos',
    'com.samsung.android.gallery3d': 'Gallery',
    'com.android.chrome': 'Chrome',
    'org.mozilla.firefox': 'Firefox',
    'com.brave.browser': 'Brave',
    'com.microsoft.emmx': 'Edge',
    'com.sec.android.app.sbrowser': 'Samsung Internet',
    'com.opera.browser': 'Opera',
    'com.duckduckgo.mobile.android': 'DuckDuckGo',
    'com.microsoft.teams': 'Teams',
    'com.slack': 'Slack',
    'com.discord': 'Discord',
    'com.zhiliaoapp.musically': 'TikTok',
    'com.pinterest': 'Pinterest',
    'com.linkedin.android': 'LinkedIn',
    'com.reddit.frontpage': 'Reddit',
    'com.amazon.mShop.android.shopping': 'Amazon',
    'com.google.android.apps.messaging': 'Messages',
    'com.samsung.android.messaging': 'Messages',
    'com.android.settings': 'Settings',
    'com.google.android.dialer': 'Phone',
    'com.samsung.android.dialer': 'Phone',
    'com.samsung.android.contacts': 'Contacts',
    'com.google.android.apps.contacts': 'Contacts',
    'com.hotstar': 'Hotstar',
    'com.jio.media.jiocinema': 'JioCinema',
    'net.one97.paytm': 'Paytm',
    'com.phonepe.app': 'PhonePe',
    'com.google.android.apps.tachyon': 'Google Meet',
    'com.google.android.calendar': 'Calendar',
    'com.samsung.android.calendar': 'Calendar',
  };
  if (known.containsKey(packageId)) return known[packageId]!;

  final parts = packageId.split('.');
  if (parts.isNotEmpty) {
    final last = parts.last;
    if (last.length > 1) return last[0].toUpperCase() + last.substring(1);
  }
  return packageId;
}

String _categoryFriendlyName(String catId) {
  return switch (catId) {
    'deep_work' => 'Deep Work',
    'social' => 'Social',
    'entertainment' => 'Entertainment',
    'learning' => 'Learning',
    _ => 'Utility',
  };
}
