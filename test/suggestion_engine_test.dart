import 'package:flutter_test/flutter_test.dart';
import 'package:attention_lens/services/local_db_service.dart';
import 'package:attention_lens/services/suggestion_engine.dart';

class _InMemorySuggestionDb extends LocalDbService {
  final List<Map<String, dynamic>> history = [];
  int _nextId = 1;

  @override
  Future<int> recordSuggestionShown({
    required String category,
    required String suggestionId,
    String? suggestionText,
    String? userAction,
    DateTime? shownAt,
  }) async {
    final id = _nextId++;
    history.add({
      LocalDbService.colId: id,
      LocalDbService.colCategory: category,
      LocalDbService.colSuggestionId: suggestionId,
      LocalDbService.colSuggestionText: suggestionText,
      LocalDbService.colShownAt: (shownAt ?? DateTime.now()).toIso8601String(),
      LocalDbService.colUserAction: userAction,
    });
    return id;
  }

  @override
  Future<void> updateSuggestionAction({
    required String category,
    required String suggestionId,
    required String userAction,
  }) async {
    for (int i = history.length - 1; i >= 0; i--) {
      if (history[i][LocalDbService.colCategory] == category &&
          history[i][LocalDbService.colSuggestionId] == suggestionId) {
        history[i][LocalDbService.colUserAction] = userAction;
        return;
      }
    }
    await recordSuggestionShown(
      category: category,
      suggestionId: suggestionId,
      userAction: userAction,
    );
  }

  @override
  Future<List<Map<String, dynamic>>> getRecentSuggestionHistory(
    String category, {
    int limit = 25,
  }) async {
    final filtered = history
        .where((r) => r[LocalDbService.colCategory] == category)
        .toList()
        .reversed
        .take(limit)
        .toList();
    return filtered;
  }
}

void main() {
  group('Phase 2 (#5) — SuggestionEngine pool, diversity & weighting', () {
    test('pool has at least 8 variants for every category x risk combination',
        () {
      const categories = [
        'deep_work',
        'social',
        'learning',
        'entertainment',
        'utility',
      ];
      const risks = ['low', 'medium', 'high'];

      for (final cat in categories) {
        for (final risk in risks) {
          final count = SuggestionEngine.allTemplates
              .where((t) => t.category == cat && t.riskLevel == risk)
              .length;
          expect(
            count,
            greaterThanOrEqualTo(8),
            reason: 'Expected >= 8 templates for ($cat, $risk)',
          );
        }
      }
    });

    test('never repeats any of the last N=5 shown suggestions for a category',
        () async {
      final db = _InMemorySuggestionDb();
      final engine = SuggestionEngine(db, noRepeatWindow: 5);
      final seenIds = <String>[];

      for (int i = 0; i < 6; i++) {
        final res = await engine.pickSuggestion(
          SuggestionContext(
            categoryId: 'social',
            riskLevel: 'high',
            spentMinutes: 55 + i * 2,
            allocatedMinutes: 60,
            projectedMinutes: 90 + i * 5,
            unfinishedLearningMinutes: 45,
            now: DateTime(2026, 12, 2, 14, 0).add(Duration(minutes: i * 10)),
          ),
        );
        // Ensure not in the previous 5 shown IDs
        final prev5 = seenIds.reversed.take(5).toSet();
        expect(prev5.contains(res.suggestionId), isFalse);
        expect(res.message.contains('{'), isFalse); // all placeholders formatted
        seenIds.add(res.suggestionId);
      }
      expect(seenIds.toSet().length, equals(6));
    });

    test('weights toward suggestions with positive past userAction', () async {
      final db = _InMemorySuggestionDb();
      final engine = SuggestionEngine(db, noRepeatWindow: 5);

      // Seed positive actions for 'ent_med_8' outside the last-5 window.
      await db.recordSuggestionShown(
        category: 'entertainment',
        suggestionId: 'ent_med_8',
        userAction: 'pivoted',
        shownAt: DateTime(2026, 11, 20),
      );
      await db.recordSuggestionShown(
        category: 'entertainment',
        suggestionId: 'ent_med_8',
        userAction: 'helpful',
        shownAt: DateTime(2026, 11, 21),
      );

      // Push 5 other items so ent_med_8 is eligible (not in last 5).
      for (int i = 1; i <= 5; i++) {
        await db.recordSuggestionShown(
          category: 'entertainment',
          suggestionId: 'ent_med_$i',
          userAction: 'dismissed',
          shownAt: DateTime(2026, 11, 25 + i),
        );
      }

      final res = await engine.pickSuggestion(
        SuggestionContext(
          categoryId: 'entertainment',
          riskLevel: 'medium',
          spentMinutes: 35,
          allocatedMinutes: 45,
          projectedMinutes: 55,
          now: DateTime(2026, 12, 2, 15, 0),
        ),
      );
      expect(res.suggestionId, equals('ent_med_8'));
      expect(res.message, contains('45m'));
      expect(res.message, contains('35m'));
    });

    test('prefers time-of-day and context-matched templates', () async {
      final db = _InMemorySuggestionDb();
      final engine = SuggestionEngine(db, noRepeatWindow: 5);

      final morning = await engine.pickSuggestion(
        SuggestionContext(
          categoryId: 'social',
          riskLevel: 'low',
          spentMinutes: 15,
          allocatedMinutes: 60,
          now: DateTime(2026, 12, 2, 9, 0),
        ),
        recordHistory: false,
      );
      expect(morning.suggestionId, equals('soc_low_1'));
      expect(morning.message, contains('15m'));
      expect(morning.message, contains('45m'));
    });
  });
}
