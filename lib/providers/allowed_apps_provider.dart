import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/foundation.dart' show compute;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/allowed_app.dart';
import '../services/accessibility_bridge_service.dart';
import '../services/allowed_apps_policy.dart';
import '../services/allowed_apps_service.dart';
import '../services/app_icon_service.dart';
import '../services/auto_categorization_service.dart';
import '../services/budget_rules_service.dart';
import '../services/enforcement_snapshot_service.dart';
import '../services/local_db_service.dart';
import '../services/usage_tracking_service.dart';
import 'accessibility_provider.dart';
import 'timer_provider.dart' show sharedPreferencesProvider;

typedef IconBatchFetcher = AppIconBatchFetcher;
typedef InstalledIconCache = AppIconService;

/// Complete view state for [AllowedAppsNotifier].
class AllowedAppsState {
  final bool isLoading;
  final bool isRefreshing;
  final String? errorMessage;
  final List<ResolvedAllowedAppEntry> allEntries;
  final List<ResolvedAllowedAppEntry> visibleEntries;
  final String searchQuery;
  final AllowedFilterOption filter;
  final AllowedSortMode sortMode;
  final bool showSystemApps;
  final AllowedPresetKind activePreset;
  final Set<String> selectedKeys;
  final NewInstalledAppPrompt newAppPrompt;
  final OsRoleHoldersInfo roles;
  final bool isBudgetCommittedToday;

  const AllowedAppsState({
    this.isLoading = true,
    this.isRefreshing = false,
    this.errorMessage,
    this.allEntries = const [],
    this.visibleEntries = const [],
    this.searchQuery = '',
    this.filter = AllowedFilterOption.all,
    this.sortMode = AllowedSortMode.name,
    this.showSystemApps = true,
    this.activePreset = AllowedPresetKind.custom,
    this.selectedKeys = const {},
    this.newAppPrompt = const NewInstalledAppPrompt([]),
    this.roles = const OsRoleHoldersInfo(),
    this.isBudgetCommittedToday = false,
  });

  bool get isMultiSelectMode => selectedKeys.isNotEmpty;

  int get allowedCount => allEntries.where((e) => e.isAllowed).length;
  int get systemEssentialCount =>
      allEntries.where((e) => e.isSystemEssential).length;
  int get suggestedCount => allEntries.where((e) => e.isSuggested).length;

  AllowedAppsState copyWith({
    bool? isLoading,
    bool? isRefreshing,
    String? Function()? errorMessage,
    List<ResolvedAllowedAppEntry>? allEntries,
    List<ResolvedAllowedAppEntry>? visibleEntries,
    String? searchQuery,
    AllowedFilterOption? filter,
    AllowedSortMode? sortMode,
    bool? showSystemApps,
    AllowedPresetKind? activePreset,
    Set<String>? selectedKeys,
    NewInstalledAppPrompt? newAppPrompt,
    OsRoleHoldersInfo? roles,
    bool? isBudgetCommittedToday,
  }) {
    return AllowedAppsState(
      isLoading: isLoading ?? this.isLoading,
      isRefreshing: isRefreshing ?? this.isRefreshing,
      errorMessage:
          errorMessage != null ? errorMessage() : this.errorMessage,
      allEntries: allEntries ?? this.allEntries,
      visibleEntries: visibleEntries ?? this.visibleEntries,
      searchQuery: searchQuery ?? this.searchQuery,
      filter: filter ?? this.filter,
      sortMode: sortMode ?? this.sortMode,
      showSystemApps: showSystemApps ?? this.showSystemApps,
      activePreset: activePreset ?? this.activePreset,
      selectedKeys: selectedKeys ?? this.selectedKeys,
      newAppPrompt: newAppPrompt ?? this.newAppPrompt,
      roles: roles ?? this.roles,
      isBudgetCommittedToday:
          isBudgetCommittedToday ?? this.isBudgetCommittedToday,
    );
  }
}

/// Undo token returned after any rule mutation so snackbar Undo restores prior state.
class AllowedRuleMutationResult {
  final String packageKey;
  final String appLabel;
  final AllowedAppRule? previousRule;
  final AllowedAppRule? newRule;
  final String message;

