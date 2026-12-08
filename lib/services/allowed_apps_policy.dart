import 'dart:convert';
import '../models/allowed_app.dart';

/// Single central policy service & constants for Allowed Apps anti-bypass rules,
/// search/filter/sort (off-UI-isolate safe), presets diffing, and suggestion ranking.
class AllowedAppsPolicy {
  AllowedAppsPolicy._();

  /// Single constant controlling which categories require a confirmation dialog
  /// and cooldown delay when adding an app to the Allowed Apps list.
  ///
  /// Utility, Learning, and Deep Work take effect immediately; Social and
  /// Entertainment wait for [kUnlockedAllowCooldown] (or next local midnight
  /// when today's budget is already committed).
  static const Set<String> kEnforcedCooldownCategories = {
    'social',
    'entertainment',
  };

  /// Cooldown duration applied when allowing a Social or Entertainment app
  /// while today's budget is still unlocked (not yet committed).
  static const Duration kUnlockedAllowCooldown = Duration(minutes: 15);

  /// Window within which a previously allowed app restored after uninstall keeps
  /// its configuration (and any non-expired cooldown timestamp).
  static const Duration kUninstallRestoreWindow = Duration(days: 30);

  /// Duration a dismissed smart suggestion remains suppressed.
  static const Duration kSuggestionDismissWindow = Duration(days: 30);

  /// Recently used / recently installed filter thresholds.
  static const Duration kRecentlyUsedWindow = Duration(days: 2);
  static const Duration kRecentlyInstalledWindow = Duration(days: 14);

  /// SharedPreferences keys used cleanly by Allowed Apps.
  static const String kAllowedDefaultsVersion = 'allowed_defaults_version';
  static const String kFinancialDefaultsVersion = 'allowed_financial_defaults_v';
  static const String kUserRemovedPackages = 'allowed_user_removed_v1';
  static const String kKnownInstalledPackages = 'allowed_known_packages_v1';
  static const String kPromptedNewPackages = 'allowed_prompted_new_apps_v1';
  static const String kActivePresetPref = 'allowed_active_preset_v1';

  static bool requiresAllowCooldown(String categoryId) =>
      kEnforcedCooldownCategories.contains(categoryId);

  static DateTime nextLocalMidnight(DateTime now) {
    final local = now.toLocal();
    return DateTime(local.year, local.month, local.day + 1);
  }

  /// Computes `effective_from` epoch milliseconds for adding/updating an allow
  /// rule. Returns `0` when the rule applies immediately.
  static int computeEffectiveFromMs({
    required String categoryId,
    required bool isBudgetCommittedToday,
    required DateTime now,
    bool isRemoval = false,
    bool isSystemEssential = false,
  }) {
    if (isRemoval || isSystemEssential || !requiresAllowCooldown(categoryId)) {
      return 0;
    }
    if (isBudgetCommittedToday) {
      return nextLocalMidnight(now).millisecondsSinceEpoch;
    }
    return now.add(kUnlockedAllowCooldown).millisecondsSinceEpoch;
  }

  static String describeCooldown({
    required String categoryId,
    required bool isBudgetCommittedToday,
    required DateTime now,
  }) {
    if (!requiresAllowCooldown(categoryId)) {
      return 'Takes effect immediately.';
    }
    if (isBudgetCommittedToday) {
      final midnight = nextLocalMidnight(now);
      final dayLabel =
          '${midnight.year}-${midnight.month.toString().padLeft(2, '0')}-${midnight.day.toString().padLeft(2, '0')} 12:00 AM';
      return 'Today\'s budget is committed. To keep Allowed Apps from bypassing your limit, this change takes effect at next local midnight ($dayLabel).';
    }
    return 'Social and Entertainment apps require a ${kUnlockedAllowCooldown.inMinutes}-minute cooldown before becoming exempt so impulses pass cleanly.';
  }

  /// Strips Latin accents/diacritics and lowercases text cleanly without external deps.
  static String foldDiacritics(String input) {
    if (input.isEmpty) return '';
    final lower = input.toLowerCase();
    final sb = StringBuffer();
    for (final rune in lower.runes) {
      sb.write(_foldRune(rune));
    }
    return sb.toString();
  }

