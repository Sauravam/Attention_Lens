import '../models/app_usage_entry.dart';
import '../models/usage_log.dart';
import 'content_classifier.dart';
import 'local_db_service.dart';
import 'usage_overlap_calculator.dart';

/// Raw content session row fetched from SQLite `content_sessions` (keeping
/// `id` and `contentType` cleanly without ever storing raw video titles).
class StoredContentSession {
  final int? rowId;
  final String date;
  final String packageId;
  final String source;
  final String? domain;
  final String category;
  final String contentType;
  final int startTs;
  final int endTs;
  final double confidence;

  const StoredContentSession({
    this.rowId,
    required this.date,
    required this.packageId,
    required this.source,
    this.domain,
    required this.category,
    this.contentType = 'general',
    required this.startTs,
    required this.endTs,
    required this.confidence,
  });

  factory StoredContentSession.fromDbRow(Map<String, dynamic> r) {
    return StoredContentSession(
      rowId: (r[LocalDbService.colId] as num?)?.toInt(),
      date: r[LocalDbService.colDate]?.toString() ?? '',
      packageId: r[LocalDbService.colPackageId]?.toString() ?? '',
      source: r[LocalDbService.colSource]?.toString() ?? 'browser',
      domain: r[LocalDbService.colDomain]?.toString(),
      category: r[LocalDbService.colCategory]?.toString() ?? 'utility',
      contentType: r[LocalDbService.colContentType]?.toString() ?? 'general',
      startTs: (r[LocalDbService.colStartTs] as num?)?.toInt() ?? 0,
      endTs: (r[LocalDbService.colEndTs] as num?)?.toInt() ?? 0,
      confidence: (r[LocalDbService.colConfidence] as num?)?.toDouble() ?? 0.6,
    );
  }

  ContentSessionRecord toRecord() => ContentSessionRecord(
        packageId: packageId,
        source: source,
        domain: domain,
        category: category,
        contentType: contentType,
        startTs: startTs,
        endTs: endTs,
        confidence: confidence,
      );
}

class AppMetadataInput {
  final String packageId;
  final String appName;
  final int totalMinutes;
  final String defaultCategory;
  final String categorySource;
  final double categoryConfidence;
  final DateTime lastUsedAt;

  const AppMetadataInput({
    required this.packageId,
    required this.appName,
    required this.totalMinutes,
    required this.defaultCategory,
    required this.categorySource,
    required this.categoryConfidence,
    required this.lastUsedAt,
  });
}

/// Parent per-app entry grouping one or more content-split sub-rows cleanly.
class AggregatedAppGroup {
  final String packageId;
  final String appName;
  final int totalMinutes;
  final String defaultCategory;
  final bool isExcludedFromBudget;
  final DateTime lastUsedAt;
  final Map<String, int> categoryBreakdown;
  final List<AppUsageEntry> subEntries;
  final bool hasContentSplits;
  final String? splitSummary;

  const AggregatedAppGroup({
    required this.packageId,
    required this.appName,
    required this.totalMinutes,
    required this.defaultCategory,
    required this.isExcludedFromBudget,
    required this.lastUsedAt,
    required this.categoryBreakdown,
    required this.subEntries,
    required this.hasContentSplits,
    this.splitSummary,
  });

  bool get isExpandable => subEntries.length > 1 || hasContentSplits;

  AppUsageEntry toParentEntry(String dateStr) {
    final sortedCats = categoryBreakdown.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final primaryCat =
        sortedCats.isNotEmpty ? sortedCats.first.key : defaultCategory;
    return AppUsageEntry(
      id: '${packageId}_parent_$dateStr',
      appName: appName,
      packageId: packageId,
      categoryId: primaryCat,
      minutesSpent: totalMinutes,
      isPositive: primaryCat == 'deep_work' || primaryCat == 'learning',
      timestamp: lastUsedAt,
      isContentSplit: hasContentSplits,
      splitSummary: splitSummary,
      contentType: subEntries.length == 1 ? subEntries.first.contentType : null,
      confidence: subEntries.length == 1 ? subEntries.first.confidence : null,
      domain: subEntries.length == 1 ? subEntries.first.domain : null,
      overrideKey: subEntries.length == 1 ? subEntries.first.overrideKey : null,
      sessionRowId: subEntries.length == 1 ? subEntries.first.sessionRowId : null,
      subEntries: subEntries,
    );
  }
}

