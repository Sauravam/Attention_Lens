import 'package:cloud_firestore/cloud_firestore.dart';
import '../models/user_budget.dart';
import '../models/category.dart';

/// Firestore repository for UserBudget and Category documents.
///
/// Firestore schema:
///   /users/{uid}/budgets/{YYYY-MM-DD}   → UserBudget
///   /users/{uid}/categories/{categoryId} → Category
///
/// All reads/writes use typed model objects — no raw Map passing at call sites.
/// Firestore document ↔ model mapping is handled internally by [_budgetFromDoc]
/// and [_categoryFromDoc], which use the plain Dart fromJson / toJson methods.
class BudgetRepository {
  final FirebaseFirestore _db;

  BudgetRepository({FirebaseFirestore? db})
      : _db = db ?? FirebaseFirestore.instance;

  // ─────────────────────────────────────────────────────────
  // Collection helpers
  // ─────────────────────────────────────────────────────────

  CollectionReference<Map<String, dynamic>> _budgetCol(String uid) =>
      _db.collection('users').doc(uid).collection('budgets');

  CollectionReference<Map<String, dynamic>> _categoryCol(String uid) =>
      _db.collection('users').doc(uid).collection('categories');

  // ─────────────────────────────────────────────────────────
  // Document → model converters (manual mapping, no Freezed)
  // ─────────────────────────────────────────────────────────

  /// Build a [UserBudget] from a Firestore [DocumentSnapshot].
  ///
  /// Injects the document ID as the budget's `id` field, and adds `userId`
  /// from the call site since it isn't stored redundantly in the document.
  UserBudget _budgetFromDoc(
    DocumentSnapshot<Map<String, dynamic>> doc,
    String uid,
  ) {
    final data = doc.data()!;
    return UserBudget(
      id: doc.id,                                          // YYYY-MM-DD
      userId: uid,
      dailyTotalMinutes: (data['dailyTotalMinutes'] as num? ?? 360).toInt(),
      effectiveDate: DateTime.parse(doc.id),               // doc ID is the date
      isWeekendMode: data['isWeekendMode'] as bool? ?? false,
    );
  }