  static String _foldRune(int rune) {
    return switch (rune) {
      0x00E0 || 0x00E1 || 0x00E2 || 0x00E3 || 0x00E4 || 0x00E5 || 0x0101 || 0x0103 || 0x0105 => 'a',
      0x00E7 || 0x0107 || 0x0109 || 0x010B || 0x010D => 'c',
      0x010F || 0x0111 => 'd',
      0x00E8 || 0x00E9 || 0x00EA || 0x00EB || 0x0113 || 0x0115 || 0x0117 || 0x0119 || 0x011B => 'e',
      0x011D || 0x011F || 0x0121 || 0x0123 => 'g',
      0x0125 || 0x0127 => 'h',
      0x00EC || 0x00ED || 0x00EE || 0x00EF || 0x0129 || 0x012B || 0x012D || 0x012F || 0x0131 => 'i',
      0x0135 => 'j',
      0x0137 || 0x0138 => 'k',
      0x013A || 0x013C || 0x013E || 0x0140 || 0x0142 => 'l',
      0x00F1 || 0x0144 || 0x0146 || 0x0148 => 'n',
      0x00F2 || 0x00F3 || 0x00F4 || 0x00F5 || 0x00F6 || 0x00F8 || 0x014D || 0x014F || 0x0151 => 'o',
      0x0155 || 0x0157 || 0x0159 => 'r',
      0x015B || 0x015D || 0x015F || 0x0161 || 0x00DF => 's',
      0x0163 || 0x0165 || 0x0167 => 't',
      0x00F9 || 0x00FA || 0x00FB || 0x00FC || 0x0169 || 0x016B || 0x016D || 0x016F || 0x0171 || 0x0173 => 'u',
      0x0175 => 'w',
      0x00FD || 0x00FF || 0x0177 => 'y',
      0x017A || 0x017C || 0x017E => 'z',
      _ => String.fromCharCode(rune),
    };
  }

  static final RegExp _wordSplitRe = RegExp(r'[\s._\-/]+');

  /// Case/diacritic-insensitive prefix & word match across app label and package ID.
  static bool matchesSearch(ResolvedAllowedAppEntry entry, String query) {
    final normQuery = foldDiacritics(query).trim();
    if (normQuery.isEmpty) return true;

    final queryTokens = normQuery
        .split(_wordSplitRe)
        .where((t) => t.isNotEmpty)
        .toList();
    if (queryTokens.isEmpty) return true;

    final normLabel = foldDiacritics(entry.app.appLabel);
    final normPkg = foldDiacritics(entry.app.packageId);
    final labelWords = normLabel
        .split(_wordSplitRe)
        .where((w) => w.isNotEmpty)
        .toList();
    final pkgWords = normPkg
        .split(_wordSplitRe)
        .where((w) => w.isNotEmpty)
        .toList();

    for (final tok in queryTokens) {
      final matched = normLabel.startsWith(tok) ||
          labelWords.any((w) => w.startsWith(tok)) ||
          pkgWords.any((s) => s.startsWith(tok));
      if (!matched) return false;
    }
    return true;
  }

  static bool matchesFilter(
    ResolvedAllowedAppEntry entry,
    AllowedFilterOption filter, {
    required int nowMs,
    bool showSystemApps = true,
  }) {
    if (!showSystemApps && entry.app.isSystem) {
      return false;
    }
    return switch (filter) {
      AllowedFilterOption.all => true,
      AllowedFilterOption.allowed => entry.isAllowed,
      AllowedFilterOption.notAllowed => !entry.isAllowed,
      AllowedFilterOption.suggested => entry.isSuggested,
      AllowedFilterOption.recentlyUsed =>
        entry.todayMinutes > 0 ||
            (entry.app.lastTimeUsedMs > 0 &&
                entry.app.lastTimeUsedMs >=
                    nowMs - kRecentlyUsedWindow.inMilliseconds),
      AllowedFilterOption.recentlyInstalled =>
        !entry.app.isSystem &&
            entry.app.installTimeMs > 0 &&
            entry.app.installTimeMs >=
                nowMs - kRecentlyInstalledWindow.inMilliseconds,
      AllowedFilterOption.financial => entry.isFinancial,
      AllowedFilterOption.deepWork => entry.categoryId == 'deep_work',
      AllowedFilterOption.learning => entry.categoryId == 'learning',
      AllowedFilterOption.utility => entry.categoryId == 'utility',
      AllowedFilterOption.social => entry.categoryId == 'social',
      AllowedFilterOption.entertainment => entry.categoryId == 'entertainment',
    };
  }

  static const List<String> _categoryOrder = [
    'deep_work',
    'learning',
    'utility',
    'social',
    'entertainment',
  ];

