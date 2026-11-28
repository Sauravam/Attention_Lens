import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:system_alert_window/system_alert_window.dart';
import 'package:workmanager/workmanager.dart';
import 'local_db_service.dart';
import 'risk_prediction_service.dart';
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

  // ── 3. Load stored category corrections to map packages → categories ──────
  final db = LocalDbService();
  final corrections = await db.getCorrections();

  // Build package → category map using corrections table.
  // IMPORTANT: Uses category IDs (e.g. 'deep_work') not display names.
  final Map<String, int> categoryMinutes = {
    'deep_work': 0,
    'social': 0,
    'learning': 0,
    'entertainment': 0,
    'utility': 0,
  };

  for (final stat in usageStats) {
    final packageId = stat['packageName'] as String? ?? '';
    final minutes = stat['durationMinutes'] as int? ?? 0;
    if (minutes <= 0) continue;

    final categoryId = corrections[packageId] ??
        _packageHeuristic(packageId) ??
        'utility'; // Default unrecognized apps to utility
    categoryMinutes[categoryId] = (categoryMinutes[categoryId] ?? 0) + minutes;
  }

  // ── 4. Persist to SQLite ───────────────────────────────────────────────────
  final dateStr = startOfDay.toIso8601String().substring(0, 10);
  await db.saveDailyUsage(dateStr, categoryMinutes);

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

  // ── 6. Read category budgets passed from foreground ───────────────────────
  // inputData['categoryBudgets'] is a List of {id, name, allocatedMinutes}
  final budgetList = (inputData[_kCategoryBudgetsKey] as List?)
          ?.cast<Map<String, dynamic>>() ??
      _defaultBudgets();

  // ── 7. Run EMA risk engine for each category ──────────────────────────────
  final riskService = RiskPredictionService(db);
  String? highestRiskSuggestion;
  String highestRiskLevel = 'none';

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
      // Match by ID (the map keys are now IDs)
      spentMinutes: categoryMinutes[categoryId] ?? 0,
    );

    final prediction = await riskService.predict(
      category: category,
      burnRate: burnRate,
    );

    if (prediction == null) continue;

    // Keep track of the single most severe risk to notify about
    final isHigher = _riskRank(prediction.riskLevel) >
        _riskRank(highestRiskLevel);
    if (isHigher) {
      highestRiskLevel = prediction.riskLevel;
      highestRiskSuggestion = prediction.suggestion;
    }
  }

  await db.close();

  // ── 8. Fire notification + overlay for Social/Entertainment overspend only ──
  // Only "passive consumption" categories trigger nudge interruptions.
  // Productive and utility categories are never interrupted.
  const alertable = {'social', 'entertainment'};

  if (highestRiskLevel != 'none' && highestRiskLevel != 'low') {
    // Find the specific over-budget Social or Entertainment category
    String? alertCategoryName;
    String? alertCategoryId;
    int alertOverspent = 0;

    for (final budgetData in budgetList) {
      final catId = budgetData['id'] as String? ?? '';
      if (!alertable.contains(catId)) continue; // skip non-alertable categories
      final allocated = budgetData['allocatedMinutes'] as int? ?? 0;
      final spent = categoryMinutes[catId] ?? 0;
      if (spent >= allocated && allocated > 0) {
        alertCategoryName = budgetData['name'] as String? ?? catId;
        alertCategoryId = catId;
        alertOverspent = spent - allocated;
        break;
      }
    }

    // Only fire if a Social or Entertainment category is actually over budget
    if (alertCategoryName != null) {
      await _sendOverBudgetNotification(
        categoryName: alertCategoryName,
        categoryId: alertCategoryId ?? 'social',
        overspentMinutes: alertOverspent,
        suggestion: highestRiskSuggestion,
      );

      // Additionally show SystemAlertWindow overlay when permission is granted
      try {
        final overlayGranted = await SystemAlertWindow.checkPermissions(
              prefMode: SystemWindowPrefMode.OVERLAY) ??
            false;
        if (overlayGranted) {
          final msg = '🛑 $alertCategoryName budget exceeded! '
              'You are ${alertOverspent}m over your limit.';
          await SystemAlertWindow.showSystemWindow(
            gravity: SystemWindowGravity.TOP,
            height: 200,
            prefMode: SystemWindowPrefMode.OVERLAY,
            notificationTitle: '⚠️ $alertCategoryName Budget Exceeded',
            notificationBody: msg.length > 120
                ? '\${msg.substring(0, 117)}…'
                : msg,
          );
          // Auto-dismiss after 30 seconds
          await Future.delayed(const Duration(seconds: 30));
          await SystemAlertWindow.closeSystemWindow(
              prefMode: SystemWindowPrefMode.OVERLAY);
        }
      } catch (_) {
        // Overlay failed (permission revoked or not supported) — ignore
      }
    }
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

int _riskRank(String level) {
  switch (level) {
    case 'high':
      return 3;
    case 'medium':
      return 2;
    case 'low':
      return 1;
    default:
      return 0;
  }
}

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
  static Future<void> schedulePeriodicSync({
    List<Map<String, dynamic>> categoryBudgets = const [],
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
        _kCategoryBudgetsKey: categoryBudgets,
      },
      // KEEP_EXISTING: don't restart the timer if already scheduled.
      existingWorkPolicy: ExistingWorkPolicy.keep,
    );
  }

  /// Cancel all scheduled tasks. Call on user sign-out.
  static Future<void> cancelAll() async {
    await Workmanager().cancelAll();
  }
}
