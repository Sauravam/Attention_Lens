import 'package:shared_preferences/shared_preferences.dart';
import '../models/notification_preferences.dart';
import 'budget_rules_service.dart';
import 'local_db_service.dart';

class HabitWindow {
  final int hour; // 0..23
  final String categoryId;
  final String? packageId;
  final String displayTarget; // e.g. "Instagram" or "Social"
  final int matchingDays;
  final int totalValidDays;
  final DateTime alertTime; // 10 minutes before the habit window

  const HabitWindow({
    required this.hour,
    required this.categoryId,
    this.packageId,
    required this.displayTarget,
    required this.matchingDays,
    required this.totalValidDays,
    required this.alertTime,
  });

  String get windowKey => '${hour}_${packageId ?? categoryId}';

  String get formattedHour {
    final period = hour >= 12 ? 'PM' : 'AM';
    final h12 = hour == 0 ? 12 : (hour > 12 ? hour - 12 : hour);
    return '$h12:00 $period';
  }

  String buildAlertMessage({required String focusCategoryName}) =>
      'You usually open $displayTarget around $formattedHour. Try 25 min of $focusCategoryName first?';
}

/// Phase 2 (#6) — Habitual distraction window detector & prevention alerts.
///
/// Inspects the last 7 days of `hourly_usage`, excluding any day flagged with
/// `is_outlier = 1` in `daily_usage`. If a social/entertainment app or
/// category was used in the same hour on >= 4 of the last 7 days, schedules
/// a prevention notification 10 minutes before that window (max 2/day).
class HabitDetectionService {
  final LocalDbService _db;

  static const Set<String> targetCategories = {'social', 'entertainment'};
  static const int minDaysRequired = 4;
  static const int lookbackDays = 7;
  static const int maxAlertsPerDay = 2;

  HabitDetectionService(this._db);

  static String _countKey(String date) => 'habit_alerts_count_$date';
  static String _dismissedKey(String date, String windowKey) =>
      'habit_dismissed_${date}_$windowKey';

  /// Query SQLite `hourly_usage` + outlier dates and detect habit windows.
  Future<List<HabitWindow>> detectHabitWindows({
    required DateTime now,
    int minMinutesPerSession = 5,
    Map<String, String> packageFriendlyNames = const {},
  }) async {
    final start = DateTime(now.year, now.month, now.day)
        .subtract(const Duration(days: lookbackDays));
    final startStr = BudgetRulesService.dateKey(start);
    final todayStr = BudgetRulesService.dateKey(now);

    final rows = await _db.getHourlyUsageSince(startStr);
    final outlierDates = await _db.getOutlierDatesSince(startStr);

    return detectFromRows(
      rows: rows,
      outlierDates: outlierDates,
      todayDate: todayStr,
      now: now,
      minMinutesPerSession: minMinutesPerSession,
      packageFriendlyNames: packageFriendlyNames,
    );
  }