/// Unified single source of truth for Dashboard, Statement, Insights,
/// BackgroundWorker, and Native Snapshot usage metrics.
class AggregatedDayUsage {
  final String date;
  final List<AggregatedAppGroup> appGroups;
  final List<AppUsageEntry> flatEntries;
  final Map<String, int> categoryMinutesForBudget;
  final Map<String, int> categoryMinutesScreenOnly;
  final Map<String, int> packageTotalMinutes;
  final Map<String, String> packageCategories;
  final int overlapDeductedMinutes;
  final int focusAddedMinutes;

  const AggregatedDayUsage({
    required this.date,
    required this.appGroups,
    required this.flatEntries,
    required this.categoryMinutesForBudget,
    required this.categoryMinutesScreenOnly,
    required this.packageTotalMinutes,
    required this.packageCategories,
    required this.overlapDeductedMinutes,
    required this.focusAddedMinutes,
  });

  int get totalBudgetSpentMinutes =>
      categoryMinutesForBudget.values.fold(0, (a, b) => a + b);

  int get totalAppScreenMinutes =>
      appGroups.fold(0, (a, b) => a + b.totalMinutes);

  /// Highest-minute offending app in [categoryId] for Overdrawn overlay hints.
  AggregatedAppGroup? topAppForCategory(String categoryId) {
    AggregatedAppGroup? best;
    int bestMins = 0;
    for (final g in appGroups) {
      if (g.isExcludedFromBudget) continue;
      final mins = g.categoryBreakdown[categoryId] ?? 0;
      if (mins > bestMins) {
        bestMins = mins;
        best = g;
      }
    }
    return best;
  }
}

class ContentBreakdownSummary {
  final Map<String, int> youtubeTodayByCategory;
  final Map<String, int> youtube7dByCategory;
  final Map<String, int> browserTodayByCategory;
  final Map<String, int> browser7dByCategory;
  final Map<String, List<({String domain, int minutes})>> topDomainsByCategory;

  const ContentBreakdownSummary({
    this.youtubeTodayByCategory = const {},
    this.youtube7dByCategory = const {},
    this.browserTodayByCategory = const {},
    this.browser7dByCategory = const {},
    this.topDomainsByCategory = const {},
  });

  bool get hasAnyData =>
      youtube7dByCategory.isNotEmpty ||
      browser7dByCategory.isNotEmpty ||
      topDomainsByCategory.isNotEmpty;
}

class UsageAggregationService {
  const UsageAggregationService._();

  static const Set<String> youtubePackages = {
    'com.google.android.youtube',
    'app.revanced.android.youtube',
    'com.vanced.android.youtube',
  };

  static const Set<String> browserPackages = {
    'com.android.chrome',
    'com.chrome.beta',
    'com.chrome.dev',
    'org.mozilla.firefox',
    'org.mozilla.firefox_beta',
    'org.mozilla.fenix',
    'com.brave.browser',
    'com.microsoft.emmx',
    'com.sec.android.app.sbrowser',
    'com.opera.browser',
    'com.opera.mini.native',
    'com.opera.gx',
    'com.duckduckgo.mobile.android',
    'com.vivaldi.browser',
    'com.kiwibrowser.browser',
    'com.mi.globalbrowser',
    'com.android.browser',
  };

