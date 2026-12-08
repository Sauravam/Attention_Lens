import 'dart:convert';
import 'package:flutter/widgets.dart' show WidgetsFlutterBinding, visibleForTesting;
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmanager/workmanager.dart';
import 'budget_rules_service.dart';
import 'enforcement_snapshot_service.dart';
import 'local_db_service.dart';
import 'protection_mode_service.dart';
import 'risk_prediction_service.dart';
import 'usage_aggregation_service.dart';
import '../models/burn_rate.dart';
import '../models/category.dart';
import '../theme/app_colors.dart';

// ── Task name constants ───────────────────────────────────────────────────────

/// Unique task name registered with Workmanager.
/// Changing this name invalidates existing scheduled tasks.
const _kUsageSyncTask = 'attentionLensUsageSync';

/// Input data key: JSON-encoded list of category budgets.
/// Passed by the foreground app at registration time so the background
/// task knows each category's allocation without Riverpod access.
const _kCategoryBudgetsKey = 'categoryBudgets';

// ── Top-level callback dispatcher ─────────────────────────────────────────────
//
// IMPORTANT: This function MUST be a top-level function (not a class method
// or closure). Workmanager requires it to run in an isolate separate from
// the main Flutter engine.
//
// It must call WidgetsFlutterBinding.ensureInitialized() because it starts
// its own Dart isolate without the normal Flutter engine initialization.

@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((taskName, inputData) async {
    try {
      switch (taskName) {
        case _kUsageSyncTask:
          await _runUsageSyncTask(inputData ?? {});
        default:
          // Unknown task — do nothing, return success to avoid retry storms.
          break;
      }
      return true; // Tell Workmanager the task succeeded
    } catch (e) {
      // Returning false causes Workmanager to retry with exponential back-off.
      return false;
    }
  });
}

// ── Core sync logic ───────────────────────────────────────────────────────────

