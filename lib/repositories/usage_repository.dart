import 'package:cloud_firestore/cloud_firestore.dart';

/// Repository for raw usage data from Android UsageStatsManager.
///
/// Schema: `/users/{uid}/usage_logs/{id}` and `/users/{uid}/usage_entries/{id}`
class UsageRepository {
  final FirebaseFirestore _db;

  UsageRepository({FirebaseFirestore? db})
      : _db = db ?? FirebaseFirestore.instance;

  CollectionReference _logCol(String uid) =>
      _db.collection('users').doc(uid).collection('usage_logs');

  CollectionReference _entryCol(String uid) =>
      _db.collection('users').doc(uid).collection('usage_entries');

  /// Write a batch of usage logs (from UsageStatsManager sync)
  Future<void> batchWriteLogs(String uid, List<Map<String, dynamic>> logs) async {
    final batch = _db.batch();
    for (final log in logs) {
      final ref = _logCol(uid).doc();
      batch.set(ref, log);
    }
    await batch.commit();
  }

  /// Write a single usage entry (processed from a log)
  Future<void> writeEntry(String uid, Map<String, dynamic> entry) async {
    await _entryCol(uid).add(entry);
  }

  /// Get today's usage entries for the Statement screen
  Future<List<Map<String, dynamic>>> getTodayEntries(String uid) async {
    final start = DateTime.now().copyWith(hour: 0, minute: 0, second: 0);
    final snap = await _entryCol(uid)
        .where('timestamp', isGreaterThanOrEqualTo: start.toIso8601String())
        .orderBy('timestamp', descending: true)
        .get();
    return snap.docs.map((d) => d.data() as Map<String, dynamic>).toList();
  }

  /// Get usage entries for a date range (for Insights)
  Future<List<Map<String, dynamic>>> getEntriesInRange(
    String uid,
    DateTime start,
    DateTime end,
  ) async {
    final snap = await _entryCol(uid)
        .where('timestamp', isGreaterThanOrEqualTo: start.toIso8601String())
        .where('timestamp', isLessThanOrEqualTo: end.toIso8601String())
        .orderBy('timestamp', descending: true)
        .get();
    return snap.docs.map((d) => d.data() as Map<String, dynamic>).toList();
  }

  /// Stream today's total minutes (for live Dashboard updates)
  Stream<int> streamTodayTotal(String uid) {
    final start = DateTime.now().copyWith(hour: 0, minute: 0, second: 0);
    return _entryCol(uid)
        .where('timestamp', isGreaterThanOrEqualTo: start.toIso8601String())
        .snapshots()
        .map((snap) {
      return snap.docs.fold<int>(0, (total, doc) {
        final data = doc.data() as Map<String, dynamic>;
        return total + ((data['minutesSpent'] as num?)?.toInt() ?? 0);
      });
    });
  }
}