  /// Merges duplicate UsageLogs by `packageId` cleanly.
  static Map<String, UsageLog> mergeLogsByPackage(List<UsageLog> logs) {
    final merged = <String, UsageLog>{};
    for (final log in logs) {
      if (log.durationMinutes <= 0) continue;
      final existing = merged[log.packageId];
      if (existing == null) {
        merged[log.packageId] = log;
      } else {
        final laterTime = (log.lastTimeUsed != null &&
                existing.lastTimeUsed != null &&
                log.lastTimeUsed!.isAfter(existing.lastTimeUsed!))
            ? log.lastTimeUsed
            : existing.lastTimeUsed;
        merged[log.packageId] = UsageLog(
          id: existing.id,
          packageId: existing.packageId,
          startTime: existing.startTime,
          endTime: existing.endTime,
          durationMinutes: existing.durationMinutes + log.durationMinutes,
          lastTimeUsed: laterTime,
        );
      }
    }
    return merged;
  }

  /// Single pure calculation shared across Dashboard, Statement, Insights,
  /// and BackgroundWorker so totals reconcile within <= 1 minute.
  static AggregatedDayUsage aggregateDay({
    required String dateStr,
    required Map<String, AppMetadataInput> appsByPackage,
    List<ForegroundAppInterval> intervals = const [],
    List<StoredContentSession> contentSessions = const [],
    Map<String, int> focusMinutes = const {},
    Set<String> excludedFromBudgetPackages = const {},
    Map<String, String> latestOverrideKeyByPackage = const {},
    bool contentDetectionEnabled = true,
  }) {
    final activeSessions = contentDetectionEnabled
        ? contentSessions
        : const <StoredContentSession>[];

    final appTotalMinutes = <String, int>{
      for (final e in appsByPackage.entries) e.key: e.value.totalMinutes,
    };
    final appDefaultCats = <String, String>{
      for (final e in appsByPackage.entries) e.key: e.value.defaultCategory,
    };

    final sessionRecords = [for (final s in activeSessions) s.toRecord()];
    final splitByPkg = ContentClassifier.splitAppUsageByContent(
      appTotalMinutes: appTotalMinutes,
      appDefaultCategories: appDefaultCats,
      sessions: sessionRecords,
    );

    final sessionsByPkg = <String, List<StoredContentSession>>{};
    for (final s in activeSessions) {
      sessionsByPkg.putIfAbsent(s.packageId, () => []).add(s);
    }

    final appGroups = <AggregatedAppGroup>[];
    final flatEntries = <AppUsageEntry>[];
    final screenCatsRaw = <String, int>{};

    for (final pkg in appsByPackage.keys) {
      final meta = appsByPackage[pkg]!;
      if (meta.totalMinutes <= 0) continue;

      final isExcluded = excludedFromBudgetPackages.contains(pkg);
      final splitMap = splitByPkg[pkg] ?? {meta.defaultCategory: meta.totalMinutes};
      final pkgSessions = sessionsByPkg[pkg] ?? const <StoredContentSession>[];
      final hasMultipleCategories = splitMap.length > 1;
      final isContentAware = pkgSessions.isNotEmpty;

      // Index metadata per (category, domain/type) from content_sessions
      final catSessionsMap = <String, List<StoredContentSession>>{};
      for (final s in pkgSessions) {
        catSessionsMap.putIfAbsent(s.category, () => []).add(s);
      }

      final splitSummary = isContentAware || hasMultipleCategories
          ? '${meta.appName} — ${splitMap.entries.map((e) => '${categoryFriendlyName(e.key)} ${e.value}m').join(' / ')}'
          : null;

      final subEntries = <AppUsageEntry>[];

      for (final catEntry in splitMap.entries) {
        final categoryId = catEntry.key;
        final catMinutes = catEntry.value;
        if (catMinutes <= 0) continue;

        final catSpecificSessions = catSessionsMap[categoryId] ?? const [];
        // Sub-group inside same category when distinct domain/contentTypes exist
        if (catSpecificSessions.length > 1) {
          final bucketMs = <String, _SubBucket>{};
          for (final s in catSpecificSessions) {
            final cleanType = s.contentType != 'general'
                ? s.contentType
                : _defaultContentTypeForSession(s, pkg);
            final bucketKey = '$cleanType|${s.domain ?? ''}';
            final ms = (s.endTs - s.startTs).clamp(1000, 86400000);
            bucketMs.update(
              bucketKey,
              (prev) => prev.merge(ms, s.confidence, s.rowId),
              ifAbsent: () => _SubBucket(
                contentType: cleanType,
                domain: s.domain,
                ms: ms,
                confidence: s.confidence,
                rowId: s.rowId,
              ),
            );
          }

          if (bucketMs.length > 1) {
            final totalMs =
                bucketMs.values.fold<int>(0, (sum, b) => sum + b.ms);
            int remaining = catMinutes;
            final items = bucketMs.values.toList()
              ..sort((a, b) => b.ms.compareTo(a.ms));
            for (int i = 0; i < items.length; i++) {
              final b = items[i];
              final partMins = i == items.length - 1
                  ? remaining
                  : ((catMinutes * b.ms) / totalMs).round().clamp(1, remaining);
              remaining -= partMins;
              if (partMins <= 0) continue;

              final ovKey = (b.domain != null && b.domain!.isNotEmpty)
                  ? ContentClassifier.domainOverrideKey(b.domain!)
                  : latestOverrideKeyByPackage[pkg];

              subEntries.add(AppUsageEntry(
                id: '${pkg}_${categoryId}_${b.contentType}_${b.domain ?? i}_$dateStr',
                appName: _subRowLabel(
                  appName: meta.appName,
                  categoryId: categoryId,
                  contentType: b.contentType,
                  domain: b.domain,
                ),
                packageId: pkg,
                categoryId: categoryId,
                minutesSpent: partMins,
                isPositive:
                    categoryId == 'deep_work' || categoryId == 'learning',
                timestamp: meta.lastUsedAt,
                isContentSplit: true,
                splitSummary: splitSummary,
                overrideKey: ovKey,
                contentType: b.contentType,
                confidence: b.confidence,
                domain: b.domain,
                sessionRowId: b.rowId,
              ));
            }
            continue;
          }
        }

        // Single bucket for this category inside [pkg]
        final rep =
            catSpecificSessions.isNotEmpty ? catSpecificSessions.last : null;
        final dom = rep?.domain?.isNotEmpty == true ? rep!.domain : null;
        final cType = rep != null
            ? (rep.contentType != 'general'
                ? rep.contentType
                : _defaultContentTypeForSession(rep, pkg))
            : null;
        final conf = rep?.confidence ?? meta.categoryConfidence;
        final ovKey = dom != null
            ? ContentClassifier.domainOverrideKey(dom)
            : latestOverrideKeyByPackage[pkg];

        subEntries.add(AppUsageEntry(
          id: '${pkg}_${categoryId}_$dateStr',
          appName: (hasMultipleCategories || isContentAware)
              ? _subRowLabel(
                  appName: meta.appName,
                  categoryId: categoryId,
                  contentType: cType,
                  domain: dom,
                )
              : meta.appName,
          packageId: pkg,
          categoryId: categoryId,
          minutesSpent: catMinutes,
          isPositive: categoryId == 'deep_work' || categoryId == 'learning',
          timestamp: meta.lastUsedAt,
          isContentSplit: hasMultipleCategories || isContentAware,
          splitSummary: splitSummary,
          overrideKey: ovKey,
          contentType: cType,
          confidence: conf,
          domain: dom,
          sessionRowId: rep?.rowId,
        ));
      }

      if (!isExcluded) {
        for (final entry in splitMap.entries) {
          if (entry.value > 0) {
            screenCatsRaw[entry.key] =
                (screenCatsRaw[entry.key] ?? 0) + entry.value;
          }
        }
      }

      subEntries.sort((a, b) => b.minutesSpent.compareTo(a.minutesSpent));
      flatEntries.addAll(subEntries);

      appGroups.add(AggregatedAppGroup(
        packageId: pkg,
        appName: meta.appName,
        totalMinutes: meta.totalMinutes,
        defaultCategory: meta.defaultCategory,
        isExcludedFromBudget: isExcluded,
        lastUsedAt: meta.lastUsedAt,
        categoryBreakdown: splitMap,
        subEntries: subEntries,
        hasContentSplits: isContentAware || hasMultipleCategories,
        splitSummary: splitSummary,
      ));
    }

    // Apply split-screen same-category deduplication if intervals are available
    int overlapDeducted = 0;
    final categoryMinutesScreenOnly = Map<String, int>.from(screenCatsRaw);

    if (intervals.isNotEmpty) {
      final activeIntervals = excludedFromBudgetPackages.isEmpty
          ? intervals
          : intervals
              .where((iv) => !excludedFromBudgetPackages.contains(iv.packageId))
              .toList();

      if (activeIntervals.isNotEmpty) {
        // Compute per-package raw sum vs union per category so concurrent apps in
        // the SAME category deduct exact overlap without clobbering content splits!
        final pkgIntervalMinutes =
            UsageOverlapCalculator.aggregatePackageMinutes(activeIntervals);
        final catUnionMinutes = UsageOverlapCalculator.aggregateCategoryMinutes(
          activeIntervals,
          (pkg) => appDefaultCats[pkg] ?? 'utility',
        );

        final pkgSumPerCat = <String, int>{};
        for (final ivPkg in pkgIntervalMinutes.entries) {
          final cat = appDefaultCats[ivPkg.key] ?? 'utility';
          pkgSumPerCat[cat] = (pkgSumPerCat[cat] ?? 0) + ivPkg.value;
        }

        for (final entry in pkgSumPerCat.entries) {
          final rawSum = entry.value;
          final deduped = catUnionMinutes[entry.key] ?? 0;
          final overlap = (rawSum - deduped).clamp(0, rawSum);
          if (overlap > 0 && (categoryMinutesScreenOnly[entry.key] ?? 0) > 0) {
            final actualDeduct =
                overlap.clamp(0, categoryMinutesScreenOnly[entry.key]!);
            categoryMinutesScreenOnly[entry.key] =
                categoryMinutesScreenOnly[entry.key]! - actualDeduct;
            overlapDeducted += actualDeduct;
          }
        }
      }
    }

    final categoryMinutesForBudget =
        Map<String, int>.from(categoryMinutesScreenOnly);
    int focusAdded = 0;
    for (final f in focusMinutes.entries) {
      if (f.value > 0) {
        categoryMinutesForBudget[f.key] =
            (categoryMinutesForBudget[f.key] ?? 0) + f.value;
        focusAdded += f.value;
      }
    }

    appGroups.sort((a, b) => b.totalMinutes.compareTo(a.totalMinutes));
    flatEntries.sort((a, b) => b.minutesSpent.compareTo(a.minutesSpent));

    return AggregatedDayUsage(
      date: dateStr,
      appGroups: appGroups,
      flatEntries: flatEntries,
      categoryMinutesForBudget: categoryMinutesForBudget,
      categoryMinutesScreenOnly: categoryMinutesScreenOnly,
      packageTotalMinutes: appTotalMinutes,
      packageCategories: appDefaultCats,
      overlapDeductedMinutes: overlapDeducted,
      focusAddedMinutes: focusAdded,
    );
  }

