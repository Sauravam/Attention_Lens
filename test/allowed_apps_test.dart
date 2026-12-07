import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:attention_lens/models/allowed_app.dart';
import 'package:attention_lens/services/accessibility_bridge_service.dart';
import 'package:attention_lens/services/allowed_apps_policy.dart';
import 'package:attention_lens/services/allowed_apps_service.dart';
import 'package:attention_lens/services/auto_categorization_service.dart';
import 'package:attention_lens/services/budget_rules_service.dart';
import 'package:attention_lens/services/local_db_service.dart';
import 'package:attention_lens/services/usage_tracking_service.dart';
import 'package:attention_lens/providers/allowed_apps_provider.dart';

class _InMemoryAllowedDb extends LocalDbService {
  final Map<String, AllowedAppRule> active = {};
  final Map<String, ({AllowedAppRule rule, bool userRemoved, int removedAtMs})>
      history = {};
  final Map<String, int> dismissals = {};
  final Map<String, String> corrections = {};

  @override
  Future<int> migrateLegacyAllowlistIfNeeded(SharedPreferences prefs) async {
    if (prefs.getBool('allowed_legacy_migrated_v6') == true) return 0;
    final rawObj = prefs.get('enforcement_exempt_packages_v1');
    final items = <String>[];
    if (rawObj is String && rawObj.isNotEmpty) {
      final decoded = jsonDecode(rawObj);
      if (decoded is List) {
        items.addAll(decoded.map((e) => e.toString()));
      }
    } else if (rawObj is List) {
      items.addAll(rawObj.map((e) => e.toString()));
    }
    int count = 0;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    for (final raw in items) {
      final pkg = raw.trim();
      if (pkg.isEmpty || active.containsKey(pkg)) continue;
      active[pkg] = AllowedAppRule(
        packageId: pkg,
        mode: AllowedAppMode.always,
        source: AllowedAppSource.user,
        reason: 'Migrated from allowlist',
        createdAtMs: nowMs,
        updatedAtMs: nowMs,
      );
      count++;
    }
    await prefs.setBool('allowed_legacy_migrated_v6', true);
    return count;
  }

  @override
  Future<List<AllowedAppRule>> getAllowedApps() async =>
      active.values.toList();

  @override
  Future<void> upsertAllowedApp(AllowedAppRule rule) async {
    active[rule.packageId] = rule;
  }

  @override
  Future<void> upsertAllowedAppsBatch(List<AllowedAppRule> rules) async {
    for (final r in rules) {
      active[r.packageId] = r;
    }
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
  }) async {
    history[rule.packageId] =
        (rule: rule, userRemoved: userRemoved, removedAtMs: nowMs);
  }

  @override
  Future<List<({AllowedAppRule rule, bool userRemoved, int removedAtMs})>>
      getRestorableHistoryWithinDays(
    Iterable<String> packageIds, {
    required int nowMs,
    int maxAgeDays = 30,
  }) async {
    final cutoff = nowMs - maxAgeDays * Duration.millisecondsPerDay;
    return [
      for (final id in packageIds)
        if (history[id] != null && history[id]!.removedAtMs >= cutoff)
          history[id]!,
    ];
  }

  @override
  Future<void> deleteAllowedHistoryPackages(List<String> packageIds) async {
    for (final id in packageIds) {
      history.remove(id);
    }
  }

  @override
  Future<void> dismissAllowedSuggestion(String packageId, int nowMs) async {
    dismissals[packageId] = nowMs;
  }

  @override
  Future<Map<String, int>> getDismissedSuggestionsWithinDays({
    required int nowMs,
    int maxAgeDays = 30,
  }) async {
    final cutoff = nowMs - maxAgeDays * Duration.millisecondsPerDay;
    return {
      for (final e in dismissals.entries)
        if (e.value >= cutoff) e.key: e.value,
    };
  }

  @override
  Future<void> clearSuggestionDismissal(String packageId) async {
    dismissals.remove(packageId);
  }

  @override
  Future<void> mirrorFlatAllowlistToPrefs(SharedPreferences prefs) async {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final list = active.values
        .where((r) =>
            r.isActiveAt(nowMs) &&
            r.mode == AllowedAppMode.always &&
            !r.focusOnly)
        .map((r) => r.packageId)
        .toList()
      ..sort();
    await prefs.setString('enforcement_exempt_packages_v1', jsonEncode(list));
  }

  @override
  Future<void> saveCorrection(String packageId, String category) async {
    corrections[packageId] = category;
  }

  @override
  Future<Map<String, String>> getCorrections() async => corrections;

  @override
  Future<List<Map<String, dynamic>>> getDailyAppUsage({
    String? startDate,
    String? endDate,
  }) async =>
      const [];

  @override
  Future<List<Map<String, dynamic>>> getAllFocusSessions({
    String? startDate,
  }) async =>
      const [];

  @override
  Future<List<Map<String, dynamic>>> getAllNudgeEvents({
    String? startDate,
  }) async =>
      const [];
}

