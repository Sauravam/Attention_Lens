import 'dart:convert';
import 'package:flutter/services.dart' show rootBundle;
import 'package:shared_preferences/shared_preferences.dart';
import '../models/allowed_app.dart';
import 'allowed_apps_policy.dart';
import 'budget_rules_service.dart';
import 'financial_apps_service.dart';
import 'local_db_service.dart';

class EssentialRuleGroup {
  final String group;
  final String reason;
  final Set<String> exactPackages;
  final List<RegExp> patterns;

  EssentialRuleGroup({
    required this.group,
    required this.reason,
    required this.exactPackages,
    required List<String> rawPatterns,
  }) : patterns = [
          for (final p in rawPatterns)
            if (p.isNotEmpty) RegExp(p, caseSensitive: false),
        ];

  bool matches(String packageId) {
    if (exactPackages.contains(packageId)) return true;
    final base = _stripProfileSuffix(packageId);
    if (exactPackages.contains(base)) return true;
    return patterns.any((re) => re.hasMatch(base));
  }
}

String _stripProfileSuffix(String keyOrPkg) {
  final idx = keyOrPkg.indexOf('#u');
  return idx > 0 ? keyOrPkg.substring(0, idx) : keyOrPkg;
}

/// Parsed representation of `assets/allowed_defaults.json`.
class AllowedDefaultsCatalog {
  final int version;
  final List<EssentialRuleGroup> systemEssentials;
  final List<EssentialRuleGroup> defaults;
  final Set<String> presetCommunicationPackages;

  const AllowedDefaultsCatalog({
    required this.version,
    required this.systemEssentials,
    required this.defaults,
    required this.presetCommunicationPackages,
  });

  static const AllowedDefaultsCatalog empty = AllowedDefaultsCatalog(
    version: 1,
    systemEssentials: [],
    defaults: [],
    presetCommunicationPackages: {},
  );

  static Future<AllowedDefaultsCatalog> loadFromAsset([
    String path = 'assets/allowed_defaults.json',
  ]) async {
    final raw = await rootBundle.loadString(path);
    return AllowedDefaultsCatalog.fromJsonString(raw);
  }

  factory AllowedDefaultsCatalog.fromJsonString(String rawJson) {
    final root = jsonDecode(rawJson) as Map<String, dynamic>;
    final ver = (root['version'] as num?)?.toInt() ?? 1;

    List<EssentialRuleGroup> parseGroups(dynamic rawList, String groupKey) {
      if (rawList is! List) return const [];
      final out = <EssentialRuleGroup>[];
      for (final item in rawList.whereType<Map>()) {
        final pkgs = ((item['packages'] as List?) ?? const [])
            .map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty)
            .toSet();
        final pats = ((item['patterns'] as List?) ?? const [])
            .map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty)
            .toList();
        out.add(
          EssentialRuleGroup(
            group: (item[groupKey] ?? '').toString(),
            reason: (item['reason'] ?? '').toString(),
            exactPackages: pkgs,
            rawPatterns: pats,
          ),
        );
      }
      return out;
    }

    final commSet = ((root['preset_communication_packages'] as List?) ?? const [])
        .map((e) => e.toString().trim())
        .where((e) => e.isNotEmpty)
        .toSet();

    return AllowedDefaultsCatalog(
      version: ver,
      systemEssentials: parseGroups(root['system_essentials'], 'group'),
      defaults: parseGroups(root['defaults'], 'need'),
      presetCommunicationPackages: commSet,
    );
  }

  /// Resolves whether an app is an immutable locked system essential via
  /// curated packages/patterns OR Android's live Dialer/SMS/Launcher roles.
  ///
  /// Default browsers are intentionally NOT system-locked so browser content
  /// detection remains enforceable.
  ({bool isEssential, String? reason}) matchSystemEssential(
    String packageId, {
    OsRoleHoldersInfo roles = const OsRoleHoldersInfo(),
  }) {
    final base = _stripProfileSuffix(packageId);
    if (roles.dialerPackages.contains(base)) {
      return (isEssential: true, reason: 'Default Phone / Dialer role');
    }
    if (roles.smsPackages.contains(base)) {
      return (isEssential: true, reason: 'Default SMS role');
    }
    if (roles.launcherPackages.contains(base)) {
      return (isEssential: true, reason: 'Default Home / Launcher');
    }
    for (final group in systemEssentials) {
      if (group.matches(base)) {
        return (isEssential: true, reason: group.reason);
      }
    }
    return (isEssential: false, reason: null);
  }

  /// Matches removable essential defaults (Communication, Safety, Navigation,
  /// Finance, Health, Utilities, Education) for a package ID.
  String? matchDefaultReason(String packageId) {
    final base = _stripProfileSuffix(packageId);
    for (final group in defaults) {
      if (group.matches(base)) {
        return group.reason;
      }
    }
    return null;
  }
}

