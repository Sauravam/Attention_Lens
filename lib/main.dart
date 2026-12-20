import 'dart:async';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'firebase_options.dart';
import 'router/app_router.dart';
import 'theme/app_theme.dart';
import 'theme/theme_provider.dart';
import 'services/alarm_scheduler_service.dart';
import 'services/auto_categorization_service.dart';
import 'services/background_worker.dart';
import 'services/budget_rules_service.dart';
import 'services/enforcement_snapshot_service.dart';
import 'services/local_db_service.dart';
import 'services/nudge_service.dart';
import 'services/overdrawn_presentation_coordinator.dart';
import 'services/permission_guidance.dart';
import 'services/usage_tracking_service.dart';
import 'providers/accessibility_provider.dart';
import 'providers/allowed_apps_provider.dart';
import 'providers/auth_provider.dart';
import 'providers/budget_provider.dart';
import 'providers/notification_prefs_provider.dart';
import 'providers/nudge_provider.dart';
import 'providers/permission_provider.dart';
import 'providers/timer_provider.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final results = await Future.wait([
    Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform),
    SharedPreferences.getInstance(),
  ]);

  final prefs = results[1] as SharedPreferences;
  final currentUid = FirebaseAuth.instance.currentUser?.uid;
  if (currentUid != null && currentUid.isNotEmpty) {
    await prefs.setString(BudgetRulesService.kActiveBudgetUid, currentUid);
  } else {
    await prefs.remove(BudgetRulesService.kActiveBudgetUid);
  }

  runApp(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(prefs),
      ],
      child: const AttentionLensApp(),
    ),
  );

  // Defer background sync & notification channel setup until after first frame
  // settles so initial navigation frames stay below 16ms.
  WidgetsBinding.instance.addPostFrameCallback((_) {
    Future<void>.delayed(const Duration(milliseconds: 80), () async {
      try {
        await BackgroundWorker.initialize();
        final snapshot = await BudgetRulesService.loadSnapshot(
          prefs,
          uid: currentUid,
        );
        final effective = BudgetRulesService.effectiveAllocations(snapshot);
        final budgets = BudgetRulesService.toWorkerBudgetList(effective);
        await BackgroundWorker.schedulePeriodicSync(categoryBudgets: budgets);
      } catch (_) {}
      try {
        await NudgeService().initialize();
      } catch (_) {}
    });
  });
}

class AttentionLensApp extends ConsumerStatefulWidget {
  const AttentionLensApp({super.key});

  @override
  ConsumerState<AttentionLensApp> createState() => _AttentionLensAppState();
}