/// Fetches real Android usage stats, writes them to SQLite, runs the EMA
/// risk engine, and fires a notification if any category is HIGH risk.
///
/// This runs without the Flutter widget tree — no BuildContext, no Riverpod.
/// All services are instantiated directly.
Future<void> _runUsageSyncTask(Map<String, dynamic> inputData) async {
  // ── 1. Read real usage from Android UsageStatsManager ────────────────────
  const channel = MethodChannel('com.attentionlens/usage_stats');

  final now = DateTime.now();
  final startOfDay = DateTime(now.year, now.month, now.day);

  List<Map<String, dynamic>> usageStats = [];
  try {
    final raw = await channel.invokeListMethod<Map>('getAppUsage', {
      'startTime': startOfDay.millisecondsSinceEpoch,
      'endTime': now.millisecondsSinceEpoch,
    });
    usageStats = raw?.map((m) => Map<String, dynamic>.from(m)).toList() ?? [];
  } catch (_) {
    // Permission not granted or channel unavailable — abort gracefully
    return;
  }

  if (usageStats.isEmpty) return;

  // ── 2. Read hourly buckets for burn-rate calculation ──────────────────────
  List<int> hourlyBuckets = List.filled(24, 0);
  try {
    final raw = await channel.invokeListMethod<int>('getHourlyBuckets');
    hourlyBuckets = raw ?? List.filled(24, 0);
  } catch (_) {
    // Non-fatal — burn rate will be zero
  }

  // ── 3. Load stored category corrections, content splits & allowlist rules ────
  final db = LocalDbService();
  final corrections = await db.getCorrections();
  final dateStr = BudgetRulesService.dateKey(startOfDay);

  SharedPreferences? prefs;
  try {
    WidgetsFlutterBinding.ensureInitialized();
    prefs = await SharedPreferences.getInstance();
  } catch (_) {}

  final protectionEnabled = prefs?.getBool('protection_master_enabled') ?? true;
  final contentAllowed =
      protectionEnabled && !(prefs?.getBool('content_detection_paused') ?? false);
  final rawSessions = contentAllowed
      ? await db.getContentSessionsForDate(dateStr)
      : const <Map<String, dynamic>>[];
  final storedSessions = [
    for (final r in rawSessions) StoredContentSession.fromDbRow(r),
  ];

  final nowMs = now.millisecondsSinceEpoch;
  final excludedPkgs = <String>{};
  try {
    final allowedRules = await db.getAllowedApps();
    for (final r in allowedRules) {
      if (r.excludeFromBudget && r.isActiveAt(nowMs)) {
        excludedPkgs.add(r.packageId);
      }
    }
  } catch (_) {}

  final appsByPackage = <String, AppMetadataInput>{};
  for (final stat in usageStats) {
    final packageId = stat['packageName'] as String? ?? '';
    final minutes = stat['durationMinutes'] as int? ?? 0;
    if (packageId.isEmpty || minutes <= 0) continue;

    final isCorrection = corrections.containsKey(packageId);
    final heuristicCat = _packageHeuristic(packageId);
    final categoryId = corrections[packageId] ?? heuristicCat ?? 'utility';
    final source = isCorrection
        ? 'user_correction'
        : (heuristicCat != null ? 'heuristic' : 'default_utility');
    final conf = isCorrection ? 1.0 : (heuristicCat != null ? 0.85 : 0.5);

    appsByPackage[packageId] = AppMetadataInput(
      packageId: packageId,
      appName: stat['appName'] as String? ?? packageId,
      totalMinutes: minutes,
      defaultCategory: categoryId,
      categorySource: source,
      categoryConfidence: conf,
      lastUsedAt: now,
    );
  }

  final focusBonus = await db.getFocusMinutesForDate(dateStr);
  final agg = UsageAggregationService.aggregateDay(
    dateStr: dateStr,
    appsByPackage: appsByPackage,
    contentSessions: storedSessions,
    focusMinutes: focusBonus,
    excludedFromBudgetPackages: excludedPkgs,
    contentDetectionEnabled: contentAllowed,
  );
  final pkgToCat = agg.packageCategories;
  final categoryMinutes = <String, int>{
    'deep_work': agg.categoryMinutesForBudget['deep_work'] ?? 0,
    'social': agg.categoryMinutesForBudget['social'] ?? 0,
    'learning': agg.categoryMinutesForBudget['learning'] ?? 0,
    'entertainment': agg.categoryMinutesForBudget['entertainment'] ?? 0,
    'utility': agg.categoryMinutesForBudget['utility'] ?? 0,
  };

  final appUsageRows = agg.flatEntries
      .map((e) => {
            LocalDbService.colPackageId: e.packageId,
            LocalDbService.colAppName: e.appName,
            LocalDbService.colCategory: e.categoryId,
            LocalDbService.colCategorySource: e.isContentSplit
                ? 'content_detection'
                : (appsByPackage[e.packageId]?.categorySource ?? 'heuristic'),
            LocalDbService.colConfidence: e.confidence ??
                (appsByPackage[e.packageId]?.categoryConfidence ?? 0.5),
            LocalDbService.colMinutesSpent: e.minutesSpent,
            LocalDbService.colIsContentSplit: e.isContentSplit ? 1 : 0,
            LocalDbService.colSplitSummary: e.splitSummary,
            LocalDbService.colLastUsedAt: now.toIso8601String(),
          })
      .toList();

  // ── 4. Persist daily & hourly usage to SQLite ──────────────────────────────
  await db.saveDailyUsage(dateStr, categoryMinutes);
  try {
    await db.saveDailyAppUsage(
      dateStr,
      appUsageRows,
      replaceForDate: true,
    );
  } catch (_) {}

  try {
    final rawHourly = await channel.invokeListMethod<Map>('getHourlyAppUsage', {
      'startTime': startOfDay.millisecondsSinceEpoch,
      'endTime': now.millisecondsSinceEpoch,
    });
    if (rawHourly != null && rawHourly.isNotEmpty) {
      final hourlyRows = <({int hour, String category, String packageId, int minutes})>[];
      for (final item in rawHourly) {
        final pkg = item['packageName'] as String? ?? '';
        final hour = (item['hour'] as num?)?.toInt() ?? -1;
        final mins = (item['minutes'] as num?)?.toInt() ?? 0;
        if (pkg.isEmpty || hour < 0 || hour > 23 || mins <= 0) continue;
        final cat = corrections[pkg] ?? _packageHeuristic(pkg) ?? 'utility';
        hourlyRows.add((hour: hour, category: cat, packageId: pkg, minutes: mins));
      }
      await db.saveHourlyUsage(dateStr, hourlyRows);
    }
  } catch (_) {}

  // ── 5. Compute burn rate from hourly buckets ───────────────────────────────
  final currentHour = now.hour;
  int recentMinutes = 0;
  final lookback = currentHour >= 2 ? 2 : currentHour;
  for (int h = currentHour - lookback; h < currentHour; h++) {
    if (h >= 0 && h < hourlyBuckets.length) {
      recentMinutes += hourlyBuckets[h];
    }
  }
  final burnRateMph = lookback > 0 ? recentMinutes / lookback : 0.0;
  final burnRate = BurnRate(
    minutesPerHour: burnRateMph,
    computedAt: now,
  );

  // ── 6. Resolve effective category budgets (committed or draft) & sync snapshot ──
  List<Map<String, dynamic>> budgetList = [];
  try {
    prefs ??= await SharedPreferences.getInstance();
    final uid = prefs.getString(BudgetRulesService.kActiveBudgetUid);
    final snap = await BudgetRulesService.loadSnapshot(
      prefs,
      now: now,
      uid: (uid == null || uid.isEmpty) ? null : uid,
    );
    final effectiveMap = BudgetRulesService.effectiveAllocations(snap);
    budgetList = BudgetRulesService.toWorkerBudgetList(effectiveMap);

    // Push unified snapshot to SharedPreferences so native Accessibility &
    // MonitorService stay current even while UI isolate is terminated.
    await EnforcementSnapshotService.buildAndSyncSnapshot(
      prefs: prefs,
      db: db,
      explicitSpentMinutes: categoryMinutes,
      extraPackageCategories: pkgToCat,
      extraPackageMinutes: agg.packageTotalMinutes,
      now: now,
      uid: (uid == null || uid.isEmpty) ? null : uid,
      pushToNativeChannel: false,
    );
  } catch (_) {
    // Fallback to JSON-encoded inputData if SharedPreferences is unavailable.
  }
  if (budgetList.isEmpty) {
    final decodedBudgets = decodeCategoryBudgets(inputData[_kCategoryBudgetsKey]);
    budgetList = decodedBudgets.isNotEmpty ? decodedBudgets : _defaultBudgets();
  }

  // ── 7. Run EMA risk engine for each category (for contextual coaching) ────
  final riskService = RiskPredictionService(db);
  final suggestionByCat = <String, String>{};

  for (final budgetData in budgetList) {
    final categoryId = budgetData['id'] as String? ?? '';
    final categoryName = budgetData['name'] as String? ?? '';
    final allocatedMinutes = budgetData['allocatedMinutes'] as int? ?? 60;

    final category = Category(
      id: categoryId,
      name: categoryName,
      colorValue: AppColors.categorySocial.toARGB32(),
      iconName: 'circle',
      allocatedMinutes: allocatedMinutes,
      spentMinutes: categoryMinutes[categoryId] ?? 0,
    );

    final prediction = await riskService.predict(
      category: category,
      burnRate: burnRate,
    );

    final sug = prediction?.suggestion;
    if (sug != null && sug.isNotEmpty) {
      suggestionByCat[categoryId] = sug;
    }
  }

  await db.close();

  // Self-heal foreground monitor service if enabled in prefs.
  try {
    final protEnabled = prefs?.getBool('protection_master_enabled') ?? true;
    final monitorEnabled = prefs?.getBool('notif_fg_monitor_enabled') ?? true;
    if (protEnabled && monitorEnabled) {
      const alarmsChannel = MethodChannel('com.attentionlens/alarms');
      await alarmsChannel.invokeMethod('startMonitorService');
    }
  } catch (_) {}

  // ── 8. Backup overdrawn notifications based on actual budget exhaustion ───
  final notificationsEnabled = prefs?.getBool('notif_master_enabled') ?? true;
  final budgetAlertsOn = prefs?.getBool('notif_budget_alerts') ?? true;
  if (!protectionEnabled || !notificationsEnabled || !budgetAlertsOn) return;
  if (await ProtectionModePolicy.shouldSuppressHeadsUp(prefs: prefs, now: now)) {
    return;
  }

  for (final budgetData in budgetList) {
    final catId = budgetData['id'] as String? ?? '';
    final allocated = budgetData['allocatedMinutes'] as int? ?? 0;
    final spent = categoryMinutes[catId] ?? 0;
    final isOverdrawn = BudgetRulesService.isCategoryOverdrawn(
      categoryId: catId,
      spentMinutes: spent,
      budgetMinutes: allocated,
    );
    if (!isOverdrawn) continue;

    final catName = budgetData['name'] as String? ?? catId;
    final overspent = (spent - allocated).clamp(0, 1440);
    await _sendOverBudgetNotification(
      categoryName: catName,
      categoryId: catId,
      overspentMinutes: overspent,
      suggestion: suggestionByCat[catId],
    );
  }
}


