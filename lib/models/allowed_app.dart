import 'dart:typed_data';

/// Effective allowance mode for an entry in the `allowed_apps` table.
enum AllowedAppMode {
  always('always'),
  focusOnly('focus_only'),
  dailyAllowance('daily_allowance');

  final String code;
  const AllowedAppMode(this.code);

  static AllowedAppMode fromCode(String? raw) {
    return switch (raw) {
      'focus_only' => AllowedAppMode.focusOnly,
      'daily_allowance' => AllowedAppMode.dailyAllowance,
      _ => AllowedAppMode.always,
    };
  }
}

/// Origin of an entry in `allowed_apps`.
enum AllowedAppSource {
  system('system'),
  defaultEssential('default'),
  preset('preset'),
  suggested('suggested'),
  user('user');

  final String code;
  const AllowedAppSource(this.code);

  static AllowedAppSource fromCode(String? raw) {
    return switch (raw) {
      'system' => AllowedAppSource.system,
      'default' => AllowedAppSource.defaultEssential,
      'preset' => AllowedAppSource.preset,
      'suggested' => AllowedAppSource.suggested,
      _ => AllowedAppSource.user,
    };
  }

  String get badgeLabel => switch (this) {
        AllowedAppSource.system => 'System',
        AllowedAppSource.defaultEssential => 'Default',
        AllowedAppSource.preset => 'Preset',
        AllowedAppSource.suggested => 'Suggested',
        AllowedAppSource.user => 'You',
      };
}

/// Built-in presets available on the Allowed Apps screen.
enum AllowedPresetKind {
  essentialsOnly('essentials_only', 'Essentials only'),
  study('study', 'Study'),
  work('work', 'Work'),
  custom('custom', 'Custom');

  final String code;
  final String label;
  const AllowedPresetKind(this.code, this.label);
}

/// Filter chips for the Allowed Apps catalog.
enum AllowedFilterOption {
  all('all', 'All'),
  allowed('allowed', 'Allowed'),
  notAllowed('not_allowed', 'Not allowed'),
  suggested('suggested', 'Suggested'),
  recentlyUsed('recently_used', 'Recently used'),
  recentlyInstalled('recently_installed', 'Recently installed'),
  financial('financial', 'Financial & Banking'),
  deepWork('deep_work', 'Deep Work'),
  learning('learning', 'Learning'),
  utility('utility', 'Utility'),
  social('social', 'Social'),
  entertainment('entertainment', 'Entertainment');

  final String code;
  final String label;
  const AllowedFilterOption(this.code, this.label);
}

/// Sort modes for the Allowed Apps catalog.
enum AllowedSortMode {
  name('name', 'Name'),
  mostUsed('most_used', 'Most used'),
  recentlyInstalled('recently_installed', 'Recently installed'),
  category('category', 'Category');

  final String code;
  final String label;
  const AllowedSortMode(this.code, this.label);
}

/// Android OS default role packages resolved natively.
class OsRoleHoldersInfo {
  final Set<String> dialerPackages;
  final Set<String> smsPackages;
  final Set<String> browserPackages;
  final Set<String> launcherPackages;

  const OsRoleHoldersInfo({
    this.dialerPackages = const {},
    this.smsPackages = const {},
    this.browserPackages = const {},
    this.launcherPackages = const {},
  });

  factory OsRoleHoldersInfo.fromMap(Map<dynamic, dynamic>? raw) {
    if (raw == null) return const OsRoleHoldersInfo();
    Set<String> readSet(String key) {
      final list = raw[key];
      if (list is! List) return const {};
      return list.map((e) => e.toString().trim()).where((e) => e.isNotEmpty).toSet();
    }

    return OsRoleHoldersInfo(
      dialerPackages: readSet('dialerPackages'),
      smsPackages: readSet('smsPackages'),
      browserPackages: readSet('browserPackages'),
      launcherPackages: readSet('launcherPackages'),
    );
  }
}

/// Metadata for a launchable app reported by Kotlin [InstalledAppInspector].
class InstalledAppInfo {
  final String appKey;
  final String packageId;
  final String appLabel;
  final int osCategory;
  final bool isSystem;
  final int installTimeMs;
  final int lastTimeUsedMs;
  final int userSerial;
  final bool isWorkProfile;
  final bool isDefaultDialer;
  final bool isDefaultSms;
  final bool isDefaultBrowser;
  final bool isDefaultLauncher;

