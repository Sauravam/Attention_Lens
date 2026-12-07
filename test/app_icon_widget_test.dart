import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:attention_lens/models/nudge_event.dart';
import 'package:attention_lens/models/usage_log.dart';
import 'package:attention_lens/providers/accessibility_provider.dart';
import 'package:attention_lens/providers/insights_provider.dart';
import 'package:attention_lens/providers/timer_provider.dart'
    show sharedPreferencesProvider;
import 'package:attention_lens/providers/usage_provider.dart';
import 'package:attention_lens/screens/insights/insights_screen.dart';
import 'package:attention_lens/screens/statement/statement_screen.dart';
import 'package:attention_lens/services/accessibility_bridge_service.dart';
import 'package:attention_lens/services/app_icon_service.dart';
import 'package:attention_lens/services/local_db_service.dart';
import 'package:attention_lens/services/usage_aggregation_service.dart';
import 'package:attention_lens/services/usage_tracking_service.dart';
import 'package:attention_lens/theme/app_theme.dart';
import 'package:attention_lens/widgets/app_icon.dart';
import 'package:attention_lens/widgets/transaction_tile.dart';

/// Minimal valid 1x1 transparent/colored RGBA PNG bytes for MemoryImage tests.
final Uint8List _kSamplePng1x1 = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

class _StubDb extends LocalDbService {
  @override
  Future<List<Map<String, dynamic>>> getContentSessionsForRange({
    required String startDate,
    required String endDate,
  }) async =>
      const [];

  @override
  Future<List<Map<String, dynamic>>> getAllDailyUsage({
    String? startDate,
  }) async =>
      const [];

  @override
  Future<List<NudgeEvent>> getRecentNudgeEvents({
    int limit = 50,
  }) async =>
      const [];

  @override
  Future<List<Map<String, dynamic>>> getLast30Days() async => const [];
}

class _StubTracker extends UsageTrackingService {
  @override
  Future<List<UsageLog>> fetchTodayUsage() async => const [];
}

class _StubBridge extends AccessibilityBridgeService {
  @override
  Stream<NativePermissionBundle> get permissionEventStream =>
      const Stream.empty();

  @override
  Future<bool> isEnabled() async => false;

  @override
  Future<NativePermissionBundle?> getPermissionBundle({
    bool forceRefresh = false,
  }) async =>
      const NativePermissionBundle(usageGranted: true);