  static int compareEntries(
    ResolvedAllowedAppEntry a,
    ResolvedAllowedAppEntry b,
    AllowedSortMode sortMode,
  ) {
    int cmpName() => foldDiacritics(a.app.appLabel)
        .compareTo(foldDiacritics(b.app.appLabel));

    final primary = switch (sortMode) {
      AllowedSortMode.name => cmpName(),
      AllowedSortMode.mostUsed => b.todayMinutes != a.todayMinutes
          ? b.todayMinutes.compareTo(a.todayMinutes)
          : b.app.lastTimeUsedMs.compareTo(a.app.lastTimeUsedMs),
      AllowedSortMode.recentlyInstalled =>
        b.app.installTimeMs.compareTo(a.app.installTimeMs),
      AllowedSortMode.category => _categoryOrder
          .indexOf(a.categoryId)
          .compareTo(_categoryOrder.indexOf(b.categoryId)),
    };
    if (primary != 0) return primary;
    final byName = cmpName();
    if (byName != 0) return byName;
    final bySerial = a.app.userSerial.compareTo(b.app.userSerial);
    if (bySerial != 0) return bySerial;
    return a.app.appKey.compareTo(b.app.appKey);
  }

  /// Pure function safe for `compute()`: filters and sorts [entries] off UI isolate.
  static List<ResolvedAllowedAppEntry> filterAndSortEntries({
    required List<ResolvedAllowedAppEntry> entries,
    required String query,
    required AllowedFilterOption filter,
    required AllowedSortMode sortMode,
    required bool showSystemApps,
    required int nowMs,
  }) {
    final filtered = <ResolvedAllowedAppEntry>[];
    for (final entry in entries) {
      if (!matchesFilter(
        entry,
        filter,
        nowMs: nowMs,
        showSystemApps: showSystemApps,
      )) {
        continue;
      }
      if (!matchesSearch(entry, query)) continue;
      filtered.add(entry);
    }
    filtered.sort((a, b) => compareEntries(a, b, sortMode));
    return filtered;
  }

  /// Serialize-friendly isolate entrypoint for filtering/sorting indices cleanly.
  static List<int> filterAndSortIndicesIsolate(Map<String, dynamic> payload) {
    final rows = (payload['rows'] as List).cast<Map<String, dynamic>>();
    final query = payload['query'] as String? ?? '';
    final filterCode = payload['filter'] as String? ?? 'all';
    final sortCode = payload['sort'] as String? ?? 'name';
    final showSystem = payload['showSystemApps'] as bool? ?? true;
    final nowMs = (payload['nowMs'] as num?)?.toInt() ??
        DateTime.now().millisecondsSinceEpoch;

    final filter = AllowedFilterOption.values.firstWhere(
      (f) => f.code == filterCode,
      orElse: () => AllowedFilterOption.all,
    );
    final sort = AllowedSortMode.values.firstWhere(
      (s) => s.code == sortCode,
      orElse: () => AllowedSortMode.name,
    );

    final wrapped = <({int idx, ResolvedAllowedAppEntry entry})>[];
    for (int i = 0; i < rows.length; i++) {
      final r = rows[i];
      final entry = ResolvedAllowedAppEntry(
        app: InstalledAppInfo(
          appKey: r['appKey'] as String? ?? '',
          packageId: r['packageId'] as String? ?? '',
          appLabel: r['appLabel'] as String? ?? '',
          osCategory: (r['osCategory'] as num?)?.toInt() ?? -1,
          isSystem: r['isSystem'] as bool? ?? false,
          installTimeMs: (r['installTimeMs'] as num?)?.toInt() ?? 0,
          lastTimeUsedMs: (r['lastTimeUsedMs'] as num?)?.toInt() ?? 0,
          userSerial: (r['userSerial'] as num?)?.toInt() ?? 0,
          isWorkProfile: r['isWorkProfile'] as bool? ?? false,
        ),
        categoryId: r['categoryId'] as String? ?? 'utility',
        categorySource: r['categorySource'] as String? ?? 'heuristic',
        todayMinutes: (r['todayMinutes'] as num?)?.toInt() ?? 0,
        isSystemEssential: r['isSystemEssential'] as bool? ?? false,
        isFinancial: r['isFinancial'] as bool? ?? false,
        rule: (r['hasRule'] as bool? ?? false)
            ? AllowedAppRule(
                packageId: r['appKey'] as String? ?? '',
                createdAtMs: 0,
                updatedAtMs: 0,
              )
            : null,
        suggestionScore: (r['suggestionScore'] as num?)?.toDouble() ?? 0.0,
        isSuggestionDismissed: r['isDismissed'] as bool? ?? false,
      );
      if (!matchesFilter(entry, filter, nowMs: nowMs, showSystemApps: showSystem)) {
        continue;
      }
      if (!matchesSearch(entry, query)) continue;
      wrapped.add((idx: i, entry: entry));
    }

    wrapped.sort((a, b) => compareEntries(a.entry, b.entry, sort));
    return wrapped.map((w) => w.idx).toList(growable: false);
  }

