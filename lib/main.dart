import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:system_alert_window/system_alert_window.dart';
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

/// Entrypoint spawned by `system_alert_window` (`SystemAlertWindowPlugin`).
@pragma('vm:entry-point')
void overlayMain() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const _HardNudgeOverlayApp());
}

class _HardNudgeOverlayApp extends StatefulWidget {
  const _HardNudgeOverlayApp();

  @override
  State<_HardNudgeOverlayApp> createState() => _HardNudgeOverlayAppState();
}

class _HardNudgeOverlayAppState extends State<_HardNudgeOverlayApp> {
  String _title = 'Budget Alert';
  String _body = 'Your attention budget limit has been reached.';

  @override
  void initState() {
    super.initState();
    SystemAlertWindow.overlayListener.listen((event) {
      if (!mounted) return;
      if (event is Map) {
        setState(() {
          _title = event['title']?.toString() ?? _title;
          _body = event['body']?.toString() ?? _body;
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Material(
        color: Colors.transparent,
        child: Container(
          margin: const EdgeInsets.all(8),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFFF4F4F0),
            border: Border.all(color: Colors.black, width: 2.5),
            boxShadow: const [
              BoxShadow(color: Colors.black, offset: Offset(4, 4)),
            ],
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 14,
                        color: Colors.black,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _body,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        color: Colors.black87,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFFF90E8),
                  foregroundColor: Colors.black,
                  shape: const RoundedRectangleBorder(),
                  side: const BorderSide(color: Colors.black, width: 2),
                ),
                onPressed: () {
                  SystemAlertWindow.closeSystemWindow(
                    prefMode: SystemWindowPrefMode.OVERLAY,
                  );
                },
                child: const Text(
                  'OK',
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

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

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _initRuntimeServices());
  }

  @override
  void dispose() {
    _resumeRefreshDebouncer.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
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
        _selfHealAndRefresh();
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

  Future<void> _selfHealAndRefresh({bool forceSync = false}) async {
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
      await EnforcementSnapshotService.selfHealIfStale(
        prefs: prefs,
        db: db,
        bridge: bridge,
        alarms: alarms,
        monitorShouldRun: shouldMonitor,
      );
      if (forceSync) {
        await EnforcementSnapshotService.buildAndSyncSnapshot(
          prefs: prefs,
          db: db,
          bridge: bridge,
        );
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