/// Fires a MAX-importance heads-up notification for Social/Entertainment
/// budget overrun. Android renders this as a banner over the current app.
/// No SYSTEM_ALERT_WINDOW permission required.
Future<void> _sendOverBudgetNotification({
  required String categoryName,
  required String categoryId,
  required int overspentMinutes,
  String? suggestion,
}) async {
  final plugin = FlutterLocalNotificationsPlugin();
  const android = AndroidInitializationSettings('@mipmap/ic_launcher');
  await plugin.initialize(const InitializationSettings(android: android));

  final emoji = categoryId == 'social' ? '📱' : '🎬';
  const channelId = 'budget_overrun';
  const channelName = 'Budget Overrun Alerts';

  final body = suggestion != null
      ? 'You are ${overspentMinutes}m over your $categoryName limit.\n\n💡 $suggestion'
      : 'You are ${overspentMinutes}m over your $categoryName limit.';

  final details = NotificationDetails(
    android: AndroidNotificationDetails(
      channelId,
      channelName,
      channelDescription:
          'Alerts when Social or Entertainment budget is exceeded.',
      // MAX importance = Android shows heads-up popup over other apps
      importance: Importance.max,
      priority: Priority.max,
      icon: '@mipmap/ic_launcher',
      // fullScreenIntent makes Android present this as a peek banner
      // even if the phone is locked or another app is in foreground
      fullScreenIntent: true,
      // Vibrate to grab attention
      enableVibration: true,
      playSound: true,
      styleInformation: BigTextStyleInformation(body),
    ),
  );

  await plugin.show(
    categoryId.hashCode + 1000, // unique ID per category
    '$emoji $categoryName Budget Overrun!',
    '${overspentMinutes}m over your daily limit.',
    details,
  );
}

