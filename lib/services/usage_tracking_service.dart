import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/allowed_app.dart';
import '../models/usage_log.dart';
import 'usage_overlap_calculator.dart';

final usageTrackingServiceProvider =
    Provider<UsageTrackingService>((ref) => UsageTrackingService());

/// Wraps Android UsageStatsManager & PackageManager via MethodChannels.
///
/// Returns one [UsageLog] per package (already aggregated by Android's
/// INTERVAL_DAILY query — no duplicate packages). The `lastTimeUsed`
/// field carries the real timestamp of the last session so the Statement
/// screen can show "2:34 PM" instead of "12:00 AM".
class UsageTrackingService {
  static const _channel = MethodChannel('com.attentionlens/usage_stats');
  static const _packageEventChannel =
      EventChannel('com.attentionlens/package_events');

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
              appLabel: m['appLabel'] as String?,
              osCategory: (m['osCategory'] as num?)?.toInt(),
            );
          })
          .toList();
    } catch (_) {
      return [];
    }
  }

  /// Fetch launchable apps on device with Android labels & ApplicationInfo.category.
  Future<List<({String packageId, String appLabel, int osCategory})>>
      fetchInstalledApps() async {
    try {
      final raw = await _channel
          .invokeMethod<List<dynamic>>('getInstalledLaunchableApps');
      if (raw == null) return const [];
      return raw
          .cast<Map<dynamic, dynamic>>()
          .map((m) => (
                packageId: (m['packageId'] as String?) ?? '',
                appLabel: (m['appLabel'] as String?) ?? '',
                osCategory: (m['osCategory'] as num?)?.toInt() ?? -1,
              ))
          .where((e) => e.packageId.isNotEmpty)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  /// Fetch full launcher-visible catalog (including system, OEM, and exposed
  /// work/clone profile apps) plus Android OS default role holders.
  Future<({List<InstalledAppInfo> apps, OsRoleHoldersInfo roles})>
      fetchDetailedInstalledApps({
    bool forceRefresh = false,
    bool includeSelf = true,
  }) async {
    final raw = await _channel.invokeMapMethod<dynamic, dynamic>(
      'getDetailedInstalledApps',
      {
        'forceRefresh': forceRefresh,
        'includeSelf': includeSelf,
      },
    );
    if (raw == null) {
      return (apps: const <InstalledAppInfo>[], roles: const OsRoleHoldersInfo());
    }
    final rawApps = (raw['apps'] as List?) ?? const [];
    final apps = rawApps
        .whereType<Map<dynamic, dynamic>>()
        .map(InstalledAppInfo.fromMap)
        .where((a) => a.packageId.isNotEmpty)
        .toList();
    final roles = OsRoleHoldersInfo.fromMap(raw['roles'] as Map<dynamic, dynamic>?);
    return (apps: apps, roles: roles);
  }

  /// Fetch downscaled PNG app icons lazily for currently visible rows.
  Future<Map<String, Uint8List>> fetchAppIconsBatch(
    List<({String appKey, String packageId, int userSerial})> requests, {
    int sizePx = 96,
  }) async {
    if (requests.isEmpty) return const {};
    try {
      final raw = await _channel.invokeMapMethod<dynamic, dynamic>(
        'getAppIconsBatch',
        {
          'sizePx': sizePx,
          'requests': [
            for (final r in requests)
              {
                'appKey': r.appKey,
                'packageId': r.packageId,
                'userSerial': r.userSerial,
              },
          ],
        },
      );
      if (raw == null) return const {};
      final out = <String, Uint8List>{};
      for (final entry in raw.entries) {
        final v = entry.value;
        if (v is Uint8List && v.isNotEmpty) {
          out[entry.key.toString()] = v;
        }
      }
      return out;
    } catch (_) {
      return const {};
    }
  }

  /// Real-time stream of OS package add / remove / replace broadcasts.
  Stream<({String action, String packageId, bool replacing, int timestampMs})>
      get packageEventStream {
    return _packageEventChannel.receiveBroadcastStream().map((raw) {
      if (raw is Map) {
        return (
          action: raw['action']?.toString() ?? '',
          packageId: raw['packageId']?.toString() ?? '',
          replacing: raw['replacing'] as bool? ?? false,
          timestampMs: (raw['timestampMs'] as num?)?.toInt() ?? 0,
        );
      }
      return (action: '', packageId: '', replacing: false, timestampMs: 0);
    }).where((e) => e.packageId.isNotEmpty && e.action.isNotEmpty);
  }

  /// Fetch Android ApplicationInfo.category codes for a list of packages.
  Future<Map<String, int>> fetchOsCategories(List<String> packages) async {
    if (packages.isEmpty) return const {};
    try {
      final raw = await _channel.invokeMapMethod<dynamic, dynamic>(
        'getAppOsCategories',
        {'packages': packages},
      );
      if (raw == null) return const {};
      return {
        for (final entry in raw.entries)
          entry.key.toString(): (entry.value as num?)?.toInt() ?? -1,
      };
    } catch (_) {
      return const {};
    }
  }

  /// Fetch today's foreground window intervals using `UsageStatsManager.queryEvents`
  /// for split-screen overlap deduplication (#8).
  Future<List<ForegroundAppInterval>> fetchTodayIntervals() async {
    try {
      final now = DateTime.now();
      final midnight = now.copyWith(hour: 0, minute: 0, second: 0, millisecond: 0);
      final raw = await _channel.invokeMethod<List<dynamic>>(
        'getAppIntervals',
        {
          'startTime': midnight.millisecondsSinceEpoch,
          'endTime': now.millisecondsSinceEpoch,
        },
      );
      if (raw == null) return const [];
      return raw.cast<Map<dynamic, dynamic>>().map((m) {
        return ForegroundAppInterval(
          packageId: m['packageName'] as String? ?? '',
          startMs: (m['startMs'] as num?)?.toInt() ?? 0,
          endMs: (m['endMs'] as num?)?.toInt() ?? 0,
        );
      }).where((iv) => iv.packageId.isNotEmpty && iv.endMs > iv.startMs).toList();
    } catch (_) {
      return const [];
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

  /// Fetch per-hour per-package usage rows for habit window detection (#6).
  Future<List<({int hour, String packageName, int minutes})>>
      fetchHourlyAppUsage({DateTime? day}) async {
    try {
      final target = day ?? DateTime.now();
      final start = DateTime(target.year, target.month, target.day);
      final end = day == null
          ? DateTime.now()
          : start.add(const Duration(days: 1));
      final raw = await _channel.invokeMethod<List<dynamic>>(
        'getHourlyAppUsage',
        {
          'startTime': start.millisecondsSinceEpoch,
          'endTime': end.millisecondsSinceEpoch,
        },
      );
      if (raw == null) return const [];
      return raw.cast<Map<dynamic, dynamic>>().map((m) {
        return (
          hour: (m['hour'] as num?)?.toInt() ?? 0,
          packageName: m['packageName'] as String? ?? '',
          minutes: (m['minutes'] as num?)?.toInt() ?? 0,
        );
      }).where((e) => e.packageName.isNotEmpty && e.minutes > 0).toList();
    } catch (_) {
      return const [];
    }
  }
}
