import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:attention_lens/models/nudge_event.dart';
import 'package:attention_lens/models/usage_log.dart';
import 'package:attention_lens/providers/accessibility_provider.dart';
import 'package:attention_lens/providers/budget_provider.dart';
import 'package:attention_lens/providers/insights_provider.dart';
import 'package:attention_lens/providers/timer_provider.dart'
    show sharedPreferencesProvider;
import 'package:attention_lens/providers/usage_provider.dart';
import 'package:attention_lens/screens/statement/statement_screen.dart';
import 'package:attention_lens/services/accessibility_bridge_service.dart';
import 'package:attention_lens/services/app_icon_service.dart';
import 'package:attention_lens/services/local_db_service.dart';
import 'package:attention_lens/services/usage_aggregation_service.dart';
import 'package:attention_lens/services/usage_overlap_calculator.dart';
import 'package:attention_lens/services/usage_tracking_service.dart';
import 'package:attention_lens/theme/app_theme.dart';

class _RecordingDb extends LocalDbService {
  final List<(String, String)> savedOverrides = [];
  final List<(int, String)> updatedSessionCategories = [];

  @override
  Future<Map<String, String>> getContentOverrides() async => {
        for (final (k, v) in savedOverrides) k: v,
      };

  @override
  Future<void> saveContentOverride(String key, String category) async {
    savedOverrides.add((key, category));
  }

  @override
  Future<void> updateContentSessionCategory(
    int id,
    String category, {
    double confidence = 1.0,
  }) async {
    updatedSessionCategories.add((id, category));
  }

  @override
  Future<List<Map<String, dynamic>>> getContentSessionsForRange({
    required String startDate,
    required String endDate,
  }) async =>
      const [];

  @override
  Future<List<Map<String, dynamic>>> getLast30Days() async => const [];

  @override
  Future<List<Map<String, dynamic>>> getAllDailyUsage({
    String? startDate,
  }) async =>
      const [];
}

class _RecordingBridge extends AccessibilityBridgeService {
  String? lastOverrideJson;
  String? lastActivePackage;
  String? lastActiveCategory;

  @override
  Stream<NativePermissionBundle> get permissionEventStream =>
      const Stream.empty();

  @override
  Future<bool> isEnabled() async => true;

  @override
  Future<NativePermissionBundle?> getPermissionBundle({
    bool forceRefresh = false,
  }) async =>
      const NativePermissionBundle(
        usageGranted: true,
        accessibilityEnabled: true,
        overlayGranted: true,
      );

  @override
  Future<List<NudgeEvent>> consumePendingPauseEvents() async => const [];

  @override
  Future<void> updateContentRules({
    String? keywordsJson,
    Map<String, String>? overrides,
  }) async {
    final map = overrides ?? const {};
    lastOverrideJson = map.entries.map((e) => '${e.key}=${e.value}').join(',');
  }

  @override
  Future<void> setActiveContentCategory({
    required String packageId,
    String? categoryId,
  }) async {
    lastActivePackage = packageId;
    lastActiveCategory = categoryId;
  }
}

