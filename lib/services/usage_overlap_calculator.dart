import 'dart:math' as math;

/// Raw foreground interval for a single app window from `UsageStatsManager.queryEvents`
/// or `AccessibilityService`.
class ForegroundAppInterval {
  final String packageId;
  final int startMs;
  final int endMs;

  const ForegroundAppInterval({
    required this.packageId,
    required this.startMs,
    required this.endMs,
  });

  int get durationMs => math.max(0, endMs - startMs);
}

/// Pure-Dart calculator for split-screen & multi-window usage attribution (#8).
///
/// Rules:
/// - When two apps in the SAME category overlap in wall-clock time, that
///   category's overlapping wall-clock duration is counted only ONCE.
/// - When two apps in DIFFERENT categories overlap in wall-clock time,
///   each category receives full credit for its active window duration.
class UsageOverlapCalculator {
  const UsageOverlapCalculator._();

  /// Compute deduplicated minutes per category across [intervals].
  static Map<String, int> aggregateCategoryMinutes(
    List<ForegroundAppInterval> intervals,
    String Function(String packageId) categoryResolver,
  ) {
    final spansByCategory = <String, List<(int start, int end)>>{};

    for (final iv in intervals) {
      if (iv.endMs <= iv.startMs) continue;
      final cat = categoryResolver(iv.packageId);
      spansByCategory.putIfAbsent(cat, () => []).add((iv.startMs, iv.endMs));
    }

    final result = <String, int>{};
    for (final entry in spansByCategory.entries) {
      final mergedMs = mergedSpanDurationMs(entry.value);
      final mins = mergedMs ~/ 60000;
      if (mins > 0) {
        result[entry.key] = mins;
      }
    }
    return result;
  }

  /// Compute visible minutes per package (merging overlapping spans of the
  /// same package across activities).
  static Map<String, int> aggregatePackageMinutes(
    List<ForegroundAppInterval> intervals,
  ) {
    final spansByPkg = <String, List<(int start, int end)>>{};
    for (final iv in intervals) {
      if (iv.endMs <= iv.startMs) continue;
      spansByPkg
          .putIfAbsent(iv.packageId, () => [])
          .add((iv.startMs, iv.endMs));
    }

    final result = <String, int>{};
    for (final entry in spansByPkg.entries) {
      final mins = mergedSpanDurationMs(entry.value) ~/ 60000;
      if (mins > 0) {
        result[entry.key] = mins;
      }
    }
    return result;
  }

  /// Sweep-line union duration of half-open `[start, end)` intervals in ms.
  static int mergedSpanDurationMs(List<(int start, int end)> spans) {
    if (spans.isEmpty) return 0;
    final sorted = List<(int start, int end)>.from(spans)
      ..sort((a, b) => a.$1.compareTo(b.$1));

    var total = 0;
    var curStart = sorted.first.$1;
    var curEnd = sorted.first.$2;

    for (int i = 1; i < sorted.length; i++) {
      final (s, e) = sorted[i];
      if (e <= s) continue;
      if (s <= curEnd) {
        if (e > curEnd) curEnd = e;
      } else {
        total += curEnd - curStart;
        curStart = s;
        curEnd = e;
      }
    }
    total += curEnd - curStart;
    return total;
  }
}