  /// Pure computation powering Insights "Content breakdown" & "Top domains".
  static ContentBreakdownSummary computeContentBreakdown({
    required List<StoredContentSession> weekSessions,
    required String todayDate,
  }) {
    final ytTodayMs = <String, int>{};
    final yt7dMs = <String, int>{};
    final brTodayMs = <String, int>{};
    final br7dMs = <String, int>{};
    final domainByCatMs = <String, Map<String, int>>{};

    for (final s in weekSessions) {
      final durMs = (s.endTs - s.startTs).clamp(0, 86400000);
      if (durMs <= 0) continue;

      final isYt = youtubePackages.contains(s.packageId) ||
          s.source == 'youtube_app' ||
          s.domain == 'youtube.com' ||
          s.domain == 'youtu.be';
      final isBrowser = browserPackages.contains(s.packageId) ||
          s.source == 'browser';

      if (isYt) {
        yt7dMs[s.category] = (yt7dMs[s.category] ?? 0) + durMs;
        if (s.date == todayDate) {
          ytTodayMs[s.category] = (ytTodayMs[s.category] ?? 0) + durMs;
        }
      } else if (isBrowser) {
        br7dMs[s.category] = (br7dMs[s.category] ?? 0) + durMs;
        if (s.date == todayDate) {
          brTodayMs[s.category] = (brTodayMs[s.category] ?? 0) + durMs;
        }
      }

      final dom = s.domain?.trim().toLowerCase();
      if (dom != null && dom.isNotEmpty) {
        final byDom = domainByCatMs.putIfAbsent(s.category, () => {});
        byDom[dom] = (byDom[dom] ?? 0) + durMs;
      }
    }

    Map<String, int> toMinMap(Map<String, int> raw) {
      final out = <String, int>{};
      for (final e in raw.entries) {
        final mins = (e.value / 60000).round();
        if (mins > 0) out[e.key] = mins;
      }
      return out;
    }

    final topDomains = <String, List<({String domain, int minutes})>>{};
    for (final catEntry in domainByCatMs.entries) {
      final list = <({String domain, int minutes})>[];
      for (final d in catEntry.value.entries) {
        final mins = (d.value / 60000).round();
        if (mins > 0) list.add((domain: d.key, minutes: mins));
      }
      list.sort((a, b) => b.minutes.compareTo(a.minutes));
      if (list.isNotEmpty) {
        topDomains[catEntry.key] = list.take(5).toList();
      }
    }

    return ContentBreakdownSummary(
      youtubeTodayByCategory: toMinMap(ytTodayMs),
      youtube7dByCategory: toMinMap(yt7dMs),
      browserTodayByCategory: toMinMap(brTodayMs),
      browser7dByCategory: toMinMap(br7dMs),
      topDomainsByCategory: topDomains,
    );
  }