  const InstalledAppInfo({
    String? appKey,
    required this.packageId,
    required this.appLabel,
    this.osCategory = -1,
    this.isSystem = false,
    this.installTimeMs = 0,
    this.lastTimeUsedMs = 0,
    this.userSerial = 0,
    this.isWorkProfile = false,
    this.isDefaultDialer = false,
    this.isDefaultSms = false,
    this.isDefaultBrowser = false,
    this.isDefaultLauncher = false,
  }) : appKey = appKey ?? packageId;

  factory InstalledAppInfo.fromMap(Map<dynamic, dynamic> m) {
    final pkg = (m['packageId'] as String? ?? '').trim();
    final serial = (m['userSerial'] as num?)?.toInt() ?? 0;
    final key = (m['appKey'] as String?)?.trim();
    return InstalledAppInfo(
      appKey: (key != null && key.isNotEmpty)
          ? key
          : (serial > 0 ? '$pkg#u$serial' : pkg),
      packageId: pkg,
      appLabel: (m['appLabel'] as String?)?.trim().isNotEmpty == true
          ? (m['appLabel'] as String).trim()
          : pkg,
      osCategory: (m['osCategory'] as num?)?.toInt() ?? -1,
      isSystem: m['isSystem'] as bool? ?? false,
      installTimeMs: (m['installTimeMs'] as num?)?.toInt() ?? 0,
      lastTimeUsedMs: (m['lastTimeUsedMs'] as num?)?.toInt() ?? 0,
      userSerial: serial,
      isWorkProfile: m['isWorkProfile'] as bool? ?? false,
      isDefaultDialer: m['isDefaultDialer'] as bool? ?? false,
      isDefaultSms: m['isDefaultSms'] as bool? ?? false,
      isDefaultBrowser: m['isDefaultBrowser'] as bool? ?? false,
      isDefaultLauncher: m['isDefaultLauncher'] as bool? ?? false,
    );
  }

  Map<String, dynamic> toJson() => {
        'appKey': appKey,
        'packageId': packageId,
        'appLabel': appLabel,
        'osCategory': osCategory,
        'isSystem': isSystem,
        'installTimeMs': installTimeMs,
        'lastTimeUsedMs': lastTimeUsedMs,
        'userSerial': userSerial,
        'isWorkProfile': isWorkProfile,
        'isDefaultDialer': isDefaultDialer,
        'isDefaultSms': isDefaultSms,
        'isDefaultBrowser': isDefaultBrowser,
        'isDefaultLauncher': isDefaultLauncher,
      };
}

/// Persisted SQLite `allowed_apps` record.
class AllowedAppRule {
  final String packageId;
  final AllowedAppMode mode;
  final AllowedAppSource source;
  final String reason;
  final bool excludeFromBudget;
  final int? dailyAllowanceMinutes;
  final bool focusOnly;
  final int effectiveFromMs;
  final int createdAtMs;
  final int updatedAtMs;

  const AllowedAppRule({
    required this.packageId,
    this.mode = AllowedAppMode.always,
    this.source = AllowedAppSource.user,
    this.reason = '',
    this.excludeFromBudget = false,
    this.dailyAllowanceMinutes,
    this.focusOnly = false,
    this.effectiveFromMs = 0,
    required this.createdAtMs,
    required this.updatedAtMs,
  });

  bool get isLockedSystem => source == AllowedAppSource.system;

  bool isActiveAt(int nowMs) => effectiveFromMs <= nowMs;

  bool isPendingAt(int nowMs) => effectiveFromMs > nowMs;

  AllowedAppRule copyWith({
    String? packageId,
    AllowedAppMode? mode,
    AllowedAppSource? source,
    String? reason,
    bool? excludeFromBudget,
    int? Function()? dailyAllowanceMinutes,
    bool? focusOnly,
    int? effectiveFromMs,
    int? createdAtMs,
    int? updatedAtMs,
  }) {
    final nextMode = mode ?? this.mode;
    return AllowedAppRule(
      packageId: packageId ?? this.packageId,
      mode: nextMode,
      source: source ?? this.source,
      reason: reason ?? this.reason,
      excludeFromBudget: excludeFromBudget ?? this.excludeFromBudget,
      dailyAllowanceMinutes: dailyAllowanceMinutes != null
          ? dailyAllowanceMinutes()
          : this.dailyAllowanceMinutes,
      focusOnly: focusOnly ?? (nextMode == AllowedAppMode.focusOnly),
      effectiveFromMs: effectiveFromMs ?? this.effectiveFromMs,
      createdAtMs: createdAtMs ?? this.createdAtMs,
      updatedAtMs: updatedAtMs ?? this.updatedAtMs,
    );
  }