// ── Small utilities ───────────────────────────────────────────────────────────

/// Minimal package-name heuristic — returns category IDs (not display names).
String? _packageHeuristic(String packageId) {
  const prefixes = {
    'com.instagram': 'social',
    'com.facebook': 'social',
    'com.twitter': 'social',
    'com.zhiliaoapp': 'social',   // TikTok
    'com.whatsapp': 'social',
    'com.telegram': 'social',
    'org.telegram': 'social',
    'com.snapchat': 'social',
    'com.pinterest': 'social',
    'com.linkedin': 'social',
    'com.reddit': 'social',
    'com.discord': 'social',
    'com.google.android.youtube': 'entertainment',
    'com.netflix': 'entertainment',
    'com.spotify': 'entertainment',
    'com.hotstar': 'entertainment',
    'com.jio.media': 'entertainment',
    'com.amazon.avod': 'entertainment',
    'com.duolingo': 'learning',
    'com.coursera': 'learning',
    'com.udemy': 'learning',
    'com.khan': 'learning',
    'notion.id': 'deep_work',
    'com.notion': 'deep_work',
    'com.microsoft.teams': 'deep_work',
    'com.microsoft.office': 'deep_work',
    'com.slack': 'deep_work',
    'com.google.android.gm': 'utility',
    'com.google.android.apps.maps': 'utility',
    'com.samsung.android': 'utility',
    'com.android.chrome': 'utility',
    'org.mozilla.firefox': 'utility',
  };
  for (final entry in prefixes.entries) {
    if (packageId.startsWith(entry.key)) return entry.value;
  }
  return null;
}

