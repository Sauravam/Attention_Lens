import 'package:flutter_test/flutter_test.dart';
import 'package:attention_lens/services/usage_overlap_calculator.dart';

void main() {
  group('Phase 3 (#8) — Split-screen overlap deduplication', () {
    test('counts overlapping same-category apps only once', () {
      const base = 1700000000000;
      const min = 60 * 1000;

      // YouTube [0..30m] and Netflix [15..45m], both entertainment.
      // Union = [0..45m] = 45 minutes (NOT 60m).
      final intervals = [
        const ForegroundAppInterval(
          packageId: 'com.google.android.youtube',
          startMs: base,
          endMs: base + 30 * min,
        ),
        const ForegroundAppInterval(
          packageId: 'com.netflix.mediaclient',
          startMs: base + 15 * min,
          endMs: base + 45 * min,
        ),
      ];

      final totals = UsageOverlapCalculator.aggregateCategoryMinutes(
        intervals,
        (_) => 'entertainment',
      );

      expect(totals['entertainment'], equals(45));
    });

    test('credits each category when overlapping apps are in different categories',
        () {
      const base = 1700000000000;
      const min = 60 * 1000;

      // Notion (deep_work) [0..30m] + YouTube (entertainment) [10..40m]
      // => deep_work = 30m, entertainment = 30m.
      final intervals = [
        const ForegroundAppInterval(
          packageId: 'notion.id',
          startMs: base,
          endMs: base + 30 * min,
        ),
        const ForegroundAppInterval(
          packageId: 'com.google.android.youtube',
          startMs: base + 10 * min,
          endMs: base + 40 * min,
        ),
      ];

      final totals = UsageOverlapCalculator.aggregateCategoryMinutes(
        intervals,
        (pkg) => pkg == 'notion.id' ? 'deep_work' : 'entertainment',
      );

      expect(totals['deep_work'], equals(30));
      expect(totals['entertainment'], equals(30));
    });

    test('handles disjoint spans and zero-duration spans safely', () {
      const base = 1700000000000;
      const min = 60 * 1000;

      final intervals = [
        const ForegroundAppInterval(
          packageId: 'com.instagram.android',
          startMs: base,
          endMs: base + 10 * min,
        ),
        const ForegroundAppInterval(
          packageId: 'com.instagram.android',
          startMs: base + 20 * min,
          endMs: base + 35 * min,
        ),
        const ForegroundAppInterval(
          packageId: 'com.whatsapp',
          startMs: base + 30 * min,
          endMs: base + 30 * min, // 0 duration
        ),
      ];

      final totals = UsageOverlapCalculator.aggregateCategoryMinutes(
        intervals,
        (_) => 'social',
      );

      expect(totals['social'], equals(25));
    });
  });
}
