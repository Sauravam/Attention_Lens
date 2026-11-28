import 'package:cloud_firestore/cloud_firestore.dart';

/// Computes WeeklyInsight from UsageLog aggregations.
class InsightsRepository {
  final FirebaseFirestore _db;

  InsightsRepository({FirebaseFirestore? db})
      : _db = db ?? FirebaseFirestore.instance;

  CollectionReference _entryCol(String uid) =>
      _db.collection('users').doc(uid).collection('usage_entries');

  /// Aggregate usage per category for a week
  Future<Map<String, int>> getWeeklyCategoryTotals(
    String uid,
    DateTime weekStart,
  ) async {
    final weekEnd = weekStart.add(const Duration(days: 7));
    final snap = await _entryCol(uid)
        .where('timestamp', isGreaterThanOrEqualTo: weekStart.toIso8601String())
        .where('timestamp', isLessThan: weekEnd.toIso8601String())
        .get();

    final totals = <String, int>{};
    for (final doc in snap.docs) {
      final data = doc.data() as Map<String, dynamic>;
      final catId = data['categoryId'] as String? ?? 'unknown';
      final minutes = (data['minutesSpent'] as num?)?.toInt() ?? 0;
      totals[catId] = (totals[catId] ?? 0) + minutes;
    }
    return totals;
  }

  /// Get daily totals for a week (7 values for the bar chart)
  Future<List<int>> getDailyTotals(String uid, DateTime weekStart) async {
    final results = List<int>.filled(7, 0);
    for (int d = 0; d < 7; d++) {
      final dayStart = weekStart.add(Duration(days: d));
      final dayEnd = dayStart.add(const Duration(days: 1));
      final snap = await _entryCol(uid)
          .where('timestamp', isGreaterThanOrEqualTo: dayStart.toIso8601String())
          .where('timestamp', isLessThan: dayEnd.toIso8601String())
          .get();

      for (final doc in snap.docs) {
        final data = doc.data() as Map<String, dynamic>;
        results[d] += (data['minutesSpent'] as num?)?.toInt() ?? 0;
      }
    }
    return results;
  }

  /// Get top apps by usage (for the ranking list)
  Future<List<Map<String, dynamic>>> getTopApps(
    String uid,
    DateTime start,
    DateTime end, {
    int limit = 5,
  }) async {
    final snap = await _entryCol(uid)
        .where('timestamp', isGreaterThanOrEqualTo: start.toIso8601String())
        .where('timestamp', isLessThanOrEqualTo: end.toIso8601String())
        .get();

    final appTotals = <String, int>{};
    final appMeta = <String, Map<String, dynamic>>{};

    for (final doc in snap.docs) {
      final data = doc.data() as Map<String, dynamic>;
      final appName = data['appName'] as String? ?? 'Unknown';
      final minutes = (data['minutesSpent'] as num?)?.toInt() ?? 0;
      appTotals[appName] = (appTotals[appName] ?? 0) + minutes;
      appMeta[appName] = data;
    }

    final sorted = appTotals.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    return sorted.take(limit).map((e) => {
          'appName': e.key,
          'totalMinutes': e.value,
          'categoryId': appMeta[e.key]?['categoryId'],
        }).toList();
  }
}