  static String _defaultContentTypeForSession(
    StoredContentSession s,
    String pkg,
  ) {
    if (youtubePackages.contains(pkg) || s.source == 'youtube_app') {
      return switch (s.category) {
        'learning' => 'lecture',
        'deep_work' => 'coding',
        _ => 'video',
      };
    }
    if (s.source == 'podcast') return 'podcast';
    if (s.source == 'youtube_music') return 'music';
    return s.domain != null && s.domain!.isNotEmpty ? 'website' : 'general';
  }

  static String _subRowLabel({
    required String appName,
    required String categoryId,
    String? contentType,
    String? domain,
  }) {
    final catLabel = categoryFriendlyName(categoryId);
    if (domain != null && domain.isNotEmpty) {
      return '$appName · $domain ($catLabel)';
    }
    if (contentType != null && contentType != 'general') {
      final ctLabel =
          contentType[0].toUpperCase() + contentType.substring(1);
      return '$appName · $ctLabel ($catLabel)';
    }
    return '$appName · $catLabel';
  }

  static String categoryFriendlyName(String catId) => switch (catId) {
        'deep_work' => 'Deep Work',
        'social' => 'Social',
        'entertainment' => 'Entertainment',
        'learning' => 'Learning',
        _ => 'Utility',
      };
}

class _SubBucket {
  final String contentType;
  final String? domain;
  final int ms;
  final double confidence;
  final int? rowId;

  const _SubBucket({
    required this.contentType,
    this.domain,
    required this.ms,
    required this.confidence,
    this.rowId,
  });

  _SubBucket merge(int addMs, double nextConf, int? nextRowId) => _SubBucket(
        contentType: contentType,
        domain: domain,
        ms: ms + addMs,
        confidence: (confidence * ms + nextConf * addMs) / (ms + addMs),
        rowId: nextRowId ?? rowId,
      );
}