/// Result of reconciling installed apps, defaults, uninstall/reinstall restore,
/// and newly installed app notifications.
class AllowedAppsReconcileResult {
  final List<AllowedAppRule> rules;
  final NewInstalledAppPrompt newAppPrompt;
  final Set<String> restoredPackages;
  final Set<String> removedUninstalledPackages;

  const AllowedAppsReconcileResult({
    required this.rules,
    required this.newAppPrompt,
    this.restoredPackages = const {},
    this.removedUninstalledPackages = const {},
  });
}

/// Core business logic for resolving defaults, applying anti-bypass cooldowns,
/// tracking uninstall/reinstall restoration, and batched new-app prompts.
class AllowedAppsService {
  AllowedDefaultsCatalog _catalog;
  final FinancialAppsService financialService;

  AllowedAppsService({
    AllowedDefaultsCatalog? catalog,
    FinancialAppsService? financialService,
  })  : _catalog = catalog ?? AllowedDefaultsCatalog.empty,
        financialService = financialService ?? FinancialAppsService();

  AllowedDefaultsCatalog get catalog => _catalog;

  Future<void> ensureCatalogLoaded([
    String assetPath = 'assets/allowed_defaults.json',
  ]) async {
    if (_catalog.systemEssentials.isNotEmpty || _catalog.defaults.isNotEmpty) {
      return;
    }
    try {
      _catalog = await AllowedDefaultsCatalog.loadFromAsset(assetPath);
    } catch (_) {
      // Safe fallback in headless/mocked tests without bundled Flutter assets
    }
  }

  void setCatalogForTest(AllowedDefaultsCatalog catalog) {
    _catalog = catalog;
  }

