import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/app_usage_entry.dart';
import '../models/usage_log.dart';
import '../services/usage_tracking_service.dart';
import '../services/auto_categorization_service.dart';
import '../services/local_db_service.dart';

// ── Singleton service providers ───────────────────────────────────────────────

final usageTrackingServiceProvider = Provider<UsageTrackingService>(
    (ref) => UsageTrackingService());

// ── Real-time data providers ──────────────────────────────────────────────────

/// Today's usage entries, fetched live from UsageStatsManager.
///
/// ── Key behaviours ──────────────────────────────────────────────────────
/// 1. Merges multiple raw logs for the same packageId (Android may return
///    duplicate rows under certain API levels) — each app appears ONCE.
/// 2. Uses the real `lastTimeUsed` timestamp (e.g. "2:34 PM") instead of
///    midnight, so the Statement screen shows accurate session times.
/// 3. Saves today's category totals to SQLite so Insights fills without
///    waiting for the background sync worker.
final todayEntriesProvider = FutureProvider<List<AppUsageEntry>>((ref) async {
  final tracker = ref.watch(usageTrackingServiceProvider);
  final categorizationService = ref.watch(autoCategorizationServiceProvider);
  final db = ref.watch(localDbServiceProvider);

  final logs = await tracker.fetchTodayUsage();
  if (logs.isEmpty) return [];

  // ── Step 1: Merge by packageId ────────────────────────────────────────
  // Android's INTERVAL_DAILY query should already aggregate, but just in
  // case, we sum minutes and keep the latest lastTimeUsed per package.
  final merged = <String, UsageLog>{};
  for (final log in logs) {
    if (log.durationMinutes <= 0) continue;
    final existing = merged[log.packageId];
    if (existing == null) {
      merged[log.packageId] = log;
    } else {
      // Sum minutes; keep more recent lastTimeUsed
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

  // ── Step 2: Categorise and build entries ─────────────────────────────
  final entries = <AppUsageEntry>[];
  final categoryTotals = <String, int>{};

  for (final log in merged.values) {
    final suggestion = await categorizationService.suggest(
      appName: _friendlyName(log.packageId),
      packageId: log.packageId,
    );
    final categoryId = suggestion?.suggestedCategory ?? 'utility';
    final isPositive = categoryId == 'deep_work' || categoryId == 'learning';

    // Use real last-used time; fall back to current time
    final displayTime = log.lastTimeUsed ?? DateTime.now();

    entries.add(AppUsageEntry(
      id: log.id,
      appName: _friendlyName(log.packageId),
      packageId: log.packageId,
      categoryId: categoryId,
      minutesSpent: log.durationMinutes,
      isPositive: isPositive,
      timestamp: displayTime,
    ));

    categoryTotals[categoryId] =
        (categoryTotals[categoryId] ?? 0) + log.durationMinutes;
  }

  // ── Step 3: Persist to SQLite (so Insights graph fills up) ───────────
  if (categoryTotals.isNotEmpty) {
    final today = DateTime.now().toIso8601String().substring(0, 10);
    await db.saveDailyUsage(today, categoryTotals);
  }

  // Sort: most time spent first
  entries.sort((a, b) => b.minutesSpent.compareTo(a.minutesSpent));
  return entries;
});

/// Yesterday's usage entries.
///
/// Priority:
///  1. SQLite `daily_usage` table (populated by background sync worker)
///  2. Live Android UsageStatsManager call for yesterday's window
///     (fallback — guarantees yesterday data even on first app open)
final yesterdayEntriesProvider =
    FutureProvider<List<AppUsageEntry>>((ref) async {
  final db = ref.watch(localDbServiceProvider);
  final tracker = ref.watch(usageTrackingServiceProvider);
  final categorizationService = ref.watch(autoCategorizationServiceProvider);

  final yesterday = DateTime.now().subtract(const Duration(days: 1));
  final dateStr =
      '${yesterday.year}-${yesterday.month.toString().padLeft(2, '0')}-${yesterday.day.toString().padLeft(2, '0')}';

  // ── Step 1: Try SQLite first ──────────────────────────────────────────
  final allRows = await db.getLast30Days();
  final yesterdayRows = allRows
      .where((r) => (r['date'] as String?) == dateStr)
      .toList()
    ..sort((a, b) =>
        (b['minutes_spent'] as int? ?? 0)
            .compareTo(a['minutes_spent'] as int? ?? 0));

  if (yesterdayRows.isNotEmpty) {
    // SQLite has data — build AppUsageEntry list from category rows
    return yesterdayRows.map((row) {
      final catId = row['category'] as String? ?? 'utility';
      final mins = row['minutes_spent'] as int? ?? 0;
      final isPositive = catId == 'deep_work' || catId == 'learning';
      return AppUsageEntry(
        id: '${catId}_$dateStr',
        appName: _categoryFriendlyName(catId),
        packageId: catId,
        categoryId: catId,
        minutesSpent: mins,
        isPositive: isPositive,
        timestamp: yesterday.copyWith(hour: 23, minute: 59),
      );
    }).toList();
  }

  // ── Step 2: Fallback — fetch directly from Android ────────────────────
  final logs = await tracker.fetchYesterdayUsage();
  if (logs.isEmpty) return [];

  // Merge by packageId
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

  // Categorise and build entries
  final entries = <AppUsageEntry>[];
  final categoryTotals = <String, int>{};

  for (final log in merged.values) {
    final suggestion = await categorizationService.suggest(
      appName: _friendlyName(log.packageId),
      packageId: log.packageId,
    );
    final categoryId = suggestion?.suggestedCategory ?? 'utility';
    final isPositive = categoryId == 'deep_work' || categoryId == 'learning';
    final displayTime = log.lastTimeUsed ?? yesterday;

    entries.add(AppUsageEntry(
      id: log.id,
      appName: _friendlyName(log.packageId),
      packageId: log.packageId,
      categoryId: categoryId,
      minutesSpent: log.durationMinutes,
      isPositive: isPositive,
      timestamp: displayTime,
    ));

    categoryTotals[categoryId] =
        (categoryTotals[categoryId] ?? 0) + log.durationMinutes;
  }

  // Persist to SQLite so next open uses Step 1 directly
  if (categoryTotals.isNotEmpty) {
    await db.saveDailyUsage(dateStr, categoryTotals);
  }

  entries.sort((a, b) => b.minutesSpent.compareTo(a.minutesSpent));
  return entries;
});

/// Hourly usage data for 24h chart (index = hour 0–23, value = minutes).
/// Fetched live from UsageStatsManager via MethodChannel.
final hourlyUsageProvider = FutureProvider<List<int>>((ref) async {
  final tracker = ref.watch(usageTrackingServiceProvider);
  return tracker.fetchHourlyBuckets();
});

/// Per-category minutes spent today (snake_case IDs), computed from live entries.
final categoryMinutesTodayProvider =
    FutureProvider<Map<String, int>>((ref) async {
  final entries = await ref.watch(todayEntriesProvider.future);
  final map = <String, int>{};
  for (final e in entries) {
    map[e.categoryId] = (map[e.categoryId] ?? 0) + e.minutesSpent;
  }
  return map;
});

/// Total minutes used today across all apps.
final totalMinutesTodayProvider = FutureProvider<int>((ref) async {
  final entries = await ref.watch(todayEntriesProvider.future);
  return entries.fold<int>(0, (sum, e) => sum + e.minutesSpent);
});

/// Last 7 days of daily totals from SQLite — for the Insights bar chart.
/// Returns a list of 7 ints (minutes), index 0 = 6 days ago, index 6 = today.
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
      final idx = 6 - daysAgo; // index 6 = today, 0 = 6 days ago
      totals[idx] += (row['minutes_spent'] as int? ?? 0);
    }
  }
  return totals;
});