class _StubTracker extends UsageTrackingService {
  @override
  Future<List<UsageLog>> fetchTodayUsage() async => const [];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('v1.6 Part 2 — Single UsageAggregationService & Content UI', () {
    test(
        'aggregateDay reconciles within <= 1m across YouTube/browser splits, Focus, excluded apps & split-screen overlap',
        () {
      const baseMs = 1764750000000;
      final agg = UsageAggregationService.aggregateDay(
        dateStr: '2026-12-03',
        appsByPackage: {
          'com.google.android.youtube': AppMetadataInput(
            packageId: 'com.google.android.youtube',
            appName: 'YouTube',
            totalMinutes: 60,
            defaultCategory: 'entertainment',
            categorySource: 'curated',
            categoryConfidence: 0.9,
            lastUsedAt: DateTime(2026, 12, 3, 18, 0),
          ),
          'com.android.chrome': AppMetadataInput(
            packageId: 'com.android.chrome',
            appName: 'Chrome',
            totalMinutes: 30,
            defaultCategory: 'utility',
            categorySource: 'curated',
            categoryConfidence: 0.9,
            lastUsedAt: DateTime(2026, 12, 3, 17, 0),
          ),
          'md.obsidian': AppMetadataInput(
            packageId: 'md.obsidian',
            appName: 'Obsidian',
            totalMinutes: 40,
            defaultCategory: 'deep_work',
            categorySource: 'curated',
            categoryConfidence: 0.95,
            lastUsedAt: DateTime(2026, 12, 3, 16, 0),
          ),
          'com.whatsapp': AppMetadataInput(
            packageId: 'com.whatsapp',
            appName: 'WhatsApp',
            totalMinutes: 25,
            defaultCategory: 'social',
            categorySource: 'curated',
            categoryConfidence: 0.95,
            lastUsedAt: DateTime(2026, 12, 3, 15, 0),
          ),
        },
        // Overlapping 10 minutes between Obsidian (deep_work) & Chrome (default/utility vs content)
        intervals: [
          ForegroundAppInterval(
            packageId: 'md.obsidian',
            startMs: baseMs,
            endMs: baseMs + 40 * 60000,
          ),
          ForegroundAppInterval(
            packageId: 'com.android.chrome',
            startMs: baseMs + 10 * 60000,
            endMs: baseMs + 20 * 60000,
          ),
        ],
        contentSessions: [
          StoredContentSession(
            rowId: 101,
            date: '2026-12-03',
            packageId: 'com.google.android.youtube',
            source: 'youtube',
            domain: 'mit_ocw',
            category: 'learning',
            contentType: 'lecture',
            startTs: baseMs,
            endTs: baseMs + 40 * 60000,
            confidence: 0.89,
          ),
          StoredContentSession(
            rowId: 102,
            date: '2026-12-03',
            packageId: 'com.google.android.youtube',
            source: 'youtube',
            domain: 'youtube_shorts',
            category: 'entertainment',
            contentType: 'shorts',
            startTs: baseMs + 40 * 60000,
            endTs: baseMs + 55 * 60000,
            confidence: 0.92,
          ),
          StoredContentSession(
            rowId: 103,
            date: '2026-12-03',
            packageId: 'com.google.android.youtube',
            source: 'youtube',
            domain: 'creator_unknown',
            category: 'utility',
            contentType: 'video',
            startTs: baseMs + 55 * 60000,
            endTs: baseMs + 60 * 60000,
            confidence: 0.54,
          ),
          StoredContentSession(
            rowId: 104,
            date: '2026-12-03',
            packageId: 'com.android.chrome',
            source: 'browser',
            domain: 'github.com',
            category: 'deep_work',
            contentType: 'coding',
            startTs: baseMs + 10 * 60000,
            endTs: baseMs + 40 * 60000,
            confidence: 0.95,
          ),
        ],
        focusMinutes: const {'deep_work': 25},
        excludedFromBudgetPackages: const {'com.whatsapp'},
        contentDetectionEnabled: true,
      );

      // Reconciliation invariant check:
      final nonExcludedScreen = agg.appGroups
          .where((g) => !g.isExcludedFromBudget)
          .fold<int>(0, (s, g) => s + g.totalMinutes);
      final budgetWithoutFocus =
          agg.totalBudgetSpentMinutes - agg.focusAddedMinutes;
      final expectedNonExcluded = nonExcludedScreen - agg.overlapDeductedMinutes;
      expect((budgetWithoutFocus - expectedNonExcluded).abs(), lessThanOrEqualTo(1));

      // Analytics stay honest: WhatsApp remains in appGroups (25m) even when excluded from budget!
      final whatsappGroup =
          agg.appGroups.firstWhere((g) => g.packageId == 'com.whatsapp');
      expect(whatsappGroup.isExcludedFromBudget, isTrue);
      expect(whatsappGroup.totalMinutes, 25);
      expect(agg.categoryMinutesForBudget['social'] ?? 0, 0);

      // YouTube is grouped and expandable with 3 distinct sub-rows
      final ytGroup = agg.appGroups
          .firstWhere((g) => g.packageId == 'com.google.android.youtube');
      expect(ytGroup.isExpandable, isTrue);
      expect(ytGroup.subEntries.length, 3);
      expect(
        ytGroup.subEntries.where((e) => e.isLowConfidence).length,
        1,
      );

      // Focus added accurately to deep_work
      expect(agg.focusAddedMinutes, 25);
      expect(
        agg.categoryMinutesForBudget['deep_work'],
        greaterThanOrEqualTo(60), // 40 obsidian + 30 chrome(github) - overlap + 25 focus
      );

      // Disabling contentDetection ignores content_sessions and uses app base category
      final disabledAgg = UsageAggregationService.aggregateDay(
        dateStr: '2026-12-03',
        appsByPackage: {
          'com.google.android.youtube': AppMetadataInput(
            packageId: 'com.google.android.youtube',
            appName: 'YouTube',
            totalMinutes: 30,
            defaultCategory: 'entertainment',
            categorySource: 'curated',
            categoryConfidence: 0.9,
            lastUsedAt: DateTime(2026, 12, 3, 18, 0),
          ),
        },
        contentSessions: [
          StoredContentSession(
            date: '2026-12-03',
            packageId: 'com.google.android.youtube',
            source: 'youtube',
            domain: 'mit_ocw',
            category: 'learning',
            contentType: 'lecture',
            startTs: baseMs,
            endTs: baseMs + 30 * 60000,
            confidence: 0.9,
          ),
        ],
        contentDetectionEnabled: false,
      );
      expect(disabledAgg.categoryMinutesForBudget['entertainment'], 30);
      expect(disabledAgg.categoryMinutesForBudget['learning'] ?? 0, 0);
    });

    test('mergeLogsByPackage & computeContentBreakdown aggregate domains and 7d window accurately',
        () {
      final merged = UsageAggregationService.mergeLogsByPackage([
        UsageLog(
          id: '1',
          packageId: 'md.obsidian',
          startTime: DateTime(2026, 12, 3, 9, 0),
          endTime: DateTime(2026, 12, 3, 9, 20),
          durationMinutes: 20,
          lastTimeUsed: DateTime(2026, 12, 3, 9, 20),
        ),
        UsageLog(
          id: '2',
          packageId: 'md.obsidian',
          startTime: DateTime(2026, 12, 3, 11, 0),
          endTime: DateTime(2026, 12, 3, 11, 15),
          durationMinutes: 15,
          lastTimeUsed: DateTime(2026, 12, 3, 11, 15),
        ),
      ]);
      expect(merged['md.obsidian']?.durationMinutes, 35);
      expect(
        merged['md.obsidian']?.lastTimeUsed,
        DateTime(2026, 12, 3, 11, 15),
      );

      final summary = UsageAggregationService.computeContentBreakdown(
        todayDate: '2026-12-03',
        weekSessions: const [
          StoredContentSession(
            date: '2026-12-03',
            packageId: 'com.google.android.youtube',
            source: 'youtube',
            domain: 'mit_ocw',
            category: 'learning',
            contentType: 'lecture',
            startTs: 0,
            endTs: 1800000, // 30m
            confidence: 0.9,
          ),
          StoredContentSession(
            date: '2026-12-01',
            packageId: 'com.google.android.youtube',
            source: 'youtube',
            domain: 'youtube_shorts',
            category: 'entertainment',
            contentType: 'shorts',
            startTs: 0,
            endTs: 1200000, // 20m
            confidence: 0.92,
          ),
          StoredContentSession(
            date: '2026-12-03',
            packageId: 'com.android.chrome',
            source: 'browser',
            domain: 'github.com',
            category: 'deep_work',
            contentType: 'coding',
            startTs: 0,
            endTs: 900000, // 15m
            confidence: 0.95,
          ),
        ],
      );
      expect(summary.youtubeTodayByCategory['learning'], 30);
      expect(summary.youtube7dByCategory['learning'], 30);
      expect(summary.youtube7dByCategory['entertainment'], 20);
      expect(summary.browserTodayByCategory['deep_work'], 15);
      expect(summary.topDomainsByCategory['deep_work']?.first.domain, 'github.com');
    });

    testWidgets(
        'Statement expandable content-split group shows Low confidence tag & dual-scope Not right? Change sheet',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final db = _RecordingDb();
      final bridge = _RecordingBridge();
      final iconService = AppIconService(
        fetcher: (_, {int sizePx = 96}) async => const {},
      );
      iconService.seedForTest('com.google.android.youtube', null);

      const baseMs = 1764750000000;
      final agg = UsageAggregationService.aggregateDay(
        dateStr: '2026-12-03',
        appsByPackage: {
          'com.google.android.youtube': AppMetadataInput(
            packageId: 'com.google.android.youtube',
            appName: 'YouTube',
            totalMinutes: 45,
            defaultCategory: 'entertainment',
            categorySource: 'curated',
            categoryConfidence: 0.9,
            lastUsedAt: DateTime(2026, 12, 3, 18, 0),
          ),
        },
        contentSessions: const [
          StoredContentSession(
            rowId: 501,
            date: '2026-12-03',
            packageId: 'com.google.android.youtube',
            source: 'youtube',
            domain: 'khan_academy',
            category: 'learning',
            contentType: 'lecture',
            startTs: baseMs,
            endTs: baseMs + 30 * 60000,
            confidence: 0.91,
          ),
          StoredContentSession(
            rowId: 502,
            date: '2026-12-03',
            packageId: 'com.google.android.youtube',
            source: 'youtube',
            domain: 'ambiguous_clip',
            category: 'entertainment',
            contentType: 'video',
            startTs: baseMs + 30 * 60000,
            endTs: baseMs + 45 * 60000,
            confidence: 0.58,
          ),
        ],
      );

      await tester.binding.setSurfaceSize(const Size(390, 820));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            localDbServiceProvider.overrideWithValue(db),
            accessibilityBridgeServiceProvider.overrideWithValue(bridge),
            usageTrackingServiceProvider.overrideWithValue(_StubTracker()),
            appIconServiceProvider.overrideWithValue(iconService),
            todayAggregatedUsageProvider.overrideWith((_) async => agg),
            todayAppGroupsProvider.overrideWith((_) async => agg.appGroups),
            todayEntriesProvider.overrideWith((_) async => agg.flatEntries),
            yesterdayEntriesProvider.overrideWith((_) async => const []),
            totalMinutesTodayProvider
                .overrideWith((_) async => agg.totalBudgetSpentMinutes),
            categoryMinutesTodayProvider
                .overrideWith((_) async => agg.categoryMinutesForBudget),
            contentInsightsProvider.overrideWith(
              (_) async => const ContentInsightsData(),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.lightTheme(),
            home: const StatementScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Parent YouTube row collapsed initially with 'Split' disclosure
      expect(find.text('YouTube'), findsOneWidget);
      expect(find.text('Split'), findsOneWidget);

      // Tap YouTube group -> reveals sub-rows & Low confidence pill
      await tester.tap(find.text('YouTube'));
      await tester.pumpAndSettle();
      expect(find.text('Low confidence'), findsOneWidget);
      expect(find.text('Not right? Change'), findsWidgets);

      // Tap 'Not right? Change' on low-confidence row (last item in list)
      await tester.tap(find.text('Not right? Change').last);
      await tester.pumpAndSettle();

      // Dual-scope SegmentedButton present; choose 'This session only' and assign 'Learning'
      expect(find.text('Always for domain/channel'), findsOneWidget);
      expect(find.text('This session only'), findsOneWidget);
      await tester.tap(find.text('This session only'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Learning').last);
      await tester.pumpAndSettle();

      // Verified: updated DB row in-place WITHOUT writing persistent rule (since This session only)
      expect(db.savedOverrides, isEmpty);
      expect(
        db.updatedSessionCategories.any((e) => e.$1 == 502 && e.$2 == 'learning'),
        isTrue,
      );

      // Repeat and choose persistent 'Always for domain/channel'
      await tester.tap(find.text('Not right? Change').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Always for domain/channel'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Deep Work').last);
      await tester.pumpAndSettle();
      expect(db.savedOverrides.isNotEmpty, isTrue);
      expect(db.savedOverrides.last.$2, 'deep_work');
      // Avoid unused import warning by touching categoriesProvider sanity check:
      expect(categoriesProvider, isNotNull);
    });
  });
}