  const AllowedRuleMutationResult({
    required this.packageKey,
    required this.appLabel,
    required this.previousRule,
    required this.newRule,
    required this.message,
  });
}

final allowedAppsServiceProvider = Provider<AllowedAppsService>((ref) {
  return AllowedAppsService();
});

final installedIconCacheProvider = appIconServiceProvider;

final allowedAppsProvider =
    StateNotifierProvider<AllowedAppsNotifier, AllowedAppsState>((ref) {
  final prefs = ref.watch(sharedPreferencesProvider);
  final db = ref.watch(localDbServiceProvider);
  final tracker = ref.watch(usageTrackingServiceProvider);
  final categorizer = ref.watch(autoCategorizationServiceProvider);
  final bridge = ref.watch(accessibilityBridgeServiceProvider);
  final service = ref.watch(allowedAppsServiceProvider);
  final iconCache = ref.watch(appIconServiceProvider);

  return AllowedAppsNotifier(
    prefs: prefs,
    db: db,
    tracker: tracker,
    categorizer: categorizer,
    bridge: bridge,
    service: service,
    iconCache: iconCache,
  );
});

class AllowedAppsNotifier extends StateNotifier<AllowedAppsState> {
  static const String _kCatalogCache = 'allowed_catalog_cache_v1';

  final SharedPreferences prefs;
  final LocalDbService db;
  final UsageTrackingService tracker;
  final AutoCategorizationService categorizer;
  final AccessibilityBridgeService bridge;
  final AllowedAppsService service;
  final InstalledIconCache iconCache;
  final DateTime Function() _nowProvider;

  StreamSubscription<dynamic>? _packageSub;
  Timer? _searchDebounce;
  bool _hasLoadedOnce = false;
  int _filterSeq = 0;

  AllowedAppsNotifier({
    required this.prefs,
    required this.db,
    required this.tracker,
    required this.categorizer,
    required this.bridge,
    required this.service,
    required this.iconCache,
    DateTime Function()? nowProvider,
    bool autoStart = true,
  })  : _nowProvider = nowProvider ?? DateTime.now,
        super(const AllowedAppsState(isLoading: true)) {
    if (autoStart) {
      _subscribePackageEvents();
      load(forceRefresh: false);
    }
  }

  void _subscribePackageEvents() {
    try {
      _packageSub = tracker.packageEventStream.listen((ev) {
        if (!mounted) return;
        iconCache.invalidatePackage(ev.packageId);
        load(forceRefresh: true, showSkeleton: false);
      }, onError: (_) {});
    } catch (_) {}
  }

