import 'package:flutter/services.dart';
import '../models/usage_log.dart';

/// Wraps Android UsageStatsManager via a MethodChannel.
///
/// Returns one [UsageLog] per package (already aggregated by Android's
/// INTERVAL_DAILY query — no duplicate packages). The `lastTimeUsed`
/// field carries the real timestamp of the last session so the Statement
/// screen can show "2:34 PM" instead of "12:00 AM".
class UsageTrackingService {
  static const _channel = MethodChannel('com.attentionlens/usage_stats');

  /// Fetch usage since midnight today.
  /// Returns empty list if permission not granted or platform unavailable.
  Future<List<UsageLog>> fetchTodayUsage() async {
    final now = DateTime.now();
    final midnight = now.copyWith(hour: 0, minute: 0, second: 0, millisecond: 0);
    return _fetchRange(start: midnight, end: now);
  }

  /// Fetch yesterday's usage (midnight-to-midnight window).
  /// Used by the Statement screen's Yesterday section when SQLite has no data.
  Future<List<UsageLog>> fetchYesterdayUsage() async {
    final now = DateTime.now();
    final todayMidnight =
        now.copyWith(hour: 0, minute: 0, second: 0, millisecond: 0);
    final yesterdayMidnight =
        todayMidnight.subtract(const Duration(days: 1));
    return _fetchRange(start: yesterdayMidnight, end: todayMidnight);
  }

  /// Internal: fetch usage for an arbitrary [start]–[end] window.
  Future<List<UsageLog>> _fetchRange({
    required DateTime start,
    required DateTime end,
  }) async {
    try {
      final result = await _channel.invokeMethod<List<dynamic>>(
        'getAppUsage',
        {
          'startTime': start.millisecondsSinceEpoch,
          'endTime': end.millisecondsSinceEpoch,
        },
      );

      if (result == null) return [];

      return result
          .cast<Map<dynamic, dynamic>>()
          .where((m) => (m['durationMinutes'] as int? ?? 0) > 0)
          .map((m) {
            final pkg = m['packageName'] as String;
            final lastMs = m['lastTimeUsed'];
            final lastUsed = lastMs != null
                ? DateTime.fromMillisecondsSinceEpoch((lastMs as num).toInt())
                : end; // fallback to range end if not provided

            return UsageLog(
              id: '${pkg}_${start.millisecondsSinceEpoch}',
              packageId: pkg,
              startTime: start,
              endTime: end,
              durationMinutes: m['durationMinutes'] as int,
              lastTimeUsed: lastUsed,
            );
          })
          .toList();
    } catch (_) {
      return [];
    }
  }

  /// Fetch hourly buckets for the 24-hour area chart.
  Future<List<int>> fetchHourlyBuckets() async {
    try {
      final result = await _channel
          .invokeMethod<List<dynamic>>('getHourlyBuckets');
      if (result != null) {
        return result.cast<int>();
      }
    } catch (_) {
      // ignore
    }
    return List<int>.filled(24, 0);
  }
}