  /// Synchronizes SQLite `allowed_apps`, migrates legacy allowlist prefs,
  /// removes uninstalled entries (stashing them for 30d restore), restores
  /// recently reinstalled apps, applies defaults safely for installed apps only
  /// without ever overriding prior user removals, and detects new unknown apps.
  Future<AllowedAppsReconcileResult> reconcileWithInstalledApps({
    required LocalDbService db,
    required SharedPreferences prefs,
    required List<InstalledAppInfo> installedApps,
    required OsRoleHoldersInfo roles,
    DateTime? now,
    bool promptForNewApps = true,
  }) async {
    await ensureCatalogLoaded();
    await financialService.ensureLoaded();
    final current = (now ?? DateTime.now()).toLocal();
    final nowMs = current.millisecondsSinceEpoch;

    await db.migrateLegacyAllowlistIfNeeded(prefs);

    final installedKeys = installedApps.map((a) => a.appKey).toSet();
    final installedByKey = {for (final a in installedApps) a.appKey: a};
    final knownPrev = AllowedAppsPolicy.decodeStringSet(
      prefs.getString(AllowedAppsPolicy.kKnownInstalledPackages),
    );
    final userRemoved = AllowedAppsPolicy.decodeStringSet(
      prefs.getString(AllowedAppsPolicy.kUserRemovedPackages),
    );
    final promptedSet = AllowedAppsPolicy.decodeStringSet(
      prefs.getString(AllowedAppsPolicy.kPromptedNewPackages),
    );

    final existingRules = await db.getAllowedApps();
    final rulesByPkg = {for (final r in existingRules) r.packageId: r};

    // 1. Handle uninstalled apps (only when we received a real non-empty install list)
    final removedUninstalled = <String>{};
    if (installedKeys.isNotEmpty) {
      for (final rule in existingRules) {
        if (rule.isLockedSystem) continue;
        final installedMatch = installedKeys.contains(rule.packageId) ||
            installedApps.any((a) => a.packageId == rule.packageId);
        if (!installedMatch) {
          await db.recordAllowedHistory(rule, userRemoved: false, nowMs: nowMs);
          await db.deleteAllowedApp(rule.packageId);
          rulesByPkg.remove(rule.packageId);
          removedUninstalled.add(rule.packageId);
        }
      }
    }

    // 2. Restore any apps reinstalled within 30 days (unless previously removed by user)
    final missingFromActive = installedKeys
        .where((k) => !rulesByPkg.containsKey(k))
        .toList();
    final restorable = await db.getRestorableHistoryWithinDays(
      missingFromActive,
      nowMs: nowMs,
      maxAgeDays: AllowedAppsPolicy.kUninstallRestoreWindow.inDays,
    );
    final restoredPackages = <String>{};
    final consumedHistory = <String>[];
    for (final item in restorable) {
      if (!item.userRemoved && !userRemoved.contains(item.rule.packageId)) {
        final restored = item.rule.copyWith(updatedAtMs: nowMs);
        await db.upsertAllowedApp(restored);
        rulesByPkg[restored.packageId] = restored;
        restoredPackages.add(restored.packageId);
      }
      consumedHistory.add(item.rule.packageId);
    }
    if (consumedHistory.isNotEmpty) {
      await db.deleteAllowedHistoryPackages(consumedHistory);
    }

    // 3. Apply defaults on first run, defaults version bump, or newly installed
    // defaults (only if installed & NEVER overriding a user removal/edit).
    final storedDefaultsVersion =
        prefs.getInt(AllowedAppsPolicy.kAllowedDefaultsVersion) ?? 0;
    final storedFinancialVersion =
        prefs.getInt(AllowedAppsPolicy.kFinancialDefaultsVersion) ?? 0;
    final isDefaultsBump = storedDefaultsVersion < _catalog.version;
    final isFinancialBump =
        storedFinancialVersion < financialService.catalog.version;
    final toInsert = <AllowedAppRule>[];

    for (final app in installedApps) {
      final key = app.appKey;
      final sysMatch = _catalog.matchSystemEssential(
        app.packageId,
        roles: roles,
      );
      if (sysMatch.isEssential) {
        final existing = rulesByPkg[key];
        if (existing == null || existing.source != AllowedAppSource.system) {
          final sysRule = AllowedAppRule(
            packageId: key,
            mode: AllowedAppMode.always,
            source: AllowedAppSource.system,
            reason: sysMatch.reason ?? 'System essential',
            excludeFromBudget: existing?.excludeFromBudget ?? false,
            dailyAllowanceMinutes: null,
            focusOnly: false,
            effectiveFromMs: 0,
            createdAtMs: existing?.createdAtMs ?? nowMs,
            updatedAtMs: nowMs,
          );
          toInsert.add(sysRule);
          rulesByPkg[key] = sysRule;
        }
        continue;
      }

      if (userRemoved.contains(key) || userRemoved.contains(app.packageId)) {
        continue;
      }

      final isFinancial = financialService.isFinancialPackage(
        app.packageId,
        appLabel: app.appLabel,
      );
      final defaultReason = _catalog.matchDefaultReason(app.packageId) ??
          (isFinancial
              ? financialService.reasonFor(
                  app.packageId,
                  appLabel: app.appLabel,
                )
              : null);
      if (defaultReason == null) continue;

      final existing = rulesByPkg[key];
      if (existing == null) {
        // Apply on first run / defaults version bump / financial catalog bump OR newly installed default
        final isNewInstall = knownPrev.isNotEmpty && !knownPrev.contains(key);
        if (isDefaultsBump ||
            (isFinancial && isFinancialBump) ||
            isNewInstall ||
            storedDefaultsVersion == 0) {
          final rule = AllowedAppRule(
            packageId: key,
            mode: AllowedAppMode.always,
            source: AllowedAppSource.defaultEssential,
            reason: defaultReason,
            excludeFromBudget: false,
            dailyAllowanceMinutes: null,
            focusOnly: false,
            effectiveFromMs: 0,
            createdAtMs: nowMs,
            updatedAtMs: nowMs,
          );
          toInsert.add(rule);
          rulesByPkg[key] = rule;
        }
      } else if ((isDefaultsBump || (isFinancial && isFinancialBump)) &&
          existing.source == AllowedAppSource.defaultEssential &&
          existing.reason != defaultReason) {
        final updated = existing.copyWith(
          reason: defaultReason,
          updatedAtMs: nowMs,
        );
        toInsert.add(updated);
        rulesByPkg[key] = updated;
      }
    }

    if (toInsert.isNotEmpty) {
      await db.upsertAllowedAppsBatch(toInsert);
    }
    if (isDefaultsBump) {
      await prefs.setInt(
        AllowedAppsPolicy.kAllowedDefaultsVersion,
        _catalog.version,
      );
    }
    if (isFinancialBump) {
      await prefs.setInt(
        AllowedAppsPolicy.kFinancialDefaultsVersion,
        financialService.catalog.version,
      );
    }

    // 4. Identify truly newly installed apps to show a batched one-time prompt
    final promptCandidates = <InstalledAppInfo>[];
    if (promptForNewApps && knownPrev.isNotEmpty && installedKeys.isNotEmpty) {
      for (final key in installedKeys) {
        if (knownPrev.contains(key) ||
            promptedSet.contains(key) ||
            restoredPackages.contains(key)) {
          continue;
        }
        final app = installedByKey[key];
        if (app == null || app.isSystem) continue;
        final rule = rulesByPkg[key];
        if (rule != null && rule.isLockedSystem) continue;
        promptCandidates.add(app);
      }
    }

    if (installedKeys.isNotEmpty) {
      final updatedKnown = {...knownPrev, ...installedKeys}
        ..removeAll(removedUninstalled);
      await prefs.setString(
        AllowedAppsPolicy.kKnownInstalledPackages,
        jsonEncode(updatedKnown.toList()..sort()),
      );
    }

    if (toInsert.isNotEmpty ||
        restoredPackages.isNotEmpty ||
        removedUninstalled.isNotEmpty) {
      await db.mirrorFlatAllowlistToPrefs(prefs);
    }

    final finalRules = await db.getAllowedApps();
    return AllowedAppsReconcileResult(
      rules: finalRules,
      newAppPrompt: NewInstalledAppPrompt(promptCandidates),
      restoredPackages: restoredPackages,
      removedUninstalledPackages: removedUninstalled,
    );
  }

