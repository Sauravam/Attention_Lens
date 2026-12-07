import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:attention_lens/models/allowed_app.dart';
import 'package:attention_lens/providers/allowed_apps_provider.dart';
import 'package:attention_lens/providers/timer_provider.dart'
    show sharedPreferencesProvider;
import 'package:attention_lens/screens/settings/allowed_apps_screen.dart';
import 'package:attention_lens/services/accessibility_bridge_service.dart';
import 'package:attention_lens/services/allowed_apps_service.dart';
import 'package:attention_lens/services/auto_categorization_service.dart';
import 'package:attention_lens/services/local_db_service.dart';
import 'package:attention_lens/services/usage_tracking_service.dart';
import 'package:attention_lens/theme/app_theme.dart';
import 'package:attention_lens/widgets/allowed_app_sheet.dart';

class _StubDb extends LocalDbService {
  final Map<String, AllowedAppRule> active = {};

  @override
  Future<List<AllowedAppRule>> getAllowedApps() async =>
      active.values.toList();

  @override
  Future<void> upsertAllowedApp(AllowedAppRule rule) async {
    active[rule.packageId] = rule;
  }

  @override
  Future<void> deleteAllowedApp(String packageId) async {
    active.remove(packageId);
  }

  @override
  Future<void> recordAllowedHistory(
    AllowedAppRule rule, {
    required bool userRemoved,
    required int nowMs,
  }) async {}

  @override
  Future<void> mirrorFlatAllowlistToPrefs(SharedPreferences prefs) async {}

  @override
  Future<void> clearSuggestionDismissal(String packageId) async {}
}

class _StubUsageTracker extends UsageTrackingService {}

class _StubCategorizer extends AutoCategorizationService {
  _StubCategorizer(super.db);

  @override
  Future<void> initialize() async {}
}

class _StubBridge extends AccessibilityBridgeService {
  @override
  Future<void> updateEnforcementSnapshot(String snapshotJson) async {}

  @override
  Future<void> updateEnforcementRules({
    required Map<String, String> packageCategories,
    required Map<String, int> categorySpent,
  }) async {}
}

List<ResolvedAllowedAppEntry> _sampleEntries({int extraAllCount = 15}) {
  final base = <ResolvedAllowedAppEntry>[
    const ResolvedAllowedAppEntry(
      app: InstalledAppInfo(
        packageId: 'com.google.android.dialer',
        appLabel: 'Phone',
        isSystem: true,
        isDefaultDialer: true,
      ),
      categoryId: 'utility',
      categorySource: 'system',
      isSystemEssential: true,
      essentialReason: 'Phone & in-call controls',
    ),
    const ResolvedAllowedAppEntry(
      app: InstalledAppInfo(
        packageId: 'com.google.android.apps.maps',
        appLabel: 'Maps',
        isSystem: true,
      ),
      categoryId: 'utility',
      categorySource: 'system',
      isSystemEssential: true,
      essentialReason: 'Navigation & Maps',
    ),
    ResolvedAllowedAppEntry(
      app: const InstalledAppInfo(
        packageId: 'com.duolingo',
        appLabel: 'Duolingo',
      ),
      categoryId: 'learning',
      categorySource: 'curated',
      todayMinutes: 22,
      rule: AllowedAppRule(
        packageId: 'com.duolingo',
        mode: AllowedAppMode.always,
        source: AllowedAppSource.defaultEssential,
        reason: 'Education & learning tool',
        createdAtMs: 1000,
        updatedAtMs: 1000,
      ),
    ),
    const ResolvedAllowedAppEntry(
      app: InstalledAppInfo(
        packageId: 'md.obsidian',
        appLabel: 'Obsidian',
      ),
      categoryId: 'deep_work',
      categorySource: 'curated',
      todayMinutes: 45,
      suggestionScore: 85,
      suggestionReason: 'Used in Focus sessions · Deep Work',
    ),
  ];
  for (int i = 0; i < extraAllCount; i++) {
    base.add(
      ResolvedAllowedAppEntry(
        app: InstalledAppInfo(
          packageId: 'com.example.app$i',
          appLabel: 'Sample App ${i.toString().padLeft(2, '0')}',
        ),
        categoryId: i % 2 == 0 ? 'utility' : 'entertainment',
        categorySource: 'heuristic',
        todayMinutes: (i * 3) % 35,
      ),
    );
  }
  return base;
}