  /// Pure-Dart habit detection over [rows] (testable without SQLite).
  static List<HabitWindow> detectFromRows({
    required List<Map<String, dynamic>> rows,
    required Set<String> outlierDates,
    required String todayDate,
    required DateTime now,
    int minMinutesPerSession = 5,
    Map<String, String> packageFriendlyNames = const {},
  }) {
    // Group distinct non-outlier dates (excluding today) by (hour, cat, pkg)
    // and by (hour, cat).
    final pkgDays = <(int, String, String), Set<String>>{};
    final catDays = <(int, String), Set<String>>{};
    final validDates = <String>{};

    for (final row in rows) {
      final date = row[LocalDbService.colDate] as String? ?? '';
      if (date.isEmpty || date == todayDate || outlierDates.contains(date)) {
        continue;
      }
      final hour = (row[LocalDbService.colHour] as num?)?.toInt() ?? -1;
      if (hour < 0 || hour > 23) continue;

      final cat = row[LocalDbService.colCategory] as String? ?? '';
      if (!targetCategories.contains(cat)) continue;

      final pkg = row[LocalDbService.colPackageId] as String? ?? '';
      final mins = (row[LocalDbService.colMinutes] as num?)?.toInt() ?? 0;
      if (mins < minMinutesPerSession) continue;

      validDates.add(date);
      if (pkg.isNotEmpty) {
        pkgDays.putIfAbsent((hour, cat, pkg), () => <String>{}).add(date);
      }
      catDays.putIfAbsent((hour, cat), () => <String>{}).add(date);
    }

    final results = <HabitWindow>[];
    final coveredHourCategory = <(int, String)>{};

    // Prefer specific app habit windows first.
    final sortedPkgEntries = pkgDays.entries.toList()
      ..sort((a, b) => b.value.length.compareTo(a.value.length));

    for (final entry in sortedPkgEntries) {
      final (hour, cat, pkg) = entry.key;
      final days = entry.value.length;
      if (days < minDaysRequired) continue;

      final alertTime = _alertTimeForHour(now, hour);
      results.add(HabitWindow(
        hour: hour,
        categoryId: cat,
        packageId: pkg,
        displayTarget:
            packageFriendlyNames[pkg] ?? _defaultFriendlyName(pkg),
        matchingDays: days,
        totalValidDays: validDates.length,
        alertTime: alertTime,
      ));
      coveredHourCategory.add((hour, cat));
    }

    // Category-level fallback for (hour, cat) not already matched by a single app.
    for (final entry in catDays.entries) {
      final (hour, cat) = entry.key;
      if (coveredHourCategory.contains((hour, cat))) continue;
      final days = entry.value.length;
      if (days < minDaysRequired) continue;

      results.add(HabitWindow(
        hour: hour,
        categoryId: cat,
        displayTarget: BudgetRulesService.categoryNames[cat] ?? cat,
        matchingDays: days,
        totalValidDays: validDates.length,
        alertTime: _alertTimeForHour(now, hour),
      ));
    }

    results.sort((a, b) => a.alertTime.compareTo(b.alertTime));
    return results;
  }

  static DateTime _alertTimeForHour(DateTime now, int hour) {
    final windowStart = DateTime(now.year, now.month, now.day, hour, 0);
    return windowStart.subtract(const Duration(minutes: 10));
  }

  /// Filter detected windows by notification preferences, quiet hours,
  /// user dismissals, and daily cap (max 2/day).
  static List<HabitWindow> selectScheduleableAlerts({
    required SharedPreferences prefs,
    required List<HabitWindow> windows,
    required NotificationPreferences notificationPrefs,
    required DateTime now,
  }) {
    if (!notificationPrefs.masterNudgesEnabled ||
        !notificationPrefs.habitPreventionEnabled) {
      return const [];
    }

    final today = BudgetRulesService.dateKey(now);
    final sentCount = prefs.getInt(_countKey(today)) ?? 0;
    final remainingQuota = maxAlertsPerDay - sentCount;
    if (remainingQuota <= 0) return const [];

    final selected = <HabitWindow>[];
    for (final w in windows) {
      if (selected.length >= remainingQuota) break;
      if (w.alertTime.isBefore(now)) continue;
      if (notificationPrefs.isQuietTime(w.alertTime)) continue;
      if (prefs.getBool(_dismissedKey(today, w.windowKey)) ?? false) {
        continue;
      }
      selected.add(w);
    }
    return selected;
  }

  static Future<void> recordAlertSent(
    SharedPreferences prefs,
    DateTime now,
  ) async {
    final today = BudgetRulesService.dateKey(now);
    final count = prefs.getInt(_countKey(today)) ?? 0;
    await prefs.setInt(_countKey(today), count + 1);
  }

  static Future<void> markWindowDismissed(
    SharedPreferences prefs,
    String windowKey, {
    DateTime? now,
  }) async {
    final today = BudgetRulesService.dateKey(now ?? DateTime.now());
    await prefs.setBool(_dismissedKey(today, windowKey), true);
  }

  static String _defaultFriendlyName(String pkg) {
    const known = {
      'com.instagram.android': 'Instagram',
      'com.google.android.youtube': 'YouTube',
      'com.zhiliaoapp.musically': 'TikTok',
      'com.twitter.android': 'X / Twitter',
      'com.reddit.frontpage': 'Reddit',
      'com.netflix.mediaclient': 'Netflix',
      'com.whatsapp': 'WhatsApp',
      'com.facebook.katana': 'Facebook',
      'com.snapchat.android': 'Snapchat',
      'com.discord': 'Discord',
    };
    if (known.containsKey(pkg)) return known[pkg]!;
    final parts = pkg.split('.');
    final tail = parts.isNotEmpty ? parts.last : pkg;
    if (tail.isEmpty) return pkg;
    return tail[0].toUpperCase() + tail.substring(1);
  }
}