  /// Marks any batched newly installed apps as prompted so we never nag twice.
  Future<void> markAppsPrompted(
    SharedPreferences prefs,
    Iterable<String> appKeys,
  ) async {
    final current = AllowedAppsPolicy.decodeStringSet(
      prefs.getString(AllowedAppsPolicy.kPromptedNewPackages),
    );
    current.addAll(appKeys);
    await prefs.setString(
      AllowedAppsPolicy.kPromptedNewPackages,
      jsonEncode(current.toList()..sort()),
    );
  }

  /// Allow or update an app rule while honoring the anti-bypass cooldown/midnight
  /// rule and Budget Lock commit state.
  Future<AllowedAppRule> allowApp({
    required LocalDbService db,
    required SharedPreferences prefs,
    required String packageKey,
    required String categoryId,
    AllowedAppMode mode = AllowedAppMode.always,
    AllowedAppSource source = AllowedAppSource.user,
    String? reason,
    bool excludeFromBudget = false,
    int? dailyAllowanceMinutes,
    bool isSystemEssential = false,
    DateTime? now,
    String? uid,
  }) async {
    final current = (now ?? DateTime.now()).toLocal();
    final nowMs = current.millisecondsSinceEpoch;
    final budgetSnap = BudgetRulesService.resolveSnapshotSync(
      prefs,
      now: current,
      uid: uid ?? prefs.getString(BudgetRulesService.kActiveBudgetUid),
    );

    final effectiveFrom = AllowedAppsPolicy.computeEffectiveFromMs(
      categoryId: categoryId,
      isBudgetCommittedToday: budgetSnap.isLockedToday,
      now: current,
      isRemoval: false,
      isSystemEssential: isSystemEssential || source == AllowedAppSource.system,
    );

    final rule = AllowedAppRule(
      packageId: packageKey,
      mode: mode,
      source: isSystemEssential ? AllowedAppSource.system : source,
      reason: reason ??
          (source == AllowedAppSource.suggested
              ? 'Accepted smart suggestion'
              : 'Added by you'),
      excludeFromBudget: excludeFromBudget,
      dailyAllowanceMinutes: mode == AllowedAppMode.dailyAllowance
          ? (dailyAllowanceMinutes ?? 30).clamp(1, 600)
          : null,
      focusOnly: mode == AllowedAppMode.focusOnly,
      effectiveFromMs: effectiveFrom,
      createdAtMs: nowMs,
      updatedAtMs: nowMs,
    );

    await db.upsertAllowedApp(rule);
    await db.clearSuggestionDismissal(packageKey);
    await _removeFromUserRemovedSet(prefs, packageKey);
    await db.mirrorFlatAllowlistToPrefs(prefs);
    return rule;
  }