  Future<void> load({
    bool forceRefresh = false,
    bool showSkeleton = false,
  }) async {
    final now = _nowProvider().toLocal();
    final nowMs = now.millisecondsSinceEpoch;
    final budgetSnap = BudgetRulesService.resolveSnapshotSync(
      prefs,
      now: now,
      uid: prefs.getString(BudgetRulesService.kActiveBudgetUid),
    );
    final activePreset = _loadSavedPreset();

    if (!_hasLoadedOnce || showSkeleton) {
      final cachedShown = await _tryHydrateCachedCatalog(
        nowMs: nowMs,
        isBudgetCommittedToday: budgetSnap.isLockedToday,
        activePreset: activePreset,
      );
      if (!cachedShown && mounted) {
        state = state.copyWith(
          isLoading: true,
          errorMessage: () => null,
          activePreset: activePreset,
          isBudgetCommittedToday: budgetSnap.isLockedToday,
        );
      }
    } else {
      state = state.copyWith(
        isRefreshing: true,
        errorMessage: () => null,
        isBudgetCommittedToday: budgetSnap.isLockedToday,
      );
    }

    try {
      await categorizer.initialize();
      await service.ensureCatalogLoaded();
      await service.financialService.ensureLoaded();
      final detailed = await tracker.fetchDetailedInstalledApps(
        forceRefresh: forceRefresh,
        includeSelf: true,
      );

      final reconcile = await service.reconcileWithInstalledApps(
        db: db,
        prefs: prefs,
        installedApps: detailed.apps,
        roles: detailed.roles,
        now: now,
      );
      await _persistCatalogCache(detailed.apps, detailed.roles);

      final entries = await _buildResolvedEntries(
        apps: detailed.apps,
        roles: detailed.roles,
        rules: reconcile.rules,
        now: now,
      );

      _hasLoadedOnce = true;
      final visible = await _computeFilteredAndSorted(
        entries: entries,
        query: state.searchQuery,
        filter: state.filter,
        sortMode: state.sortMode,
        showSystemApps: state.showSystemApps,
        nowMs: nowMs,
      );
      if (!mounted) return;

      final mergedPrompt = reconcile.newAppPrompt.isEmpty
          ? state.newAppPrompt
          : NewInstalledAppPrompt([
              ...state.newAppPrompt.apps,
              for (final a in reconcile.newAppPrompt.apps)
                if (!state.newAppPrompt.apps.any((e) => e.appKey == a.appKey))
                  a,
            ]);

      state = state.copyWith(
        isLoading: false,
        isRefreshing: false,
        errorMessage: () => null,
        allEntries: entries,
        visibleEntries: visible,
        roles: detailed.roles,
        activePreset: activePreset,
        newAppPrompt: mergedPrompt,
        isBudgetCommittedToday: budgetSnap.isLockedToday,
      );

      if (reconcile.restoredPackages.isNotEmpty ||
          reconcile.removedUninstalledPackages.isNotEmpty ||
          forceRefresh) {
        await _syncSnapshotSafe(now);
      }
    } catch (e) {
      if (!mounted) return;
      if (state.allEntries.isNotEmpty) {
        state = state.copyWith(isLoading: false, isRefreshing: false);
      } else {
        state = state.copyWith(
          isLoading: false,
          isRefreshing: false,
          errorMessage: () => 'Could not load installed apps. Tap Retry.',
        );
      }
    }
  }