  Map<String, dynamic> toDbMap() => {
        'package_id': packageId,
        'mode': mode.code,
        'source': source.code,
        'reason': reason,
        'exclude_from_budget': excludeFromBudget ? 1 : 0,
        'daily_allowance_minutes': dailyAllowanceMinutes,
        'focus_only': (focusOnly || mode == AllowedAppMode.focusOnly) ? 1 : 0,
        'effective_from': effectiveFromMs,
        'created_at': createdAtMs,
        'updated_at': updatedAtMs,
      };

  factory AllowedAppRule.fromDbMap(Map<String, dynamic> row) {
    final mode = AllowedAppMode.fromCode(row['mode']?.toString());
    final focusInt = (row['focus_only'] as num?)?.toInt() ?? 0;
    return AllowedAppRule(
      packageId: (row['package_id'] ?? '').toString(),
      mode: mode,
      source: AllowedAppSource.fromCode(row['source']?.toString()),
      reason: (row['reason'] ?? '').toString(),
      excludeFromBudget: ((row['exclude_from_budget'] as num?)?.toInt() ?? 0) == 1,
      dailyAllowanceMinutes: (row['daily_allowance_minutes'] as num?)?.toInt(),
      focusOnly: focusInt == 1 || mode == AllowedAppMode.focusOnly,
      effectiveFromMs: (row['effective_from'] as num?)?.toInt() ?? 0,
      createdAtMs: (row['created_at'] as num?)?.toInt() ?? 0,
      updatedAtMs: (row['updated_at'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, dynamic> toSnapshotJson() => {
        'packageId': packageId,
        'mode': mode.code,
        'effectiveFromMs': effectiveFromMs,
        'dailyAllowanceMinutes': dailyAllowanceMinutes,
        'focusOnly': focusOnly || mode == AllowedAppMode.focusOnly,
        'excludeFromBudget': excludeFromBudget,
      };
}

/// Denormalized row model consumed by the Allowed Apps UI after off-isolate ranking/filtering.
class ResolvedAllowedAppEntry {
  final InstalledAppInfo app;
  final String categoryId;
  final String categorySource;
  final int todayMinutes;
  final bool isSystemEssential;
  final bool isFinancial;
  final String? essentialReason;
  final AllowedAppRule? rule;
  final double suggestionScore;
  final String? suggestionReason;
  final bool isSuggestionDismissed;

  const ResolvedAllowedAppEntry({
    required this.app,
    required this.categoryId,
    required this.categorySource,
    this.todayMinutes = 0,
    this.isSystemEssential = false,
    this.isFinancial = false,
    this.essentialReason,
    this.rule,
    this.suggestionScore = 0.0,
    this.suggestionReason,
    this.isSuggestionDismissed = false,
  });

  bool get isAllowed => isSystemEssential || rule != null;

  bool get isSuggested =>
      !isAllowed && !isSuggestionDismissed && suggestionScore > 0;

  String get displayReason =>
      essentialReason ??
      (rule?.reason.isNotEmpty == true ? rule!.reason : (suggestionReason ?? ''));
}

/// Batched new-app prompt payload shown once when unknown apps are installed.
class NewInstalledAppPrompt {
  final List<InstalledAppInfo> apps;

  const NewInstalledAppPrompt(this.apps);
  bool get isEmpty => apps.isEmpty;
}

/// Preview diff produced before applying a preset on Allowed Apps.
class AllowedPresetPreview {
  final AllowedPresetKind preset;
  final List<ResolvedAllowedAppEntry> toAddImmediate;
  final List<ResolvedAllowedAppEntry> toAddDelayed;
  final List<ResolvedAllowedAppEntry> toRemove;

  const AllowedPresetPreview({
    required this.preset,
    required this.toAddImmediate,
    required this.toAddDelayed,
    required this.toRemove,
  });

  bool get isEmpty =>
      toAddImmediate.isEmpty && toAddDelayed.isEmpty && toRemove.isEmpty;

  int get totalAddCount => toAddImmediate.length + toAddDelayed.length;
}

/// Loaded native-side state + cached icons reference bundle.
typedef LoadedAppIconsMap = Map<String, Uint8List>;