/// Per-category weekly totals from SQLite — for the Insights category bars.
/// Keys are snake_case category IDs.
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
      // Normalize any old display-name keys to snake_case IDs
      final rawCat = row['category'] as String? ?? 'utility';
      final cat = _normalizeCategory(rawCat);
      map[cat] = (map[cat] ?? 0) + (row['minutes_spent'] as int? ?? 0);
    }
  }
  return map;
});

// ── Helpers ───────────────────────────────────────────────────────────────────

/// Normalize old display-name categories to snake_case IDs.
/// Handles any old SQLite data saved with "Deep Work", "Social" etc.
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
      // Try stripping spaces: "Deep Work" -> "deep_work"
      return raw.toLowerCase().replaceAll(' ', '_');
  }
}

/// Converts a package name like `com.instagram.android` to `Instagram`.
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

  // Fallback: extract last segment and capitalise
  final parts = packageId.split('.');
  if (parts.isNotEmpty) {
    final last = parts.last;
    if (last.length > 1) return last[0].toUpperCase() + last.substring(1);
  }
  return packageId;
}

/// Converts a snake_case category ID to a human-readable display name.
/// Used when SQLite rows contain category-level aggregates (not per-app data).
String _categoryFriendlyName(String catId) {
  return switch (catId) {
    'deep_work' => 'Deep Work',
    'social' => 'Social',
    'entertainment' => 'Entertainment',
    'learning' => 'Learning',
    _ => 'Utility',
  };
}