  Future<bool> _tryHydrateCachedCatalog({
    required int nowMs,
    required bool isBudgetCommittedToday,
    required AllowedPresetKind activePreset,
  }) async {
    final raw = prefs.getString(_kCatalogCache);
    if (raw == null || raw.isEmpty) return false;
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final rawApps = (decoded['apps'] as List?) ?? const [];
      if (rawApps.isEmpty) return false;
      final apps = rawApps
          .whereType<Map<dynamic, dynamic>>()
          .map(InstalledAppInfo.fromMap)
          .toList();
      final roles = OsRoleHoldersInfo.fromMap(
        decoded['roles'] as Map<dynamic, dynamic>?,
      );
      await categorizer.initialize();
      await service.ensureCatalogLoaded();
      await service.financialService.ensureLoaded();
      final rules = await db.getAllowedApps();
      final entries = await _buildResolvedEntries(
        apps: apps,
        roles: roles,
        rules: rules,
        now: DateTime.fromMillisecondsSinceEpoch(nowMs),
      );
      final visible = await _computeFilteredAndSorted(
        entries: entries,
        query: state.searchQuery,
        filter: state.filter,
        sortMode: state.sortMode,
        showSystemApps: state.showSystemApps,
        nowMs: nowMs,
      );
      if (!mounted) return false;
      _hasLoadedOnce = true;
      state = state.copyWith(
        isLoading: false,
        isRefreshing: true,
        allEntries: entries,
        visibleEntries: visible,
        roles: roles,
        activePreset: activePreset,
        isBudgetCommittedToday: isBudgetCommittedToday,
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _persistCatalogCache(
    List<InstalledAppInfo> apps,
    OsRoleHoldersInfo roles,
  ) async {
    try {
      await prefs.setString(
        _kCatalogCache,
        jsonEncode({
          'apps': [for (final a in apps) a.toJson()],
          'roles': {
            'dialerPackages': roles.dialerPackages.toList(),
            'smsPackages': roles.smsPackages.toList(),
            'browserPackages': roles.browserPackages.toList(),
            'launcherPackages': roles.launcherPackages.toList(),
          },
        }),
      );
    } catch (_) {}
  }

  Future<List<ResolvedAllowedAppEntry>> _buildResolvedEntries({
    required List<InstalledAppInfo> apps,
    required OsRoleHoldersInfo roles,
    required List<AllowedAppRule> rules,
    required DateTime now,
  }) async {
    final today = BudgetRulesService.dateKey(now);
    final nowMs = now.millisecondsSinceEpoch;
    final rulesByPkg = {for (final r in rules) r.packageId: r};

    final parallel = await Future.wait<dynamic>([
      db.getDailyAppUsage(startDate: today),
      db.getDismissedSuggestionsWithinDays(nowMs: nowMs),
      db.getAllFocusSessions(startDate: today),
      db.getAllNudgeEvents(
        startDate: BudgetRulesService.dateKey(
          now.subtract(const Duration(days: 7)),
        ),
      ),
    ]);

    final dailyRows = parallel[0] as List<Map<String, dynamic>>;
    final dismissed = parallel[1] as Map<String, int>;
    final focusRows = parallel[2] as List<Map<String, dynamic>>;
    final nudgeRows = parallel[3] as List<Map<String, dynamic>>;

    final todayMinByPkg = <String, int>{};
    final focusCatSet = <String>{};
    for (final f in focusRows) {
      final c = f[LocalDbService.colCategory]?.toString();
      if (c != null && c.isNotEmpty) focusCatSet.add(c);
    }

    final overdrawnPkgs = <String>{};
    for (final n in nudgeRows) {
      final sev = n['severity']?.toString();
      final p = n[LocalDbService.colPackageId]?.toString();
      if (sev == 'hard' && p != null && p.isNotEmpty) {
        overdrawnPkgs.add(p);
      }
    }

    for (final r in dailyRows) {
      final p = r[LocalDbService.colPackageId]?.toString() ?? '';
      final m = (r[LocalDbService.colMinutesSpent] as num?)?.toInt() ?? 0;
      if (p.isNotEmpty) {
        todayMinByPkg[p] = (todayMinByPkg[p] ?? 0) + m;
      }
    }

    final out = <ResolvedAllowedAppEntry>[];
    for (final app in apps) {
      final sysMatch = service.catalog.matchSystemEssential(
        app.packageId,
        roles: roles,
      );
      final isFin = service.financialService.isFinancialPackage(
        app.packageId,
        appLabel: app.appLabel,
      );
      final rule = rulesByPkg[app.appKey] ?? rulesByPkg[app.packageId];
      final suggestion = await categorizer.suggest(
        appName: app.appLabel,
        packageId: app.packageId,
        osCategory: app.osCategory,
      );
      final catId = suggestion?.suggestedCategory ?? 'utility';
      final catSource = suggestion?.source ?? 'default_utility';
      final todayMins = todayMinByPkg[app.appKey] ??
          todayMinByPkg[app.packageId] ??
          0;
      final isAllowed = sysMatch.isEssential || rule != null;
      final dismissedAt = dismissed[app.appKey] ?? dismissed[app.packageId];
      final focusUsedSet = focusCatSet.contains(catId) &&
              (catId == 'deep_work' || catId == 'learning') &&
              todayMins > 0
          ? {app.packageId}
          : const <String>{};

      final sugScore = AllowedAppsPolicy.scoreSuggestion(
        packageId: app.packageId,
        categoryId: catId,
        todayMinutes: todayMins,
        isAllowed: isAllowed,
        isSystemEssential: sysMatch.isEssential,
        focusSessionPackages: focusUsedSet,
        overdrawnPackages: overdrawnPkgs,
        dismissedAtMs: dismissedAt,
        nowMs: nowMs,
      );

      out.add(
        ResolvedAllowedAppEntry(
          app: app,
          categoryId: catId,
          categorySource: catSource,
          todayMinutes: todayMins,
          isSystemEssential: sysMatch.isEssential,
          isFinancial: isFin,
          essentialReason: sysMatch.reason,
          rule: rule,
          suggestionScore: sugScore.score,
          suggestionReason: sugScore.reason,
          isSuggestionDismissed: dismissedAt != null,
        ),
      );
    }

    return out;
  }

  /// Seed entries cleanly inside widget tests without requiring Android channels.
  void setEntriesForTest({
    required List<ResolvedAllowedAppEntry> entries,
    bool isLoading = false,
    String? errorMessage,
    bool isBudgetCommittedToday = false,
    NewInstalledAppPrompt? newAppPrompt,
  }) {
    _hasLoadedOnce = true;
    final nowMs = _nowProvider().millisecondsSinceEpoch;
    final visible = AllowedAppsPolicy.filterAndSortEntries(
      entries: entries,
      query: state.searchQuery,
      filter: state.filter,
      sortMode: state.sortMode,
      showSystemApps: state.showSystemApps,
      nowMs: nowMs,
    );
    state = state.copyWith(
      isLoading: isLoading,
      isRefreshing: false,
      errorMessage: () => errorMessage,
      allEntries: entries,
      visibleEntries: visible,
      isBudgetCommittedToday: isBudgetCommittedToday,
      newAppPrompt: newAppPrompt,
    );
  }

  void setSearchQuery(String query) {
    state = state.copyWith(searchQuery: query);
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 150), _recomputeVisible);
  }