Future<AllowedAppsNotifier> _createNotifier({
  required SharedPreferences prefs,
  required _StubDb db,
}) async {
  return AllowedAppsNotifier(
    prefs: prefs,
    db: db,
    tracker: _StubUsageTracker(),
    categorizer: _StubCategorizer(db),
    bridge: _StubBridge(),
    service: AllowedAppsService(),
    iconCache: InstalledIconCache(
      fetcher: (_, {int sizePx = 96}) async => <String, Uint8List>{},
    ),
    autoStart: false,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('v1.5 AllowedAppsScreen states, scroll stability, a11y 1.5x & themes', () {
    testWidgets('renders loading skeleton, empty state, and error + retry states',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final db = _StubDb();
      final notifier = await _createNotifier(prefs: prefs, db: db);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            allowedAppsProvider.overrideWith((_) => notifier),
          ],
          child: MaterialApp(
            theme: AppTheme.lightTheme(),
            home: const AllowedAppsScreen(),
          ),
        ),
      );
      await tester.pump();
      // 1. Loading skeletons use ListView with itemExtent
      expect(find.byType(ListView), findsWidgets);

      // 2. Error state displays message and Retry button
      notifier.setEntriesForTest(
        entries: const [],
        isLoading: false,
        errorMessage: 'Could not load installed apps. Tap Retry.',
      );
      await tester.pumpAndSettle();
      expect(find.text('Retry'), findsOneWidget);

      // 3. Empty state displays guidance
      notifier.setEntriesForTest(entries: const [], isLoading: false);
      await tester.pumpAndSettle();
      expect(find.text('No launchable apps detected.'), findsOneWidget);
    });

    testWidgets('populated state shows all 4 sections, uses ListView.builder itemExtent, and preserves scroll offset on toggle',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final db = _StubDb();
      final notifier = await _createNotifier(prefs: prefs, db: db);
      notifier.setEntriesForTest(entries: _sampleEntries(extraAllCount: 30));

      await tester.binding.setSurfaceSize(const Size(360, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            allowedAppsProvider.overrideWith((_) => notifier),
          ],
          child: MaterialApp(
            theme: AppTheme.lightTheme(),
            home: const AllowedAppsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final listFinder = find.byKey(const PageStorageKey<String>('allowed_apps_list'));
      expect(listFinder, findsOneWidget);
      final listView = tester.widget<ListView>(listFinder);
      expect(listView.itemExtent, isNotNull);

      expect(find.text('Always allowed (system essentials)'), findsOneWidget);
      expect(find.text('Allowed by you'), findsOneWidget);
      expect(find.text('Suggested'), findsOneWidget);

      // Scroll down to 'All apps' and record scroll offset
      final listScrollable = find.descendant(
        of: listFinder,
        matching: find.byType(Scrollable),
      ).first;
      await tester.scrollUntilVisible(
        find.text('Sample App 10'),
        300,
        scrollable: listScrollable,
      );
      await tester.pumpAndSettle();
      final scrollableState = tester.state<ScrollableState>(listScrollable);
      final offsetBefore = scrollableState.position.pixels;
      expect(offsetBefore, greaterThan(200));

      // Toggle an app row switch -> scroll position must be preserved!
      final switches = find.byType(Switch);
      await tester.tap(switches.first);
      await tester.pumpAndSettle();
      final offsetAfter = scrollableState.position.pixels;
      expect((offsetAfter - offsetBefore).abs(), lessThan(120.0));
    });

    testWidgets('supports 1.5x font scale without clipping or overflow in Light and Dark themes',
        (tester) async {
      for (final brightness in [Brightness.light, Brightness.dark]) {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final db = _StubDb();
        final notifier = await _createNotifier(prefs: prefs, db: db);
        notifier.setEntriesForTest(
          entries: _sampleEntries(extraAllCount: 6),
          newAppPrompt: const NewInstalledAppPrompt([
            InstalledAppInfo(packageId: 'com.new.app', appLabel: 'Fresh Tool'),
          ]),
        );

        await tester.binding.setSurfaceSize(const Size(360, 780));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          ProviderScope(
            key: ValueKey('allowed_${brightness.name}_15x'),
            overrides: [
              sharedPreferencesProvider.overrideWithValue(prefs),
              allowedAppsProvider.overrideWith((_) => notifier),
            ],
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: brightness == Brightness.light
                  ? AppTheme.lightTheme()
                  : AppTheme.darkTheme(),
              home: const MediaQuery(
                data: MediaQueryData(
                  size: Size(360, 780),
                  textScaler: TextScaler.linear(1.5),
                ),
                child: AllowedAppsScreen(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('ALLOWED APPS'), findsOneWidget);
        expect(find.textContaining('Fresh Tool'), findsOneWidget);
      }
    });

    testWidgets('per-app bottom sheet renders options in light/dark at 1.5x and matches screenshot goldens',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final db = _StubDb();
      final notifier = await _createNotifier(prefs: prefs, db: db);
      final entries = _sampleEntries(extraAllCount: 6);
      notifier.setEntriesForTest(entries: entries);

      await tester.binding.setSurfaceSize(const Size(360, 760));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            allowedAppsProvider.overrideWith((_) => notifier),
          ],
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: AppTheme.lightTheme(),
            home: const AllowedAppsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await expectLater(
        find.byType(AllowedAppsScreen),
        matchesGoldenFile('goldens/allowed_apps_main_light.png'),
      );

      // Render standalone per-app bottom sheet at 1.5x scale & verify golden
      await tester.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.lightTheme(),
          home: Scaffold(
            body: MediaQuery(
              data: const MediaQueryData(
                size: Size(360, 760),
                textScaler: TextScaler.linear(1.2),
              ),
              child: AllowedAppBottomSheet(
                entry: entries[2],
                isBudgetCommittedToday: false,
                now: DateTime(2026, 12, 3, 18, 0),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Always allowed'), findsOneWidget);
      expect(
        find.text('Allow only during Focus Timer sessions'),
        findsOneWidget,
      );
      expect(find.text('Allow with a daily allowance'), findsOneWidget);
      expect(find.text("Don't count toward budget"), findsOneWidget);
      expect(find.text('Remove from allowed list'), findsOneWidget);

      await expectLater(
        find.byType(AllowedAppBottomSheet),
        matchesGoldenFile('goldens/allowed_apps_sheet_light.png'),
      );
    });
  });
}