class _AttentionLensAppState extends ConsumerState<AttentionLensApp>
    with WidgetsBindingObserver {
  bool _isAppForeground = true;
  final DebouncedAction _resumeRefreshDebouncer = DebouncedAction();
  Timer? _midnightSyncTimer;
  String _lastSyncedDateKey = '';

  @override
  void initState() {
    super.initState();
    _lastSyncedDateKey = BudgetRulesService.dateKey(DateTime.now());
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _initRuntimeServices());
    _scheduleMidnightSyncTimer();
  }

  @override
  void dispose() {
    _resumeRefreshDebouncer.cancel();
    _midnightSyncTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _scheduleMidnightSyncTimer() {
    _midnightSyncTimer?.cancel();
    final now = DateTime.now();
    final nextMidnight = DateTime(now.year, now.month, now.day)
        .add(const Duration(days: 1, seconds: 2));
    final delay = nextMidnight.difference(now);
    _midnightSyncTimer = Timer(delay, () {
      if (!mounted) return;
      _selfHealAndRefresh(forceSync: true);
      _scheduleMidnightSyncTimer();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _isAppForeground = state == AppLifecycleState.resumed;
    if (state == AppLifecycleState.resumed) {
      _resumeRefreshDebouncer.schedule(() {
        if (!mounted) return;
        ref.read(usagePermissionNotifierProvider.notifier).recheck();
        ref.read(accessibilityEnabledProvider.notifier).recheck();
        ref.read(permissionProtectionProvider.notifier).recheck(
              forceRefresh: true,
            );
        final todayKey = BudgetRulesService.dateKey(DateTime.now());
        final dateRolledOver = todayKey != _lastSyncedDateKey;
        _selfHealAndRefresh(forceSync: true, dateRolledOver: dateRolledOver);
      });
    }
  }

  Future<void> _initRuntimeServices() async {
    final alarms = ref.read(alarmSchedulerServiceProvider);
    alarms.listenForDeepLinks(_handleDeepLink);

    final initialLink = await alarms.consumeInitialDeepLink();
    if (initialLink != null) {
      _handleDeepLink(initialLink);
    }

    await ref.read(contentCoordinatorProvider).initialize();
    await _reconcileCategorizerVersion();
    await ref
        .read(allowedAppsProvider.notifier)
        .load(forceRefresh: false, showSkeleton: false);
    await _selfHealAndRefresh(forceSync: true);
  }

  Future<void> _reconcileCategorizerVersion() async {
    try {
      final prefs = ref.read(sharedPreferencesProvider);
      if ((prefs.getInt(AutoCategorizationService.kCategorizerVersionKey) ?? 1) >=
          AutoCategorizationService.currentCategorizerVersion) {
        return;
      }
      final catService = ref.read(autoCategorizationServiceProvider);
      await catService.initialize();
      final installed = await UsageTrackingService().fetchInstalledApps();
      await catService.reconcileCategorizerVersionIfNeeded(
        prefs: prefs,
        knownApps: installed,
      );
    } catch (_) {}
  }

  Future<void> _selfHealAndRefresh({
    bool forceSync = false,
    bool dateRolledOver = false,
  }) async {
    try {
      final alarms = ref.read(alarmSchedulerServiceProvider);
      final prefs = ref.read(sharedPreferencesProvider);
      final db = ref.read(localDbServiceProvider);
      final bridge = ref.read(accessibilityBridgeServiceProvider);
      final notifPrefs = ref.read(notificationPrefsProvider);
      final usageGranted =
          await ref.read(usagePermissionNotifierProvider.future);
      final shouldMonitor = usageGranted &&
          notifPrefs.masterNudgesEnabled &&
          notifPrefs.foregroundMonitorEnabled;

      await ref.read(budgetActionsProvider).refreshForDate();
      final nativeHealth = await bridge.getNativeHealth();
      final today = BudgetRulesService.dateKey(DateTime.now());
      final needsSync = forceSync ||
          dateRolledOver ||
          today != _lastSyncedDateKey ||
          nativeHealth.snapshotResyncNeeded;
      await EnforcementSnapshotService.selfHealIfStale(
        prefs: prefs,
        db: db,
        bridge: bridge,
        alarms: alarms,
        monitorShouldRun: shouldMonitor,
      );
      if (needsSync) {
        await EnforcementSnapshotService.buildAndSyncSnapshot(
          prefs: prefs,
          db: db,
          bridge: bridge,
        );
        _lastSyncedDateKey = today;
        if (shouldMonitor) {
          await alarms.startMonitorService();
        }
      }
    } catch (_) {}
  }

  void _handleDeepLink(NotificationDeepLink link) {
    if (!mounted) return;
    final router = ref.read(appRouterProvider);
    final normalizedPath =
        OverdrawnPresentationCoordinator.normalizeRoutePath(link.route);

    if (normalizedPath == '/nudge') {
      final coordinator = ref.read(overdrawnPresentationCoordinatorProvider);
      final categoryId = (link.overdrawnCategory?.isNotEmpty == true)
          ? link.overdrawnCategory!
          : 'social';
      final eventId = (link.eventId?.isNotEmpty == true)
          ? link.eventId!
          : 'deeplink_${link.route}_$categoryId';
      final currentPath = router.routeInformationProvider.value.uri.path;
      final allowed = coordinator.tryBeginPresentation(
        OverdrawnPresentationEvent(
          dateKey: OverdrawnPresentationCoordinator.todayKey(),
          categoryId: categoryId,
          eventId: eventId,
          source: 'deep_link',
        ),
        isAppInForeground: _isAppForeground,
        currentRoute: currentPath,
        allowNewEventForSameCategory: link.eventId != null,
      );
      if (!allowed) return;
      markCategoryAlerted(ref, categoryId);
      final encodedCat = Uri.encodeComponent(categoryId);
      router.go(
        '/nudge?severity=hard&category=$encodedCat&overspend=${link.overdrawnMinutes}',
      );
      return;
    }

    if (link.route == '/timer') {
      final cat = Uri.encodeComponent(link.category ?? 'Deep Work');
      router.go('/timer?category=$cat&minutes=${link.minutes}');
    } else {
      router.go(link.route);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<AsyncValue<User?>>(authStateProvider, (previous, next) {
      final prevUid = previous?.valueOrNull?.uid;
      final nextUid = next.valueOrNull?.uid;
      if (prevUid != nextUid || (previous == null && next.hasValue)) {
        final prefs = ref.read(sharedPreferencesProvider);
        if (nextUid != null && nextUid.isNotEmpty) {
          prefs.setString(BudgetRulesService.kActiveBudgetUid, nextUid);
        } else {
          prefs.remove(BudgetRulesService.kActiveBudgetUid);
        }
        ref.read(budgetActionsProvider).refreshForDate();
      }
    });

    final themeMode = ref.watch(themeProvider);
    final router = ref.watch(appRouterProvider);

    return MaterialApp.router(
      title: 'Attention Lens',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme(),
      darkTheme: AppTheme.darkTheme(),
      themeMode: themeMode,
      routerConfig: router,
    );
  }
}