  Future<void> setFilter(AllowedFilterOption filter) async {
    state = state.copyWith(filter: filter);
    await _recomputeVisible();
  }

  Future<void> setSortMode(AllowedSortMode sortMode) async {
    state = state.copyWith(sortMode: sortMode);
    await _recomputeVisible();
  }

  Future<void> setShowSystemApps(bool show) async {
    state = state.copyWith(showSystemApps: show);
    await _recomputeVisible();
  }

  void toggleSelection(String appKey) {
    final next = Set<String>.from(state.selectedKeys);
    if (!next.add(appKey)) {
      next.remove(appKey);
    }
    state = state.copyWith(selectedKeys: next);
  }

  void selectAllVisible() {
    final next = <String>{
      for (final e in state.visibleEntries)
        if (!e.isSystemEssential) e.app.appKey,
    };
    state = state.copyWith(selectedKeys: next);
  }

  void clearSelection() {
    if (state.selectedKeys.isEmpty) return;
    state = state.copyWith(selectedKeys: const {});
  }

  Future<void> _recomputeVisible() async {
    final seq = ++_filterSeq;
    final snapshotEntries = state.allEntries;
    final nowMs = _nowProvider().millisecondsSinceEpoch;
    final visible = await _computeFilteredAndSorted(
      entries: snapshotEntries,
      query: state.searchQuery,
      filter: state.filter,
      sortMode: state.sortMode,
      showSystemApps: state.showSystemApps,
      nowMs: nowMs,
    );
    if (!mounted || seq != _filterSeq) return;
    state = state.copyWith(visibleEntries: visible);
  }