  /// Rank smart suggestions based on usage evidence, focus-session participation,
  /// productive/utility categories, zero overdrawn involvement, and 30d dismissals.
  static ({double score, String? reason}) scoreSuggestion({
    required String packageId,
    required String categoryId,
    required int todayMinutes,
    required bool isAllowed,
    required bool isSystemEssential,
    required Set<String> focusSessionPackages,
    required Set<String> overdrawnPackages,
    required int? dismissedAtMs,
    required int nowMs,
  }) {
    if (isAllowed || isSystemEssential) {
      return (score: 0.0, reason: null);
    }
    if (dismissedAtMs != null &&
        nowMs - dismissedAtMs < kSuggestionDismissWindow.inMilliseconds) {
      return (score: 0.0, reason: null);
    }
    if (requiresAllowCooldown(categoryId) ||
        overdrawnPackages.contains(packageId)) {
      return (score: 0.0, reason: null);
    }

    final inFocus = focusSessionPackages.contains(packageId);
    final highDailyUse = todayMinutes >= 15;
    if (!inFocus && !highDailyUse) {
      return (score: 0.0, reason: null);
    }

    double score = 0.0;
    final parts = <String>[];
    if (inFocus) {
      score += 45.0;
      parts.add('Used in Focus sessions');
    }
    if (highDailyUse) {
      score += (todayMinutes.clamp(15, 120)).toDouble();
      parts.add('High daily use (${todayMinutes}m)');
    }
    if (categoryId == 'deep_work' || categoryId == 'learning') {
      score += 20.0;
      parts.add(categoryId == 'deep_work' ? 'Deep Work' : 'Learning');
    } else if (categoryId == 'utility') {
      score += 8.0;
      parts.add('Utility');
    }
    parts.add('no overdrawn history');

    return (score: score, reason: parts.join(' · '));
  }

  /// Computes a preview diff of adds (immediate vs cooldown/midnight) and
  /// removals before applying a preset. Never modifies locked `'system'` apps.
  static AllowedPresetPreview computePresetDiff({
    required AllowedPresetKind preset,
    required List<ResolvedAllowedAppEntry> catalog,
    required Set<String> defaultEssentialKeys,
    required Set<String> communicationPackages,
  }) {
    if (preset == AllowedPresetKind.custom) {
      return AllowedPresetPreview(
        preset: preset,
        toAddImmediate: const [],
        toAddDelayed: const [],
        toRemove: const [],
      );
    }

    final toAddImmediate = <ResolvedAllowedAppEntry>[];
    final toAddDelayed = <ResolvedAllowedAppEntry>[];
    final toRemove = <ResolvedAllowedAppEntry>[];

    for (final entry in catalog) {
      if (entry.isSystemEssential || entry.rule?.isLockedSystem == true) {
        continue;
      }

      final appKey = entry.app.appKey;
      final pkg = entry.app.packageId;
      final inDefaults = defaultEssentialKeys.contains(appKey) ||
          defaultEssentialKeys.contains(pkg);

      final bool desiredAllowed = switch (preset) {
        AllowedPresetKind.essentialsOnly => inDefaults,
        AllowedPresetKind.study =>
          inDefaults ||
              entry.categoryId == 'learning' ||
              entry.categoryId == 'deep_work',
        AllowedPresetKind.work =>
          inDefaults ||
              entry.categoryId == 'deep_work' ||
              communicationPackages.contains(pkg),
        AllowedPresetKind.custom => entry.isAllowed,
      };

      final currentlyAllowed = entry.rule != null;
      if (desiredAllowed && !currentlyAllowed) {
        if (requiresAllowCooldown(entry.categoryId)) {
          toAddDelayed.add(entry);
        } else {
          toAddImmediate.add(entry);
        }
      } else if (!desiredAllowed && currentlyAllowed) {
        toRemove.add(entry);
      }
    }

    return AllowedPresetPreview(
      preset: preset,
      toAddImmediate: toAddImmediate,
      toAddDelayed: toAddDelayed,
      toRemove: toRemove,
    );
  }

  /// Parses JSON string lists stored in SharedPreferences safely.
  static Set<String> decodeStringSet(String? raw) {
    if (raw == null || raw.isEmpty) return <String>{};
    try {
      final list = jsonDecode(raw);
      if (list is List) {
        return list.map((e) => e.toString()).where((e) => e.isNotEmpty).toSet();
      }
    } catch (_) {}
    return <String>{};
  }
}