/// Fallback budgets when the foreground app hasn't passed real data.
List<Map<String, dynamic>> _defaultBudgets() => [
  {'id': 'deep_work',     'name': 'Deep Work',     'allocatedMinutes': 120},
  {'id': 'social',        'name': 'Social',         'allocatedMinutes': 60},
  {'id': 'learning',      'name': 'Learning',       'allocatedMinutes': 90},
  {'id': 'entertainment', 'name': 'Entertainment',  'allocatedMinutes': 45},
  {'id': 'utility',       'name': 'Utility',        'allocatedMinutes': 45},
];

/// Encodes [categoryBudgets] as a JSON string for Android WorkManager `Data`.
@visibleForTesting
String encodeCategoryBudgets(List<Map<String, dynamic>> categoryBudgets) =>
    jsonEncode(categoryBudgets);

/// Decodes `inputData['categoryBudgets']` from either a JSON string (v1.1+)
/// or a legacy List, returning an empty list if null or malformed.
@visibleForTesting
List<Map<String, dynamic>> decodeCategoryBudgets(dynamic raw) {
  if (raw == null) return const [];
  try {
    final decoded = raw is String ? jsonDecode(raw) : raw;
    if (decoded is! List) return const [];
    return decoded
        .whereType<Map>()
        .map((m) => Map<String, dynamic>.from(m))
        .toList();
  } catch (_) {
    return const [];
  }
}

// ── BackgroundWorker public API ────────────────────────────────────────────────

/// Manages Workmanager registration and cancellation.
/// Call [initialize] from [main()] before [runApp].
/// Call [schedulePeriodicSync] after the user completes onboarding.
class BackgroundWorker {
  BackgroundWorker._();

  /// Register the top-level [callbackDispatcher] with Workmanager.
  /// Must be called from [main()] before [runApp].
  static Future<void> initialize() async {
    await Workmanager().initialize(
      callbackDispatcher,
      isInDebugMode: false,
    );
  }

  /// Schedule a 15-minute periodic task that fetches usage stats, syncs
  /// SQLite, runs the EMA risk engine, and fires nudge notifications.
  ///
  /// [categoryBudgets] — pass the user's current budgets so the background
  /// task knows each category's allocation without Riverpod.
  /// Serialised via [jsonEncode] because Android WorkManager `inputData`
  /// does not accept nested `List<Map<String, dynamic>>`.
  static Future<void> schedulePeriodicSync({
    List<Map<String, dynamic>> categoryBudgets = const [],
    ExistingWorkPolicy existingWorkPolicy = ExistingWorkPolicy.keep,
  }) async {
    await Workmanager().registerPeriodicTask(
      _kUsageSyncTask,
      _kUsageSyncTask,
      // 15 minutes is the minimum interval enforced by Android Doze mode.
      // Samsung / Xiaomi OEMs may push this to 30–60 min unless the user
      // grants battery exemption in the Permission screen.
      frequency: const Duration(minutes: 15),
      constraints: Constraints(
        // Run even on low battery — this task is core to the app's purpose.
        requiresBatteryNotLow: false,
        // Don't require charging — runs any time.
        requiresCharging: false,
        // Run on any network (or none — the task is fully offline).
        networkType: NetworkType.not_required,
      ),
      inputData: {
        _kCategoryBudgetsKey: encodeCategoryBudgets(categoryBudgets),
      },
      // KEEP_EXISTING by default: don't restart the timer if already scheduled.
      existingWorkPolicy: existingWorkPolicy,
    );
  }

  /// Cancel all scheduled tasks. Call on user sign-out.
  static Future<void> cancelAll() async {
    await Workmanager().cancelAll();
  }
}