  Future<List<ResolvedAllowedAppEntry>> _computeFilteredAndSorted({
    required List<ResolvedAllowedAppEntry> entries,
    required String query,
    required AllowedFilterOption filter,
    required AllowedSortMode sortMode,
    required bool showSystemApps,
    required int nowMs,
  }) async {
    if (entries.length < 80) {
      return AllowedAppsPolicy.filterAndSortEntries(
        entries: entries,
        query: query,
        filter: filter,
        sortMode: sortMode,
        showSystemApps: showSystemApps,
        nowMs: nowMs,
      );
    }
    final payload = {
      'query': query,
      'filter': filter.code,
      'sort': sortMode.code,
      'showSystemApps': showSystemApps,
      'nowMs': nowMs,
      'rows': [
        for (final e in entries)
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
            'isSystemEssential': e.isSystemEssential,
            'isFinancial': e.isFinancial,
            'hasRule': e.rule != null,
            'suggestionScore': e.suggestionScore,
            'isDismissed': e.isSuggestionDismissed,
          },
      ],
    };
    final indices = await compute(
      AllowedAppsPolicy.filterAndSortIndicesIsolate,
      payload,
    );
    return [for (final idx in indices) entries[idx]];
  }

  Future<AllowedRuleMutationResult> allowOrUpdateEntry(
    ResolvedAllowedAppEntry entry, {
    AllowedAppMode mode = AllowedAppMode.always,
    int? dailyAllowanceMinutes,
    bool excludeFromBudget = false,
    String? newCategoryId,
    AllowedAppSource source = AllowedAppSource.user,
    String? reason,
  }) async {
    final now = _nowProvider().toLocal();
    final previousRule = entry.rule;
    String effectiveCat = entry.categoryId;

    if (newCategoryId != null &&
        newCategoryId.isNotEmpty &&
        newCategoryId != entry.categoryId) {
      await categorizer.acceptCorrection(entry.app.packageId, newCategoryId);
      effectiveCat = newCategoryId;
    }

    // Preserve active effectiveFrom when editing budget exclusion on an
    // already-active rule of the same or tighter category.
    final bool isPureOptionEditOnActive = previousRule != null &&
        previousRule.isActiveAt(now.millisecondsSinceEpoch) &&
        effectiveCat == entry.categoryId;

    late final AllowedAppRule updatedRule;
    if (isPureOptionEditOnActive) {
      updatedRule = previousRule.copyWith(
        mode: mode,
        focusOnly: mode == AllowedAppMode.focusOnly,
        dailyAllowanceMinutes: () => mode == AllowedAppMode.dailyAllowance
            ? (dailyAllowanceMinutes ?? 30).clamp(1, 600)
            : null,
        excludeFromBudget: excludeFromBudget,
        reason: reason ?? previousRule.reason,
        updatedAtMs: now.millisecondsSinceEpoch,
      );
      await db.upsertAllowedApp(updatedRule);
      await db.mirrorFlatAllowlistToPrefs(prefs);
    } else {
      updatedRule = await service.allowApp(
        db: db,
        prefs: prefs,
        packageKey: entry.app.appKey,
        categoryId: effectiveCat,
        mode: mode,
        source: entry.isSystemEssential ? AllowedAppSource.system : source,
        reason: reason,
        excludeFromBudget: excludeFromBudget,
        dailyAllowanceMinutes: dailyAllowanceMinutes,
        isSystemEssential: entry.isSystemEssential,
        now: now,
      );
    }

    await prefs.setString(
      AllowedAppsPolicy.kActivePresetPref,
      AllowedPresetKind.custom.code,
    );
    await _updateLocalRuleInState(
      appKey: entry.app.appKey,
      rule: updatedRule,
      categoryId: effectiveCat,
      categorySource:
          newCategoryId != null ? 'user_correction' : entry.categorySource,
      activePreset: AllowedPresetKind.custom,
    );
    await _syncSnapshotSafe(now);

    final pending = updatedRule.isPendingAt(now.millisecondsSinceEpoch);
    return AllowedRuleMutationResult(
      packageKey: entry.app.appKey,
      appLabel: entry.app.appLabel,
      previousRule: previousRule,
      newRule: updatedRule,
      message: pending
          ? 'Scheduled ${entry.app.appLabel} (${AllowedAppsPolicy.describeCooldown(categoryId: effectiveCat, isBudgetCommittedToday: state.isBudgetCommittedToday, now: now)})'
          : 'Allowed ${entry.app.appLabel}',
    );
  }

  Future<AllowedRuleMutationResult?> removeEntry(
    ResolvedAllowedAppEntry entry,
  ) async {
    if (entry.isSystemEssential || entry.rule == null) return null;
    final now = _nowProvider().toLocal();
    final previousRule = entry.rule!;
    await service.removeAllowedApp(
      db: db,
      prefs: prefs,
      existingRule: previousRule,
      now: now,
    );
    await prefs.setString(
      AllowedAppsPolicy.kActivePresetPref,
      AllowedPresetKind.custom.code,
    );
    await _updateLocalRuleInState(
      appKey: entry.app.appKey,
      rule: null,
      activePreset: AllowedPresetKind.custom,
    );
    await _syncSnapshotSafe(now);

    return AllowedRuleMutationResult(
      packageKey: entry.app.appKey,
      appLabel: entry.app.appLabel,
      previousRule: previousRule,
      newRule: null,
      message: 'Removed ${entry.app.appLabel} from Allowed Apps',
    );
  }

  Future<void> undoMutation(AllowedRuleMutationResult mutation) async {
    await service.restoreRuleSnapshot(
      db: db,
      prefs: prefs,
      previousRule: mutation.previousRule,
      packageKey: mutation.packageKey,
    );
    await _updateLocalRuleInState(
      appKey: mutation.packageKey,
      rule: mutation.previousRule,
    );
    await _syncSnapshotSafe(_nowProvider());
  }

  Future<Map<String, AllowedAppRule?>> bulkAllowSelected(
    List<ResolvedAllowedAppEntry> targets,
  ) async {
    final now = _nowProvider().toLocal();
    final undoMap = <String, AllowedAppRule?>{};
    for (final e in targets) {
      if (e.isSystemEssential) continue;
      undoMap[e.app.appKey] = e.rule;
      final rule = await service.allowApp(
        db: db,
        prefs: prefs,
        packageKey: e.app.appKey,
        categoryId: e.categoryId,
        source: AllowedAppSource.user,
        reason: 'Bulk allowed',
        now: now,
      );
      _mutateEntryInMemory(e.app.appKey, rule: rule, clearRule: false);
    }
    state = state.copyWith(
      selectedKeys: const {},
      activePreset: AllowedPresetKind.custom,
    );
    await _recomputeVisible();
    await _syncSnapshotSafe(now);
    return undoMap;
  }

  Future<Map<String, AllowedAppRule?>> bulkRemoveSelected(
    List<ResolvedAllowedAppEntry> targets,
  ) async {
    final now = _nowProvider().toLocal();
    final undoMap = <String, AllowedAppRule?>{};
    for (final e in targets) {
      if (e.isSystemEssential || e.rule == null) continue;
      undoMap[e.app.appKey] = e.rule;
      await service.removeAllowedApp(
        db: db,
        prefs: prefs,
        existingRule: e.rule!,
        now: now,
      );
      _mutateEntryInMemory(e.app.appKey, rule: null, clearRule: true);
    }
    state = state.copyWith(
      selectedKeys: const {},
      activePreset: AllowedPresetKind.custom,
    );
    await _recomputeVisible();
    await _syncSnapshotSafe(now);
    return undoMap;
  }

  Future<void> bulkChangeCategorySelected(
    List<ResolvedAllowedAppEntry> targets,
    String categoryId,
  ) async {
    for (final e in targets) {
      await categorizer.acceptCorrection(e.app.packageId, categoryId);
      _mutateEntryInMemory(
        e.app.appKey,
        categoryId: categoryId,
        categorySource: 'user_correction',
      );
    }
    state = state.copyWith(selectedKeys: const {});
    await _recomputeVisible();
    await _syncSnapshotSafe(_nowProvider());
  }

  Future<void> undoBulk(Map<String, AllowedAppRule?> undoMap) async {
    for (final entry in undoMap.entries) {
      await service.restoreRuleSnapshot(
        db: db,
        prefs: prefs,
        previousRule: entry.value,
        packageKey: entry.key,
      );
      _mutateEntryInMemory(
        entry.key,
        rule: entry.value,
        clearRule: entry.value == null,
      );
    }
    await _recomputeVisible();
    await _syncSnapshotSafe(_nowProvider());
  }

  AllowedPresetPreview previewPreset(AllowedPresetKind preset) {
    final defaultKeys = <String>{
      for (final e in state.allEntries)
        if (service.catalog.matchDefaultReason(e.app.packageId) != null)
          e.app.appKey,
    };
    return AllowedAppsPolicy.computePresetDiff(
      preset: preset,
      catalog: state.allEntries,
      defaultEssentialKeys: defaultKeys,
      communicationPackages: service.catalog.presetCommunicationPackages,
    );
  }

  Future<Map<String, AllowedAppRule?>> applyPreset(
    AllowedPresetPreview preview,
  ) async {
    final now = _nowProvider().toLocal();
    final undoMap = <String, AllowedAppRule?>{};
    for (final e in [...preview.toAddImmediate, ...preview.toAddDelayed]) {
      undoMap[e.app.appKey] = e.rule;
      final rule = await service.allowApp(
        db: db,
        prefs: prefs,
        packageKey: e.app.appKey,
        categoryId: e.categoryId,
        source: AllowedAppSource.preset,
        reason: '${preview.preset.label} preset',
        now: now,
      );
      _mutateEntryInMemory(e.app.appKey, rule: rule, clearRule: false);
    }
    for (final e in preview.toRemove) {
      if (e.rule == null || e.isSystemEssential) continue;
      undoMap[e.app.appKey] = e.rule;
      await service.removeAllowedApp(
        db: db,
        prefs: prefs,
        existingRule: e.rule!,
        now: now,
      );
      _mutateEntryInMemory(e.app.appKey, rule: null, clearRule: true);
    }
    await prefs.setString(
      AllowedAppsPolicy.kActivePresetPref,
      preview.preset.code,
    );
    state = state.copyWith(activePreset: preview.preset);
    await _recomputeVisible();
    await _syncSnapshotSafe(now);
    return undoMap;
  }

  Future<void> dismissSuggestion(ResolvedAllowedAppEntry entry) async {
    final nowMs = _nowProvider().millisecondsSinceEpoch;
    await db.dismissAllowedSuggestion(entry.app.appKey, nowMs);
    final updated = [
      for (final e in state.allEntries)
        if (e.app.appKey == entry.app.appKey)
          ResolvedAllowedAppEntry(
            app: e.app,
            categoryId: e.categoryId,
            categorySource: e.categorySource,
            todayMinutes: e.todayMinutes,
            isSystemEssential: e.isSystemEssential,
            essentialReason: e.essentialReason,
            rule: e.rule,
            suggestionScore: 0.0,
            suggestionReason: null,
            isSuggestionDismissed: true,
          )
        else
          e,
    ];
    state = state.copyWith(allEntries: updated);
    await _recomputeVisible();
  }

  Future<void> dismissNewAppPrompt() async {
    final apps = state.newAppPrompt.apps;
    if (apps.isNotEmpty) {
      await service.markAppsPrompted(
        prefs,
        apps.map((e) => e.appKey),
      );
    }
    state = state.copyWith(newAppPrompt: const NewInstalledAppPrompt([]));
  }

  void _mutateEntryInMemory(
    String appKey, {
    AllowedAppRule? rule,
    bool clearRule = false,
    String? categoryId,
    String? categorySource,
  }) {
    final nextAll = [
      for (final e in state.allEntries)
        if (e.app.appKey == appKey)
          ResolvedAllowedAppEntry(
            app: e.app,
            categoryId: categoryId ?? e.categoryId,
            categorySource: categorySource ?? e.categorySource,
            todayMinutes: e.todayMinutes,
            isSystemEssential: e.isSystemEssential,
            essentialReason: e.essentialReason,
            rule: clearRule ? null : (rule ?? e.rule),
            suggestionScore:
                (rule != null) ? 0.0 : e.suggestionScore,
            suggestionReason:
                (rule != null) ? null : e.suggestionReason,
            isSuggestionDismissed: e.isSuggestionDismissed,
          )
        else
          e,
    ];
    state = state.copyWith(allEntries: nextAll);
  }

  Future<void> _updateLocalRuleInState({
    required String appKey,
    required AllowedAppRule? rule,
    String? categoryId,
    String? categorySource,
    AllowedPresetKind? activePreset,
  }) async {
    _mutateEntryInMemory(
      appKey,
      rule: rule,
      clearRule: rule == null,
      categoryId: categoryId,
      categorySource: categorySource,
    );
    if (activePreset != null) {
      state = state.copyWith(activePreset: activePreset);
    }
    await _recomputeVisible();
  }

  Future<void> _syncSnapshotSafe(DateTime now) async {
    try {
      await EnforcementSnapshotService.buildAndSyncSnapshot(
        prefs: prefs,
        db: db,
        bridge: bridge,
        now: now,
      );
    } catch (_) {}
  }

  AllowedPresetKind _loadSavedPreset() {
    final raw = prefs.getString(AllowedAppsPolicy.kActivePresetPref);
    return AllowedPresetKind.values.firstWhere(
      (p) => p.code == raw,
      orElse: () => AllowedPresetKind.essentialsOnly,
    );
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _packageSub?.cancel();
    super.dispose();
  }
}

/// Helper clamping row height proportionally for 1.5x text scale without clipping.
double computeAllowedRowExtent(double textScaleFactor) {
  final scale = math.max(1.0, math.min(1.6, textScaleFactor));
  return (92.0 * scale).ceilToDouble();
}