class _FakeUsageTracker extends UsageTrackingService {}

class _FakeCategorizer extends AutoCategorizationService {
  _FakeCategorizer(super.db);

  @override
  Future<void> initialize() async {}
}

class _FakeBridge extends AccessibilityBridgeService {
  @override
  Future<void> updateEnforcementSnapshot(String snapshotJson) async {}

  @override
  Future<void> updateEnforcementRules({
    required Map<String, String> packageCategories,
    required Map<String, int> categorySpent,
  }) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AllowedDefaultsCatalog assetCatalog;

  setUpAll(() {
    final raw = File('assets/allowed_defaults.json').readAsStringSync();
    assetCatalog = AllowedDefaultsCatalog.fromJsonString(raw);
  });

  group('v1.5 Defaults resolution, system roles & migration', () {
    test('defaults apply only to installed apps and respect user removals & version bumps',
        () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final db = _InMemoryAllowedDb();
      final service = AllowedAppsService(catalog: assetCatalog);

      final installed = [
        const InstalledAppInfo(
          packageId: 'com.google.android.apps.maps',
          appLabel: 'Maps',
          isSystem: true,
        ),
        const InstalledAppInfo(
          packageId: 'com.duolingo',
          appLabel: 'Duolingo',
        ),
        const InstalledAppInfo(
          packageId: 'com.phonepe.app',
          appLabel: 'PhonePe',
        ),
        const InstalledAppInfo(
          packageId: 'com.android.chrome',
          appLabel: 'Chrome',
          isSystem: true,
          isDefaultBrowser: true,
        ),
        const InstalledAppInfo(
          packageId: 'com.oem.customdialer',
          appLabel: 'OEM Phone',
          isSystem: true,
          isDefaultDialer: true,
        ),
      ];
      const roles = OsRoleHoldersInfo(
        dialerPackages: {'com.oem.customdialer'},
        browserPackages: {'com.android.chrome'},
      );

      final res1 = await service.reconcileWithInstalledApps(
        db: db,
        prefs: prefs,
        installedApps: installed,
        roles: roles,
        now: DateTime(2026, 12, 3, 10, 0),
      );

      // Maps, PhonePe, OEM Dialer => locked system essentials
      // Duolingo => installed default
      // Uninstalled defaults (e.g. Coursera / Outlook) NOT added
      // Chrome (browser role) NOT locked as system essential
      expect(db.active.containsKey('org.coursera.android'), isFalse);
      expect(db.active.containsKey('com.android.chrome'), isFalse);
      expect(db.active['com.google.android.apps.maps']?.source, AllowedAppSource.system);
      expect(db.active['com.phonepe.app']?.source, AllowedAppSource.system);
      expect(db.active['com.oem.customdialer']?.source, AllowedAppSource.system);
      expect(db.active['com.duolingo']?.source, AllowedAppSource.defaultEssential);
      expect(db.active['com.duolingo']?.reason, 'Education & learning tool');
      expect(res1.rules.length, 4);

      // User explicitly removes Duolingo
      await service.removeAllowedApp(
        db: db,
        prefs: prefs,
        existingRule: db.active['com.duolingo']!,
        now: DateTime(2026, 12, 3, 10, 5),
      );
      expect(db.active.containsKey('com.duolingo'), isFalse);

      // Simulate defaults version bump (v1 -> v2) adding com.notion / new default
      final v2Catalog = AllowedDefaultsCatalog.fromJsonString(jsonEncode({
        'version': 2,
        'system_essentials': jsonDecode(
          File('assets/allowed_defaults.json').readAsStringSync(),
        )['system_essentials'],
        'defaults': [
          {
            'need': 'education',
            'reason': 'Education & learning tool v2',
            'packages': ['com.duolingo', 'com.new.tool'],
            'patterns': [],
          },
        ],
        'preset_communication_packages': [],
      }));
      final serviceV2 = AllowedAppsService(catalog: v2Catalog);

      await serviceV2.reconcileWithInstalledApps(
        db: db,
        prefs: prefs,
        installedApps: [
          ...installed,
          const InstalledAppInfo(packageId: 'com.new.tool', appLabel: 'New Tool'),
        ],
        roles: roles,
        now: DateTime(2026, 12, 3, 11, 0),
      );

      // Removed Duolingo stays removed; new installed default gets added!
      expect(db.active.containsKey('com.duolingo'), isFalse);
      expect(db.active['com.new.tool']?.source, AllowedAppSource.defaultEssential);
      expect(prefs.getInt(AllowedAppsPolicy.kAllowedDefaultsVersion), 2);
    });

    test('migrates legacy enforcement_exempt_packages_v1 JSON safely without dropping',
        () async {
      SharedPreferences.setMockInitialValues({
        'enforcement_exempt_packages_v1': jsonEncode([
          'com.slack',
          'com.custom.app',
        ]),
      });
      final prefs = await SharedPreferences.getInstance();
      final db = _InMemoryAllowedDb();
      final service = AllowedAppsService(catalog: assetCatalog);

      await service.reconcileWithInstalledApps(
        db: db,
        prefs: prefs,
        installedApps: const [
          InstalledAppInfo(packageId: 'com.slack', appLabel: 'Slack'),
          InstalledAppInfo(packageId: 'com.custom.app', appLabel: 'Custom'),
        ],
        roles: const OsRoleHoldersInfo(),
        now: DateTime(2026, 12, 3, 10, 0),
      );

      expect(db.active['com.slack']?.source, AllowedAppSource.user);
      expect(db.active['com.custom.app']?.reason, 'Migrated from allowlist');

      // Re-running migration does not overwrite or duplicate
      await db.deleteAllowedApp('com.custom.app');
      final again = await db.migrateLegacyAllowlistIfNeeded(prefs);
      expect(again, 0);
      expect(db.active.containsKey('com.custom.app'), isFalse);
    });
  });

  group('v1.5 Anti-bypass cooldown, midnight rollover & uninstall/reinstall restore', () {
    test('enforced categories respect cooldown & committed midnight while utility & removals are immediate',
        () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final db = _InMemoryAllowedDb();
      final service = AllowedAppsService(catalog: assetCatalog);
      final now = DateTime(2026, 12, 3, 14, 20);
      final expectedMidnight = DateTime(2026, 12, 4, 0, 0);

      // 1. Utility, Learning, Deep Work take effect immediately (effective_from = 0)
      for (final cat in ['utility', 'learning', 'deep_work']) {
        final r = await service.allowApp(
          db: db,
          prefs: prefs,
          packageKey: 'com.test.$cat',
          categoryId: cat,
          now: now,
        );
        expect(r.effectiveFromMs, 0);
        expect(r.isActiveAt(now.millisecondsSinceEpoch), isTrue);
      }

      // 2. Social while unlocked -> 15 min cooldown
      final socialUnlocked = await service.allowApp(
        db: db,
        prefs: prefs,
        packageKey: 'com.instagram.android',
        categoryId: 'social',
        now: now,
      );
      expect(
        socialUnlocked.effectiveFromMs,
        now.add(AllowedAppsPolicy.kUnlockedAllowCooldown).millisecondsSinceEpoch,
      );
      expect(socialUnlocked.isActiveAt(now.millisecondsSinceEpoch), isFalse);
      expect(
        socialUnlocked.isActiveAt(
          now.add(const Duration(minutes: 15)).millisecondsSinceEpoch,
        ),
        isTrue,
      );

      // 3. Commit today's budget -> Social/Entertainment effective at next local midnight
      await BudgetRulesService.commitToday(
        prefs,
        allocations: BudgetRulesService.defaultAllocations,
        weekendMode: false,
        now: now,
      );
      final entLocked = await service.allowApp(
        db: db,
        prefs: prefs,
        packageKey: 'com.netflix.mediaclient',
        categoryId: 'entertainment',
        now: now,
      );
      expect(entLocked.effectiveFromMs, expectedMidnight.millisecondsSinceEpoch);
      expect(
        entLocked.isActiveAt(expectedMidnight.millisecondsSinceEpoch - 1),
        isFalse,
      );
      expect(
        entLocked.isActiveAt(expectedMidnight.millisecondsSinceEpoch),
        isTrue,
      );

      // 4. Removing an app always takes effect immediately
      await service.removeAllowedApp(
        db: db,
        prefs: prefs,
        existingRule: entLocked,
        now: now,
      );
      expect(db.active.containsKey('com.netflix.mediaclient'), isFalse);
    });

    test('uninstall removes rule and reinstall within 30 days restores prior mode/options',
        () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final db = _InMemoryAllowedDb();
      final service = AllowedAppsService(catalog: assetCatalog);
      final day1 = DateTime(2026, 11, 10, 12, 0);

      // Seed initial known list + focusOnly rule for Obsidian
      await service.reconcileWithInstalledApps(
        db: db,
        prefs: prefs,
        installedApps: const [
          InstalledAppInfo(packageId: 'md.obsidian', appLabel: 'Obsidian'),
        ],
        roles: const OsRoleHoldersInfo(),
        now: day1,
      );
      await service.allowApp(
        db: db,
        prefs: prefs,
        packageKey: 'md.obsidian',
        categoryId: 'deep_work',
        mode: AllowedAppMode.focusOnly,
        excludeFromBudget: true,
        now: day1,
      );

      // Day 2: User uninstalls Obsidian -> active list drops it, stashed in history
      final day2 = day1.add(const Duration(days: 1));
      await service.reconcileWithInstalledApps(
        db: db,
        prefs: prefs,
        installedApps: const [
          InstalledAppInfo(packageId: 'com.other.app', appLabel: 'Other'),
        ],
        roles: const OsRoleHoldersInfo(),
        now: day2,
      );
      expect(db.active.containsKey('md.obsidian'), isFalse);
      expect(db.history.containsKey('md.obsidian'), isTrue);

      // Day 20 (18 days later <= 30d): Obsidian reinstalled -> auto-restored with focusOnly + excludeFromBudget
      final day20 = day2.add(const Duration(days: 18));
      final restoredRes = await service.reconcileWithInstalledApps(
        db: db,
        prefs: prefs,
        installedApps: const [
          InstalledAppInfo(packageId: 'com.other.app', appLabel: 'Other'),
          InstalledAppInfo(packageId: 'md.obsidian', appLabel: 'Obsidian'),
        ],
        roles: const OsRoleHoldersInfo(),
        now: day20,
      );
      expect(restoredRes.restoredPackages, contains('md.obsidian'));
      expect(db.active['md.obsidian']?.mode, AllowedAppMode.focusOnly);
      expect(db.active['md.obsidian']?.excludeFromBudget, isTrue);

      // Batched new app prompt appears once and stops after dismiss
      final batchInstall = await service.reconcileWithInstalledApps(
        db: db,
        prefs: prefs,
        installedApps: const [
          InstalledAppInfo(packageId: 'com.other.app', appLabel: 'Other'),
          InstalledAppInfo(packageId: 'md.obsidian', appLabel: 'Obsidian'),
          InstalledAppInfo(packageId: 'com.new.one', appLabel: 'New One'),
          InstalledAppInfo(packageId: 'com.new.two', appLabel: 'New Two'),
        ],
        roles: const OsRoleHoldersInfo(),
        now: day20.add(const Duration(minutes: 5)),
      );
      expect(batchInstall.newAppPrompt.apps.length, 2);
      await service.markAppsPrompted(
        prefs,
        batchInstall.newAppPrompt.apps.map((e) => e.appKey),
      );
      final nextSync = await service.reconcileWithInstalledApps(
        db: db,
        prefs: prefs,
        installedApps: const [
          InstalledAppInfo(packageId: 'com.other.app', appLabel: 'Other'),
          InstalledAppInfo(packageId: 'md.obsidian', appLabel: 'Obsidian'),
          InstalledAppInfo(packageId: 'com.new.one', appLabel: 'New One'),
          InstalledAppInfo(packageId: 'com.new.two', appLabel: 'New Two'),
        ],
        roles: const OsRoleHoldersInfo(),
        now: day20.add(const Duration(minutes: 10)),
      );
      expect(nextSync.newAppPrompt.isEmpty, isTrue);
    });
  });

  group('v1.5 Search, filter, sort, preset diff, suggestions, bulk Undo & 500-app scale', () {
    test('accent/case search, filters, system toggle & sorting work cleanly', () {
      final now = DateTime(2026, 12, 3, 18, 0);
      final nowMs = now.millisecondsSinceEpoch;
      final entries = [
        ResolvedAllowedAppEntry(
          app: InstalledAppInfo(
            packageId: 'com.cafe.notes',
            appLabel: 'Café Notes',
            installTimeMs: nowMs - const Duration(days: 2).inMilliseconds,
            lastTimeUsedMs: nowMs - const Duration(hours: 1).inMilliseconds,
          ),
          categoryId: 'learning',
          categorySource: 'curated',
          todayMinutes: 45,
          rule: AllowedAppRule(
            packageId: 'com.cafe.notes',
            createdAtMs: nowMs,
            updatedAtMs: nowMs,
          ),
        ),
        ResolvedAllowedAppEntry(
          app: InstalledAppInfo(
            packageId: 'com.ubercab.driver',
            appLabel: 'Über Ride',
            installTimeMs: nowMs - const Duration(days: 40).inMilliseconds,
            lastTimeUsedMs: nowMs - const Duration(days: 5).inMilliseconds,
          ),
          categoryId: 'utility',
          categorySource: 'heuristic',
          todayMinutes: 10,
        ),
        const ResolvedAllowedAppEntry(
          app: InstalledAppInfo(
            packageId: 'com.android.settings',
            appLabel: 'Settings',
            isSystem: true,
          ),
          categoryId: 'utility',
          categorySource: 'system',
          isSystemEssential: true,
          essentialReason: 'Core OS',
        ),
      ];

      // Accent & case insensitive word/prefix match
      final cafeRes = AllowedAppsPolicy.filterAndSortEntries(
        entries: entries,
        query: 'CAFE NO',
        filter: AllowedFilterOption.all,
        sortMode: AllowedSortMode.name,
        showSystemApps: true,
        nowMs: nowMs,
      );
      expect(cafeRes.map((e) => e.app.packageId), ['com.cafe.notes']);

      final uberRes = AllowedAppsPolicy.filterAndSortEntries(
        entries: entries,
        query: 'uber',
        filter: AllowedFilterOption.all,
        sortMode: AllowedSortMode.name,
        showSystemApps: true,
        nowMs: nowMs,
      );
      expect(uberRes.map((e) => e.app.packageId), ['com.ubercab.driver']);

      // System apps toggle off hides Settings
      final noSys = AllowedAppsPolicy.filterAndSortEntries(
        entries: entries,
        query: '',
        filter: AllowedFilterOption.all,
        sortMode: AllowedSortMode.name,
        showSystemApps: false,
        nowMs: nowMs,
      );
      expect(noSys.any((e) => e.app.packageId == 'com.android.settings'), isFalse);

      // Recently installed (<14d) excludes Uber (40d) & System Settings
      final recInstalled = AllowedAppsPolicy.filterAndSortEntries(
        entries: entries,
        query: '',
        filter: AllowedFilterOption.recentlyInstalled,
        sortMode: AllowedSortMode.recentlyInstalled,
        showSystemApps: true,
        nowMs: nowMs,
      );
      expect(recInstalled.map((e) => e.app.packageId), ['com.cafe.notes']);

      // Most used sort puts 45m before 10m before 0m
      final byUsage = AllowedAppsPolicy.filterAndSortEntries(
        entries: entries,
        query: '',
        filter: AllowedFilterOption.all,
        sortMode: AllowedSortMode.mostUsed,
        showSystemApps: true,
        nowMs: nowMs,
      );
      expect(byUsage.first.app.packageId, 'com.cafe.notes');
    });

    test('preset preview computes immediate/delayed adds & excludes locked system essentials', () {
      const catalog = [
        ResolvedAllowedAppEntry(
          app: InstalledAppInfo(packageId: 'com.google.android.dialer', appLabel: 'Phone', isSystem: true),
          categoryId: 'utility',
          categorySource: 'system',
          isSystemEssential: true,
        ),
        ResolvedAllowedAppEntry(
          app: InstalledAppInfo(packageId: 'com.duolingo', appLabel: 'Duolingo'),
          categoryId: 'learning',
          categorySource: 'curated',
        ),
        ResolvedAllowedAppEntry(
          app: InstalledAppInfo(packageId: 'notion.id', appLabel: 'Notion'),
          categoryId: 'deep_work',
          categorySource: 'curated',
        ),
        ResolvedAllowedAppEntry(
          app: InstalledAppInfo(packageId: 'com.whatsapp', appLabel: 'WhatsApp'),
          categoryId: 'social',
          categorySource: 'curated',
        ),
        ResolvedAllowedAppEntry(
          app: InstalledAppInfo(packageId: 'com.netflix.mediaclient', appLabel: 'Netflix'),
          categoryId: 'entertainment',
          categorySource: 'curated',
          rule: AllowedAppRule(
            packageId: 'com.netflix.mediaclient',
            createdAtMs: 1,
            updatedAtMs: 1,
          ),
        ),
      ];

      final studyDiff = AllowedAppsPolicy.computePresetDiff(
        preset: AllowedPresetKind.study,
        catalog: catalog,
        defaultEssentialKeys: {'com.duolingo'},
        communicationPackages: {'com.whatsapp'},
      );
      expect(studyDiff.toAddImmediate.map((e) => e.app.packageId), containsAll(['com.duolingo', 'notion.id']));
      expect(studyDiff.toAddDelayed, isEmpty);
      expect(studyDiff.toRemove.map((e) => e.app.packageId), ['com.netflix.mediaclient']);

      final workDiff = AllowedAppsPolicy.computePresetDiff(
        preset: AllowedPresetKind.work,
        catalog: catalog,
        defaultEssentialKeys: {'com.duolingo'},
        communicationPackages: {'com.whatsapp'},
      );
      expect(workDiff.toAddImmediate.map((e) => e.app.packageId), containsAll(['com.duolingo', 'notion.id']));
      expect(workDiff.toAddDelayed.map((e) => e.app.packageId), ['com.whatsapp']);
      expect(workDiff.toRemove.map((e) => e.app.packageId), ['com.netflix.mediaclient']);
    });

    test('suggestion ranking excludes overdrawn/enforced & honors 30-day dismissal', () {
      final nowMs = DateTime(2026, 12, 3, 18, 0).millisecondsSinceEpoch;
      final good = AllowedAppsPolicy.scoreSuggestion(
        packageId: 'md.obsidian',
        categoryId: 'deep_work',
        todayMinutes: 50,
        isAllowed: false,
        isSystemEssential: false,
        focusSessionPackages: {'md.obsidian'},
        overdrawnPackages: const {},
        dismissedAtMs: null,
        nowMs: nowMs,
      );
      expect(good.score, greaterThan(90));
      expect(good.reason, contains('Used in Focus sessions'));

      // Involved in overdrawn event -> blocked from suggestion
      final overdrawn = AllowedAppsPolicy.scoreSuggestion(
        packageId: 'com.busy.utility',
        categoryId: 'utility',
        todayMinutes: 60,
        isAllowed: false,
        isSystemEssential: false,
        focusSessionPackages: const {},
        overdrawnPackages: {'com.busy.utility'},
        dismissedAtMs: null,
        nowMs: nowMs,
      );
      expect(overdrawn.score, 0.0);

      // Dismissed 29 days ago -> still suppressed; 31 days ago -> eligible again
      final day29 = AllowedAppsPolicy.scoreSuggestion(
        packageId: 'md.obsidian',
        categoryId: 'deep_work',
        todayMinutes: 50,
        isAllowed: false,
        isSystemEssential: false,
        focusSessionPackages: const {},
        overdrawnPackages: const {},
        dismissedAtMs: nowMs - const Duration(days: 29).inMilliseconds,
        nowMs: nowMs,
      );
      expect(day29.score, 0.0);

      final day31 = AllowedAppsPolicy.scoreSuggestion(
        packageId: 'md.obsidian',
        categoryId: 'deep_work',
        todayMinutes: 50,
        isAllowed: false,
        isSystemEssential: false,
        focusSessionPackages: const {},
        overdrawnPackages: const {},
        dismissedAtMs: nowMs - const Duration(days: 31).inMilliseconds,
        nowMs: nowMs,
      );
      expect(day31.score, greaterThan(0));
    });

    test('bulk allow/remove with Undo restores exact previous state & 500-app scale test is fast',
        () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final db = _InMemoryAllowedDb();
      final notifier = AllowedAppsNotifier(
        prefs: prefs,
        db: db,
        tracker: _FakeUsageTracker(),
        categorizer: _FakeCategorizer(db),
        bridge: _FakeBridge(),
        service: AllowedAppsService(catalog: assetCatalog),
        iconCache: InstalledIconCache(fetcher: (_, {int sizePx = 96}) async => {}),
        autoStart: false,
      );

      final fiveHundred = List<ResolvedAllowedAppEntry>.generate(500, (i) {
        final pkg = 'com.synth.app$i';
        return ResolvedAllowedAppEntry(
          app: InstalledAppInfo(
            packageId: pkg,
            appLabel: i == 250 ? 'Zebra Focus Tool' : 'Synth App $i',
            installTimeMs: 1_000_000 + i * 1000,
            lastTimeUsedMs: 2_000_000 + i * 500,
          ),
          categoryId: i % 5 == 0 ? 'deep_work' : 'utility',
          categorySource: 'heuristic',
          todayMinutes: i % 60,
        );
      });

      final sw = Stopwatch()..start();
      final isolateIndices = AllowedAppsPolicy.filterAndSortIndicesIsolate({
        'query': 'zebra',
        'filter': 'all',
        'sort': 'name',
        'showSystemApps': true,
        'nowMs': DateTime(2026, 12, 3, 18, 0).millisecondsSinceEpoch,
        'rows': [
          for (final e in fiveHundred)
            {
              'appKey': e.app.appKey,
              'packageId': e.app.packageId,
              'appLabel': e.app.appLabel,
              'osCategory': e.app.osCategory,
              'isSystem': e.app.isSystem,
              'installTimeMs': e.app.installTimeMs,
              'lastTimeUsedMs': e.app.lastTimeUsedMs,
              'userSerial': e.app.userSerial,
              'isWorkProfile': e.app.isWorkProfile,
              'categoryId': e.categoryId,
              'categorySource': e.categorySource,
              'todayMinutes': e.todayMinutes,
              'isSystemEssential': false,
              'hasRule': false,
              'suggestionScore': 0.0,
              'isDismissed': false,
            },
        ],
      });
      sw.stop();
      expect(isolateIndices, [250]);
      expect(sw.elapsedMilliseconds, lessThan(250));

      // Seed notifier with 500 items & test bulk allow + undo
      notifier.setEntriesForTest(entries: fiveHundred);
      final targets = fiveHundred.take(3).toList();
      final undoMap = await notifier.bulkAllowSelected(targets);
      expect(db.active.length, 3);
      expect(notifier.state.allowedCount, 3);

      await notifier.undoBulk(undoMap);
      expect(db.active, isEmpty);
      expect(notifier.state.allowedCount, 0);
    });
  });
}