  /// Immediately removes a non-system app from `allowed_apps` and records the
  /// explicit user removal so future default bumps never re-add it.
  Future<void> removeAllowedApp({
    required LocalDbService db,
    required SharedPreferences prefs,
    required AllowedAppRule existingRule,
    DateTime? now,
  }) async {
    if (existingRule.isLockedSystem) return;
    final nowMs = (now ?? DateTime.now()).millisecondsSinceEpoch;
    await db.recordAllowedHistory(existingRule, userRemoved: true, nowMs: nowMs);
    await db.deleteAllowedApp(existingRule.packageId);
    await _addToUserRemovedSet(prefs, existingRule.packageId);
    await db.mirrorFlatAllowlistToPrefs(prefs);
  }

  /// Restores an exact [AllowedAppRule] snapshot cleanly (for Undo snackbars).
  Future<void> restoreRuleSnapshot({
    required LocalDbService db,
    required SharedPreferences prefs,
    required AllowedAppRule? previousRule,
    required String packageKey,
  }) async {
    if (previousRule == null) {
      await db.deleteAllowedApp(packageKey);
    } else {
      await db.upsertAllowedApp(previousRule);
      await _removeFromUserRemovedSet(prefs, packageKey);
    }
    await db.mirrorFlatAllowlistToPrefs(prefs);
  }

  Future<void> _addToUserRemovedSet(
    SharedPreferences prefs,
    String packageKey,
  ) async {
    final set = AllowedAppsPolicy.decodeStringSet(
      prefs.getString(AllowedAppsPolicy.kUserRemovedPackages),
    );
    set.add(packageKey);
    await prefs.setString(
      AllowedAppsPolicy.kUserRemovedPackages,
      jsonEncode(set.toList()..sort()),
    );
  }

  Future<void> _removeFromUserRemovedSet(
    SharedPreferences prefs,
    String packageKey,
  ) async {
    final set = AllowedAppsPolicy.decodeStringSet(
      prefs.getString(AllowedAppsPolicy.kUserRemovedPackages),
    );
    if (set.remove(packageKey)) {
      await prefs.setString(
        AllowedAppsPolicy.kUserRemovedPackages,
        jsonEncode(set.toList()..sort()),
      );
    }
  }
}
