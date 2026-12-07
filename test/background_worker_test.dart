import 'package:flutter_test/flutter_test.dart';
import 'package:attention_lens/services/background_worker.dart';

void main() {
  group('Phase 0 — WorkManager budget serialization', () {
    test('roundtrips categoryBudgets via JSON string', () {
      final sample = [
        {'id': 'deep_work', 'name': 'Deep Work', 'allocatedMinutes': 240},
        {'id': 'social', 'name': 'Social', 'allocatedMinutes': 45},
      ];
      final encoded = encodeCategoryBudgets(sample);
      expect(encoded, isA<String>());

      final decoded = decodeCategoryBudgets(encoded);
      expect(decoded, hasLength(2));
      expect(decoded[0]['id'], equals('deep_work'));
      expect(decoded[0]['allocatedMinutes'], equals(240));
      expect(decoded[1]['id'], equals('social'));
    });

    test('handles null, empty, and malformed input safely', () {
      expect(decodeCategoryBudgets(null), isEmpty);
      expect(decodeCategoryBudgets(''), isEmpty);
      expect(decodeCategoryBudgets('not json'), isEmpty);
      expect(decodeCategoryBudgets('{}'), isEmpty);
    });
  });
}