  @override
  Future<List<NudgeEvent>> consumePendingPauseEvents() async => const [];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('v1.6 Part 1 — AppIconService LRU, batching & AppIcon widget', () {
    test('AppIconService evicts oldest LRU beyond 140 entries and batches visible window',
        () async {
      final batchSizes = <int>[];
      final service = AppIconService(
        fetcher: (requests, {int sizePx = 96}) async {
          batchSizes.add(requests.length);
          return {
            for (final r in requests) r.appKey: _kSamplePng1x1,
          };
        },
      );

      // Warm 20 distinct packages -> must coalesce into <= 2 batches (18 + 2), NOT 20 calls
      final twenty = [for (int i = 0; i < 20; i++) 'com.pkg.item$i'];
      service.warmVisiblePackages(twenty, sizePx: 84);
      await Future<void>.delayed(const Duration(milliseconds: 160));

      expect(batchSizes.length, 2);
      expect(batchSizes[0], AppIconService.maxBatchSize);
      expect(batchSizes[1], 2);
      expect(service.peekCached('com.pkg.item0'), isNotNull);
      expect(service.peekCached('com.pkg.item19'), isNotNull);

      // Re-warming already loaded packages triggers 0 extra fetches
      batchSizes.clear();
      service.warmVisiblePackages(twenty, sizePx: 84);
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(batchSizes, isEmpty);

      // Insert 135 more via seedForTest -> total attempted = 155 > maxEntries (140)
      for (int i = 20; i < 155; i++) {
        service.seedForTest('com.pkg.item$i', _kSamplePng1x1);
      }
      expect(service.maxEntries, AppIconService.defaultMaxEntries);

      // Oldest entry ('com.pkg.item0') evicted from LRU, newest ('com.pkg.item154') retained
      expect(service.peekCached('com.pkg.item0'), isNull);
      expect(service.peekCached('com.pkg.item154'), isNotNull);
      expect(
        service
            .stateNotifierForKey(packageId: 'com.pkg.item154')
            .value
            .status,
        AppIconLoadStatus.loaded,
      );
      service.dispose();
    });

    testWidgets(
        'AppIcon renders PNG image, ExcludeSemantics, content badge & letter fallback when missing',
        (tester) async {
      final service = AppIconService(
        fetcher: (_, {int sizePx = 96}) async => const {},
      );
      service.seedForTest('com.google.android.youtube', _kSamplePng1x1);
      service.seedForTest('com.uninstalled.legacy', null);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme(),
          home: Scaffold(
            body: Column(
              children: [
                AppIcon(
                  packageId: 'com.google.android.youtube',
                  appLabel: 'YouTube',
                  categoryId: 'learning',
                  contentTypeBadge: 'lecture',
                  size: 42,
                  iconService: service,
                ),
                AppIcon(
                  packageId: 'com.uninstalled.legacy',
                  appLabel: 'Old Reader',
                  categoryId: 'entertainment',
                  size: 42,
                  iconService: service,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Loaded icon uses Image.memory with ExcludeSemantics + content badge
      final imgs = tester.widgetList<Image>(find.byType(Image)).toList();
      expect(imgs.length, 1);
      expect(imgs.first.gaplessPlayback, isTrue);
      expect(find.byKey(const ValueKey('app_icon_badge_lecture')), findsOneWidget);

      // Missing icon falls back to uppercase initial inside ExcludeSemantics
      expect(
        find.byKey(const ValueKey('app_icon_placeholder_com.uninstalled.legacy')),
        findsOneWidget,
      );
      expect(find.text('O'), findsOneWidget);
      expect(find.byType(ExcludeSemantics), findsWidgets);
    });

    testWidgets(
        'Statement row & Insights Top Apps render AppIcon cleanly across light/dark and 1.5x text scale + match goldens',
        (tester) async {
      final service = AppIconService(
        fetcher: (_, {int sizePx = 96}) async => const {},
      );
      service.seedForTest('com.google.android.youtube', _kSamplePng1x1);
      service.seedForTest('com.android.chrome', _kSamplePng1x1);
      service.seedForTest('com.missing.app', null);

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
            lastUsedAt: DateTime(2026, 12, 3, 14, 0),
          ),
          'com.android.chrome': AppMetadataInput(
            packageId: 'com.android.chrome',
            appName: 'Chrome',
            totalMinutes: 30,
            defaultCategory: 'utility',
            categorySource: 'curated',
            categoryConfidence: 0.9,
            lastUsedAt: DateTime(2026, 12, 3, 13, 0),
          ),
          'com.missing.app': AppMetadataInput(
            packageId: 'com.missing.app',
            appName: 'Removed Study App',
            totalMinutes: 15,
            defaultCategory: 'learning',
            categorySource: 'manual',
            categoryConfidence: 1.0,
            lastUsedAt: DateTime(2026, 12, 3, 11, 0),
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
            startTs: 1000,
            endTs: 1801000,
            confidence: 0.88,
          ),
          StoredContentSession(
            date: '2026-12-03',
            packageId: 'com.google.android.youtube',
            source: 'youtube',
            domain: 'youtube_shorts',
            category: 'entertainment',
            contentType: 'shorts',
            startTs: 2000000,
            endTs: 2900000,
            confidence: 0.92,
          ),
        ],
      );

      for (final scale in [1.0, 1.5]) {
        for (final brightness in [Brightness.light, Brightness.dark]) {
          SharedPreferences.setMockInitialValues({});
          final prefs = await SharedPreferences.getInstance();

          await tester.binding.setSurfaceSize(const Size(380, 760));
          addTearDown(() => tester.binding.setSurfaceSize(null));

          await tester.pumpWidget(
            ProviderScope(
              key: ValueKey('stmt_${scale}_$brightness'),
              overrides: [
                sharedPreferencesProvider.overrideWithValue(prefs),
                accessibilityBridgeServiceProvider
                    .overrideWithValue(_StubBridge()),
                appIconServiceProvider.overrideWithValue(service),
                localDbServiceProvider.overrideWithValue(_StubDb()),
                usageTrackingServiceProvider.overrideWithValue(_StubTracker()),
                todayAggregatedUsageProvider.overrideWith((_) async => agg),
                todayAppGroupsProvider.overrideWith((_) async => agg.appGroups),
                todayEntriesProvider.overrideWith((_) async => agg.flatEntries),
                yesterdayEntriesProvider.overrideWith((_) async => const []),
                totalMinutesTodayProvider
                    .overrideWith((_) async => agg.totalBudgetSpentMinutes),
                categoryMinutesTodayProvider
                    .overrideWith((_) async => agg.categoryMinutesForBudget),
              ],
              child: MaterialApp(
                debugShowCheckedModeBanner: false,
                theme: brightness == Brightness.light
                    ? AppTheme.lightTheme()
                    : AppTheme.darkTheme(),
                home: MediaQuery(
                  data: MediaQueryData(
                    size: const Size(380, 760),
                    textScaler: TextScaler.linear(scale),
                  ),
                  child: const StatementScreen(),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);

          if (scale == 1.0 && brightness == Brightness.light) {
            await expectLater(
              find.byType(StatementScreen),
              matchesGoldenFile('goldens/statement_icon_row_light.png'),
            );
          }

          await tester.scrollUntilVisible(
            find.text('Chrome'),
            200,
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(find.byType(AppIcon), findsAtLeast(2));

          await tester.pumpWidget(
            ProviderScope(
              key: ValueKey('ins_${scale}_$brightness'),
              overrides: [
                sharedPreferencesProvider.overrideWithValue(prefs),
                accessibilityBridgeServiceProvider
                    .overrideWithValue(_StubBridge()),
                appIconServiceProvider.overrideWithValue(service),
                localDbServiceProvider.overrideWithValue(_StubDb()),
                usageTrackingServiceProvider.overrideWithValue(_StubTracker()),
                todayAggregatedUsageProvider.overrideWith((_) async => agg),
                weeklyDailyTotalsProvider.overrideWith(
                  (_) async => const [40, 50, 60, 70, 80, 90, 90],
                ),
                weeklyCategoryTotalsProvider.overrideWith(
                  (_) async => const {'learning': 120, 'entertainment': 60},
                ),
                contentInsightsProvider.overrideWith(
                  (_) async => ContentInsightsData(
                    breakdown: const ContentBreakdownSummary(
                      youtubeTodayByCategory: {
                        'learning': 30,
                        'entertainment': 15,
                      },
                      youtube7dByCategory: {
                        'learning': 90,
                        'entertainment': 45,
                      },
                      browserTodayByCategory: {'deep_work': 20},
                      browser7dByCategory: {'deep_work': 60},
                      topDomainsByCategory: {
                        'learning': [(domain: 'mit_ocw', minutes: 90)],
                      },
                    ),
                    topApps: agg.appGroups,
                  ),
                ),
              ],
              child: MaterialApp(
                debugShowCheckedModeBanner: false,
                theme: brightness == Brightness.light
                    ? AppTheme.lightTheme()
                    : AppTheme.darkTheme(),
                home: MediaQuery(
                  data: MediaQueryData(
                    size: const Size(380, 760),
                    textScaler: TextScaler.linear(scale),
                  ),
                  child: const InsightsScreen(),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tester.scrollUntilVisible(
            find.text('TOP APPS THIS WEEK'),
            300,
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(find.byType(AppIcon), findsAtLeast(2));

          if (scale == 1.0 && brightness == Brightness.dark) {
            await expectLater(
              find.byType(InsightsScreen),
              matchesGoldenFile('goldens/insights_top_apps_dark.png'),
            );
          }
        }
      }
    });

    testWidgets('TransactionTile uses ExcludeSemantics fallback icon cleanly',
        (tester) async {
      final service = AppIconService(
        fetcher: (_, {int sizePx = 96}) async => const {},
      );
      service.seedForTest('com.example.fallback', null);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme(),
          home: Scaffold(
            body: TransactionTile(
              icon: Icons.apps_rounded,
              iconColor: Colors.blue,
              packageId: 'com.example.fallback',
              categoryId: 'utility',
              iconService: service,
              appName: 'Fallback App',
              walletLabel: 'Utility Wallet',
              amount: '12m',
              isPositive: false,
              timestamp: '2:15 PM',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Fallback App'), findsOneWidget);
      expect(find.text('F'), findsOneWidget);
    });
  });
}
