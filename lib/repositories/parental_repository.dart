import 'package:cloud_firestore/cloud_firestore.dart';

/// CRUD for LinkedProfile, TimeExtensionRequest, and LockdownWindow.
///
/// Schema: `/users/{uid}/linked_profiles/{id}`, `time_extension_requests/{id}`, `lockdown_windows/{id}`
class ParentalRepository {
  final FirebaseFirestore _db;

  ParentalRepository({FirebaseFirestore? db})
      : _db = db ?? FirebaseFirestore.instance;

  CollectionReference _profilesCol(String uid) =>
      _db.collection('users').doc(uid).collection('linked_profiles');

  CollectionReference _requestsCol(String uid) =>
      _db.collection('users').doc(uid).collection('time_extension_requests');

  CollectionReference _lockdownCol(String uid) =>
      _db.collection('users').doc(uid).collection('lockdown_windows');

  // ── Linked Profiles ──

  Future<List<Map<String, dynamic>>> getLinkedProfiles(String uid) async {
    final snap = await _profilesCol(uid).get();
    return snap.docs.map((d) => {'id': d.id, ...d.data() as Map<String, dynamic>}).toList();
  }

  Future<void> addLinkedProfile(String uid, Map<String, dynamic> data) async {
    await _profilesCol(uid).add(data);
  }

  Future<void> removeLinkedProfile(String uid, String profileId) async {
    await _profilesCol(uid).doc(profileId).delete();
  }

  // ── Time Extension Requests ──

  Stream<List<Map<String, dynamic>>> streamPendingRequests(String uid) {
    return _requestsCol(uid)
        .where('status', isEqualTo: 'pending')
        .orderBy('requestedAt', descending: true)
        .snapshots()
        .map((snap) => snap.docs
            .map((d) => {'id': d.id, ...d.data() as Map<String, dynamic>})
            .toList());
  }

  Future<void> resolveRequest(String uid, String requestId, String status) async {
    await _requestsCol(uid).doc(requestId).update({
      'status': status,
      'resolvedAt': DateTime.now().toIso8601String(),
    });
  }

  // ── Lockdown Windows ──

  Future<List<Map<String, dynamic>>> getLockdownWindows(String uid, String profileId) async {
    final snap = await _lockdownCol(uid)
        .where('linkedProfileId', isEqualTo: profileId)
        .get();
    return snap.docs.map((d) => {'id': d.id, ...d.data() as Map<String, dynamic>}).toList();
  }

  Future<void> saveLockdownWindow(String uid, Map<String, dynamic> data) async {
    final id = data['id'] as String?;
    if (id != null) {
      await _lockdownCol(uid).doc(id).set(data, SetOptions(merge: true));
    } else {
      await _lockdownCol(uid).add(data);
    }
  }
}
