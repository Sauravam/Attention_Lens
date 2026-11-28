import 'package:cloud_firestore/cloud_firestore.dart';

/// CRUD for NudgeEvent and NotificationPreferences.
///
/// Schema: `/users/{uid}/nudge_events/{id}` and `/users/{uid}/notification_prefs`
class NudgeRepository {
  final FirebaseFirestore _db;

  NudgeRepository({FirebaseFirestore? db})
      : _db = db ?? FirebaseFirestore.instance;

  CollectionReference _nudgeCol(String uid) =>
      _db.collection('users').doc(uid).collection('nudge_events');

  DocumentReference _prefsDoc(String uid) =>
      _db.collection('users').doc(uid).collection('settings').doc('notification_prefs');

  /// Log a nudge event
  Future<void> logNudge(String uid, Map<String, dynamic> event) async {
    await _nudgeCol(uid).add(event);
  }

  /// Get recent nudge events
  Future<List<Map<String, dynamic>>> getRecentNudges(String uid, {int limit = 20}) async {
    final snap = await _nudgeCol(uid)
        .orderBy('deliveredAt', descending: true)
        .limit(limit)
        .get();
    return snap.docs.map((d) => d.data() as Map<String, dynamic>).toList();
  }

  /// Get notification preferences
  Future<Map<String, dynamic>?> getPreferences(String uid) async {
    final snap = await _prefsDoc(uid).get();
    return snap.data() as Map<String, dynamic>?;
  }

  /// Save notification preferences
  Future<void> savePreferences(String uid, Map<String, dynamic> prefs) async {
    await _prefsDoc(uid).set(prefs, SetOptions(merge: true));
  }
}