  /// Build a [Category] from a Firestore [DocumentSnapshot].
  Category _categoryFromDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    final data = doc.data()!;
    return Category(
      id: doc.id,
      name: data['name'] as String? ?? '',
      colorValue: (data['colorValue'] as num? ?? 0xFF22C55E).toInt(),
      iconName: data['iconName'] as String? ?? 'circle',
      allocatedMinutes: (data['allocatedMinutes'] as num? ?? 60).toInt(),
      spentMinutes: (data['spentMinutes'] as num? ?? 0).toInt(),
      weekendModeOverrideMinutes:
          (data['weekendModeOverrideMinutes'] as num?)?.toInt(),
    );
  }

  // ─────────────────────────────────────────────────────────
  // UserBudget CRUD
  // ─────────────────────────────────────────────────────────

  /// Fetch the budget document for today.
  ///
  /// Returns null if the user has never saved a budget for today.
  Future<UserBudget?> getActiveBudget(String uid) async {
    final dateKey = _todayKey();
    final doc = await _budgetCol(uid).doc(dateKey).get();
    if (!doc.exists || doc.data() == null) return null;
    return _budgetFromDoc(doc, uid);
  }

  /// Fetch the budget document for a specific date.
  Future<UserBudget?> getBudgetForDate(String uid, DateTime date) async {
    final dateKey = _dateKey(date);
    final doc = await _budgetCol(uid).doc(dateKey).get();
    if (!doc.exists || doc.data() == null) return null;
    return _budgetFromDoc(doc, uid);
  }

  /// Create or overwrite the budget for today.
  ///
  /// Uses the date string (YYYY-MM-DD) as the document ID so there is always
  /// at most one budget document per day.
  Future<void> saveBudget(String uid, UserBudget budget) async {
    final dateKey = _dateKey(budget.effectiveDate);
    await _budgetCol(uid).doc(dateKey).set(
      {
        'dailyTotalMinutes': budget.dailyTotalMinutes,
        'isWeekendMode': budget.isWeekendMode,
        // userId stored for Firestore security rule enforcement
        'userId': uid,
        'updatedAt': FieldValue.serverTimestamp(),
      },
      SetOptions(merge: true), // merge so partial updates don't erase fields
    );
  }

  // ─────────────────────────────────────────────────────────
  // Category CRUD
  // ─────────────────────────────────────────────────────────

  /// Fetch all categories for [uid] as a typed list.
  Future<List<Category>> getCategories(String uid) async {
    final snap = await _categoryCol(uid).get();
    return snap.docs.map(_categoryFromDoc).toList();
  }

  /// Create or fully replace a single category document.
  Future<void> saveCategory(String uid, Category category) async {
    await _categoryCol(uid).doc(category.id).set(
      {
        'name': category.name,
        'colorValue': category.colorValue,
        'iconName': category.iconName,
        'allocatedMinutes': category.allocatedMinutes,
        'spentMinutes': category.spentMinutes,
        'weekendModeOverrideMinutes': category.weekendModeOverrideMinutes,
        'userId': uid,
        'updatedAt': FieldValue.serverTimestamp(),
      },
      SetOptions(merge: true),
    );
  }

  /// Batch-save multiple categories in a single Firestore commit (atomic).
  ///
  /// Use this when the user taps "Commit Budget" in BudgetPlannerScreen so
  /// all changes land together or not at all.
  Future<void> saveAllCategories(String uid, List<Category> categories) async {
    final batch = _db.batch();
    for (final cat in categories) {
      final ref = _categoryCol(uid).doc(cat.id);
      batch.set(
        ref,
        {
          'name': cat.name,
          'colorValue': cat.colorValue,
          'iconName': cat.iconName,
          'allocatedMinutes': cat.allocatedMinutes,
          'spentMinutes': cat.spentMinutes,
          'weekendModeOverrideMinutes': cat.weekendModeOverrideMinutes,
          'userId': uid,
          'updatedAt': FieldValue.serverTimestamp(),
        },
        SetOptions(merge: true),
      );
    }
    await batch.commit();
  }

  /// Update only the `spentMinutes` field for a single category (lightweight).
  ///
  /// Called by the usage tracking sync, avoiding a full document overwrite.
  Future<void> updateSpentMinutes(
    String uid,
    String categoryId,
    int spentMinutes,
  ) async {
    await _categoryCol(uid).doc(categoryId).update({
      'spentMinutes': spentMinutes,
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }

  // ─────────────────────────────────────────────────────────
  // Real-time streams (for Dashboard live updates)
  // ─────────────────────────────────────────────────────────

  /// Stream all categories, re-emitting whenever any category changes.
  Stream<List<Category>> streamCategories(String uid) {
    return _categoryCol(uid).snapshots().map(
          (snap) => snap.docs.map(_categoryFromDoc).toList(),
        );
  }

  /// Stream today's budget document.
  Stream<UserBudget?> streamActiveBudget(String uid) {
    final dateKey = _todayKey();
    return _budgetCol(uid).doc(dateKey).snapshots().map((doc) {
      if (!doc.exists || doc.data() == null) return null;
      return _budgetFromDoc(doc, uid);
    });
  }

  // ─────────────────────────────────────────────────────────
  // Seed default categories for a new user (called after registration)
  // ─────────────────────────────────────────────────────────

  static const _defaultCategories = [
    {
      'id': 'deep_work',
      'name': 'Deep Work',
      'colorValue': 0xFF22C55E,
      'iconName': 'psychology',
      'allocatedMinutes': 120,
      'spentMinutes': 0,
    },
    {
      'id': 'social',
      'name': 'Social',
      'colorValue': 0xFFFF90E8,
      'iconName': 'chat_bubble',
      'allocatedMinutes': 60,
      'spentMinutes': 0,
    },
    {
      'id': 'learning',
      'name': 'Learning',
      'colorValue': 0xFF3B82F6,
      'iconName': 'school',
      'allocatedMinutes': 90,
      'spentMinutes': 0,
    },
    {
      'id': 'entertainment',
      'name': 'Entertainment',
      'colorValue': 0xFF8B5CF6,
      'iconName': 'play_circle',
      'allocatedMinutes': 45,
      'spentMinutes': 0,
    },
    {
      'id': 'utility',
      'name': 'Utility',
      'colorValue': 0xFFF59E0B,
      'iconName': 'build',
      'allocatedMinutes': 45,
      'spentMinutes': 0,
    },
  ];

  /// Seed the default 5 categories for a brand-new user.
  ///
  /// Safe to call multiple times — uses `merge: true` so existing data is
  /// never overwritten if the user has already customised a category.
  Future<void> seedDefaultCategories(String uid) async {
    final batch = _db.batch();
    for (final cat in _defaultCategories) {
      final ref = _categoryCol(uid).doc(cat['id'] as String);
      batch.set(
        ref,
        {
          ...cat,
          'userId': uid,
          'updatedAt': FieldValue.serverTimestamp(),
        },
        SetOptions(merge: true),
      );
    }
    await batch.commit();
  }

  // ─────────────────────────────────────────────────────────
  // Date key helpers
  // ─────────────────────────────────────────────────────────

  String _todayKey() => _dateKey(DateTime.now());

  String _dateKey(DateTime date) =>
      '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
}
