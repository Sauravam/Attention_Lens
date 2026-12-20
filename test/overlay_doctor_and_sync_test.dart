import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:attention_lens/models/allowed_app.dart';
import 'package:attention_lens/models/notification_preferences.dart';
import 'package:attention_lens/models/nudge_event.dart';
import 'package:attention_lens/models/usage_log.dart';
import 'package:attention_lens/providers/accessibility_provider.dart';
import 'package:attention_lens/providers/budget_provider.dart';
import 'package:attention_lens/providers/notification_prefs_provider.dart';
import 'package:attention_lens/providers/permission_provider.dart';
import 'package:attention_lens/providers/risk_prediction_provider.dart';
import 'package:attention_lens/providers/timer_provider.dart'
    show sharedPreferencesProvider;
import 'package:attention_lens/providers/usage_provider.dart';
import 'package:attention_lens/screens/dashboard/dashboard_screen.dart';
import 'package:attention_lens/screens/settings/overlay_doctor_screen.dart';
import 'package:attention_lens/screens/settings/permissions_protection_screen.dart';
import 'package:attention_lens/services/accessibility_bridge_service.dart';
import 'package:attention_lens/services/alarm_scheduler_service.dart';
import 'package:attention_lens/services/budget_rules_service.dart';
import 'package:attention_lens/services/enforcement_snapshot_service.dart';
import 'package:attention_lens/services/local_db_service.dart';
import 'package:attention_lens/services/permission_guidance.dart';
import 'package:attention_lens/services/protection_mode_service.dart';
import 'package:attention_lens/services/protection_policy.dart';
import 'package:attention_lens/services/risk_prediction_service.dart';
import 'package:attention_lens/services/usage_aggregation_service.dart';
import 'package:attention_lens/theme/app_theme.dart';
import 'package:attention_lens/widgets/permission_tiles.dart';

class _DoctorFakeBridge extends AccessibilityBridgeService {
  int testOverlayCalls = 0;
  int simulateCalls = 0;
  int exportCalls = 0;
  final NativePermissionBundle bundle;
  final NativeEnforcementHealth health;
  final Map<String, dynamic> doctorReport;

  _DoctorFakeBridge({
    this.bundle = const NativePermissionBundle(
      usageGranted: true,
      overlayGranted: true,
      exactAlarmsGranted: true,
      batteryExempt: true,
      accessibilityEnabled: true,
      restrictedSettingsLikely: false,
      manufacturer: 'vivo',
      brand: 'iQOO',
      sdkInt: 36,
    ),
    this.health = const NativeEnforcementHealth(
      protectionMode: 'full',
      accessibilityEnabled: true,
      accessibilityActive: true,
      monitorRunning: true,
      overlayGranted: true,
      usageGranted: true,
    ),
    required this.doctorReport,
  });

  @override
  Stream<NativePermissionBundle> get permissionEventStream =>
      const Stream.empty();

  @override
  Future<NativePermissionBundle?> getPermissionBundle({
    bool forceRefresh = false,
  }) async =>
      bundle;

  @override
  Future<bool> isEnabled() async => bundle.accessibilityEnabled;

  @override
  Future<bool> hasOverlayPermission() async => bundle.overlayGranted;

  @override
  Future<bool> isBatteryOptimizationExempt() async => bundle.batteryExempt;

  @override
  Future<NativeEnforcementHealth> getNativeHealth() async => health;

  @override
  Future<List<NudgeEvent>> consumePendingPauseEvents() async => const [];

  @override
  Future<Map<String, dynamic>> getOverlayDoctorReport() async => doctorReport;

  @override
  Future<Map<String, dynamic>> testOverlayNow() async {
    testOverlayCalls++;
    return {
      'shown': true,
      'mechanism': 'TYPE_ACCESSIBILITY_OVERLAY',
      'error': null,
    };
  }

  @override
  Future<bool> simulateOverdrawnDebug() async {
    simulateCalls++;
    return true;
  }

  @override
  Future<String?> exportDiagnosticJson() async {
    exportCalls++;
    return '{"mode":"full","redacted":true,"recentDecisions":[]}';
  }
}

class _StubDb extends LocalDbService {
  final List<Map<String, dynamic>> stubDailyAppUsage;
  _StubDb({this.stubDailyAppUsage = const []});

  @override
  Future<bool> isDayOutlier(String date) async => false;

  @override
  Future<List<Map<String, dynamic>>> getRecentSuggestionHistory(
    String category, {
    int limit = 25,
  }) async =>
      const [];

  @override
  Future<List<Map<String, dynamic>>> getDailyAppUsage({
    String? startDate,
    String? endDate,
  }) async =>
      stubDailyAppUsage;

  @override
  Future<Map<String, String>> getCorrections() async => const {};

  @override
  Future<List<AllowedAppRule>> getAllowedApps() async => const [];

  @override
  Future<Map<String, int>> getUsageForDate(String date) async => const {};
}

class _StubAlarms extends AlarmSchedulerService {
  @override
  Future<bool> canScheduleExactAlarms() async => true;
}

class _FixedAccNotifier extends AccessibilityStatusNotifier {
  final bool enabled;
  _FixedAccNotifier(this.enabled);

  @override
  Future<bool> build() async => enabled;

  @override
  Future<void> recheck({bool showLoading = false}) async {
    state = AsyncData(enabled);
  }
}

Map<String, dynamic> _sampleDoctorReport({
  String? missedReason,
  bool isDebuggable = true,
}) {
  return {
    'generatedAtMs': 1796718000000,
    'todayDate': '2026-12-08',
    'isDebuggable': isDebuggable,
    'lastHeartbeatMs': 1796717998000,
    'heartbeatAgeMs': 2000,
    'monitorRunning': true,
    'accessibilityActive': true,
    'accessibilityEnabled': true,
    'overlayGranted': true,
    'usageGranted': true,
    'batteryExempt': true,
    'protectionMode': 'full',
    'isPaymentModeActive': false,
    'paymentUntilMs': 0,
    'pauseActive': false,
    'pauseUntilMs': 0,
    'pausesUsedToday': 0,
    'protectionEnabled': true,
    'contentDetectionEnabled': true,
    'liveTrackingEnabled': true,
    'snapshotPresent': true,
    'snapshotDate': '2026-12-08',
    'snapshotAgeMs': 4200,
    'snapshotStale': false,
    'snapshotResyncNeeded': false,
    'budgetSource': 'committed',
    'anyOverlayShowing': false,
    'overlayOwner': 'NONE',
    'lastSafetyGateReason': 'within_budget_or_uncategorized',
    'missedEnforcementReason': missedReason,
    'missedEnforcementTs': 0,
    'currentForegroundPackage': 'com.instagram.android',
    'currentForegroundSource': 'focused_app_window',
    'currentResolvedCategory': 'social',
    'currentCategorySource': 'snapshot',
    'currentGateResult': 'SHOWN',
    'currentGateReasonCode': 'SHOWN',
    'currentGateDetail': 'social:120m/1m',
    'categoryProgress': [
      {
        'categoryId': 'social',
        'categoryName': 'Social',
        'spentMinutes': 120,
        'spentSeconds': 7200,
        'budgetMinutes': 1,
        'percentUsed': 12000,
        'enforced': true,
        'overdrawn': true,
      },
      {
        'categoryId': 'deep_work',
        'categoryName': 'Deep Work',
        'spentMinutes': 15,
        'spentSeconds': 900,
        'budgetMinutes': 120,
        'percentUsed': 12,
        'enforced': false,
        'overdrawn': false,
      },
    ],
    'recentDecisions': [
      {
        'timestampLocal': '2026-12-08 14:00:00.000',
        'source': 'accessibility_eval',
        'outcome': 'SHOWN',
        'reasonCode': 'SHOWN',
        'foregroundPackage': 'com.instagram.android',
        'resolvedCategory': 'social',
        'overlayMechanism': 'TYPE_ACCESSIBILITY_OVERLAY',
        'detail': 'social:120m/1m',
        'spentVsLimit': {'social': '120m(7200s)/1m(60s)'},
        'windowSummary': [
          "com.instagram.android|APP(1)|l=0|f=1|a=1|[0,0,720,1600]|'Instagram'"
        ],
      },
    ],
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Unit checks — budget rules, snapshot rollover, health modes & dedup', () {
    test('ProtectionHealthSummary respects Full, Basic, Payment-safe, and Watchdog alerts', () {
      const notifAllOn = NotificationPreferences(
        protectionEnabled: true,
        foregroundMonitorEnabled: true,
      );
      const basicOs = PermissionProtectionState(
        usageGranted: true,
        notificationsGranted: true,
        accessibilityEnabled: false,
        overlayGranted: true,
        exactAlarmsGranted: true,
        batteryExempt: true,
        isLoading: false,
      );

      final basicHealth = ProtectionHealthSummary.evaluate(
        os: basicOs,
        prefs: notifAllOn,
        mode: OperatingMode.basic,
      );
      expect(basicHealth.level, ProtectionStatusLevel.full);
      expect(basicHealth.headline, 'Protection: Basic Mode Active');
      expect(basicHealth.degradedReasons, isEmpty);

      final fullWithA11yOff = ProtectionHealthSummary.evaluate(
        os: basicOs,
        prefs: notifAllOn,
        mode: OperatingMode.full,
      );
      expect(fullWithA11yOff.level, ProtectionStatusLevel.partial);
      expect(
        fullWithA11yOff.degradedReasons.any((r) => r.contains('Accessibility Guard is off')),
        isTrue,
      );

      final payHealth = ProtectionHealthSummary.evaluate(
        os: basicOs,
        prefs: notifAllOn,
        mode: OperatingMode.paymentSafe,
      );
      expect(
        payHealth.degradedReasons.first,
        contains('Overlay is off in Payment-safe mode'),
      );

      final watchdogHealth = ProtectionHealthSummary.evaluate(
        os: basicOs.copyWith(accessibilityEnabled: true),
        prefs: notifAllOn,
        mode: OperatingMode.full,
        missedEnforcementReason: 'Enforced app com.instagram.android unblocked for 4s',
      );
      expect(watchdogHealth.level, ProtectionStatusLevel.partial);
      expect(
        watchdogHealth.degradedReasons.any((r) => r.contains('unblocked for 4s')),
        isTrue,
      );
    });

    test('BudgetRulesService handles 0m limits, >= 100%, weekend mode & tomorrow rollover', () async {
      expect(BudgetRulesService.isCategoryOverdrawn(categoryId: 'social', spentMinutes: 0, budgetMinutes: 0), isTrue);
      expect(BudgetRulesService.isCategoryOverdrawn(categoryId: 'entertainment', spentMinutes: 1, budgetMinutes: 1), isTrue);
      expect(BudgetRulesService.isCategoryOverdrawn(categoryId: 'utility', spentMinutes: 10, budgetMinutes: 0), isFalse);
      expect(BudgetRulesService.isCategoryOverdrawn(categoryId: 'deep_work', spentMinutes: 500, budgetMinutes: 1), isFalse);
      expect(BudgetRulesService.isCategoryOverdrawn(categoryId: 'learning', spentMinutes: 500, budgetMinutes: 1), isFalse);

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final day1 = DateTime(2026, 12, 8, 22, 0);
      final day2 = DateTime(2026, 12, 9, 0, 5);

      await BudgetRulesService.commitTomorrow(
        prefs,
        allocations: {'deep_work': 120, 'social': 1, 'learning': 90, 'entertainment': 15, 'utility': 30},
        weekendMode: true,
        now: day1,
        uid: 'u1',
      );

      final snapDay2 = await BudgetRulesService.loadSnapshot(prefs, now: day2, uid: 'u1');
      expect(snapDay2.committedAllocations['social'], 1);
      expect(snapDay2.committedWeekendMode, isTrue);
      expect(snapDay2.isLockedToday, isTrue);

      // CategoriesNotifier.commitBudget updates lock & allocations cleanly
      final notifier = CategoriesNotifier(prefs, nowProvider: () => day2);
      expect(notifier.state.firstWhere((c) => c.id == 'social').allocatedMinutes, 60);
      await BudgetRulesService.saveDraft(
        prefs,
        allocations: {'deep_work': 120, 'social': 15, 'learning': 90, 'entertainment': 25, 'utility': 30},
      );
      await notifier.commitBudget(
        allocations: {'deep_work': 120, 'social': 1, 'learning': 90, 'entertainment': 25, 'utility': 30},
        weekendMode: false,
      );
      expect(notifier.state.firstWhere((c) => c.id == 'social').allocatedMinutes, 1);
      expect(prefs.getString('budget_committed_allocations_v1'), contains('"social":1'));
    });

    test('UsageAggregationService preserves single-day totals without inflating', () {
      final now = DateTime(2026, 12, 8, 14, 0);
      final logs = [
        UsageLog(
          id: 'ig_1',
          packageId: 'com.instagram.android',
          startTime: now.subtract(const Duration(hours: 2)),
          endTime: now,
          durationMinutes: 45,
          lastTimeUsed: now,
        ),
      ];
      final merged = UsageAggregationService.mergeLogsByPackage(logs);
      expect(merged['com.instagram.android']?.durationMinutes, 45);
      final day = UsageAggregationService.aggregateDay(
        dateStr: '2026-12-08',
        appsByPackage: {
          'com.instagram.android': AppMetadataInput(
            packageId: 'com.instagram.android',
            appName: 'Instagram',
            totalMinutes: 45,
            defaultCategory: 'social',
            categorySource: 'curated',
            categoryConfidence: 1.0,
            lastUsedAt: now,
          ),
        },
      );
      expect(day.categoryMinutesForBudget['social'], 45);
    });

    test('EnforcementSnapshotService does not double-count extraPackageMinutes against DB rows', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final now = DateTime(2026, 12, 8, 14, 0);
      final db = _StubDb(
        stubDailyAppUsage: [
          {
            LocalDbService.colPackageId: 'com.instagram.android',
            LocalDbService.colAppName: 'Instagram',
            LocalDbService.colCategory: 'social',
            LocalDbService.colCategorySource: 'curated',
            LocalDbService.colConfidence: 1.0,
            LocalDbService.colMinutesSpent: 184,
            LocalDbService.colIsContentSplit: 0,
            LocalDbService.colLastUsedAt: now.toIso8601String(),
          },
          {
            LocalDbService.colPackageId: 'com.google.android.youtube',
            LocalDbService.colAppName: 'YouTube',
            LocalDbService.colCategory: 'entertainment',
            LocalDbService.colCategorySource: 'curated',
            LocalDbService.colConfidence: 1.0,
            LocalDbService.colMinutesSpent: 13,
            LocalDbService.colIsContentSplit: 0,
            LocalDbService.colLastUsedAt: now.toIso8601String(),
          },
        ],
      );

      final snap = await EnforcementSnapshotService.buildAndSyncSnapshot(
        prefs: prefs,
        db: db,
        now: now,
        explicitSpentMinutes: const {'social': 184, 'entertainment': 13},
        extraPackageCategories: const {
          'com.instagram.android': 'social',
          'com.google.android.youtube': 'entertainment',
        },
        extraPackageMinutes: const {'com.instagram.android': 184},
        pushToNativeChannel: false,
      );

      final syncedPkgMins = snap['syncedPackageMinutes'] as Map<String, dynamic>;
      expect(syncedPkgMins['com.instagram.android'], 184);
      expect(syncedPkgMins['com.google.android.youtube'], 13);
    });
  });

  group('Widget checks — Overlay Doctor, Dashboard Watchdog/Payment Banners, Basic Mode Perm', () {
    testWidgets('OverlayDoctorScreen renders diagnostics, runs Test overlay, Simulate overdrawn & Export', (tester) async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('com.attentionlens/export'),
        (call) async {
          if (call.method == 'saveToDownloads') {
            return {
              'uri': 'content://downloads/123',
              'fileName': call.arguments['fileName'],
              'displayPath': 'Download/${call.arguments['fileName']}',
              'mimeType': 'application/json',
              'bytesWritten': 64,
            };
          }
          return true;
        },
      );
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('com.attentionlens/export'),
          null,
        );
      });

      final fakeBridge = _DoctorFakeBridge(doctorReport: _sampleDoctorReport());
      for (final b in [Brightness.light, Brightness.dark]) {
        await tester.binding.setSurfaceSize(const Size(360, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          ProviderScope(
            key: ValueKey(b),
            overrides: [
              accessibilityBridgeServiceProvider.overrideWithValue(fakeBridge),
              overlayDoctorReportProvider.overrideWith((_) async => _sampleDoctorReport()),
            ],
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: b == Brightness.light ? AppTheme.lightTheme() : AppTheme.darkTheme(),
              home: MediaQuery(
                data: const MediaQueryData(
                  size: Size(360, 800),
                  textScaler: TextScaler.linear(1.5),
                ),
                child: const OverlayDoctorScreen(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('OVERLAY DOCTOR'), findsOneWidget);
        expect(find.text("Why isn't the overlay showing?"), findsOneWidget);
        expect(find.text('Test overlay now'), findsOneWidget);
        expect(find.text('Simulate overdrawn'), findsOneWidget);
        expect(find.text('Export diagnostic'), findsOneWidget);
        await tester.scrollUntilVisible(
          find.text('Social'),
          250,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('Social'), findsOneWidget);
        expect(find.text('120m (7200s) / 1m (12000%)'), findsOneWidget);
        await tester.scrollUntilVisible(
          find.text('SHOWN'),
          250,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('SHOWN'), findsAtLeastNWidgets(1));
      }

      // Scroll all the way back to header so all three action buttons clear SubPageHeader cleanly
      await tester.scrollUntilVisible(
        find.text("Why isn't the overlay showing?"),
        -250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      // Exercise Test overlay now, Simulate overdrawn & Export diagnostic buttons
      await tester.tap(find.text('Test overlay now'));
      await tester.pumpAndSettle();
      expect(fakeBridge.testOverlayCalls, 1);
      expect(
        find.textContaining('Test overlay rendered cleanly'),
        findsAtLeastNWidgets(1),
      );

      await tester.tap(find.text('Simulate overdrawn'));
      await tester.pumpAndSettle();
      expect(fakeBridge.simulateCalls, 1);

      ScaffoldMessenger.of(tester.element(find.byType(OverlayDoctorScreen)))
          .clearSnackBars();
      await tester.pumpAndSettle();

      await tester.tap(find.text('Export diagnostic'));
      await tester.pumpAndSettle();
      expect(fakeBridge.exportCalls, 1);
      expect(find.textContaining('Diagnostic saved to Download/'), findsOneWidget);
    });

    testWidgets('Dashboard shows Protection is not active + Fix CTA and Payment-safe overlay off banner', (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      SharedPreferences.setMockInitialValues({
        'protection_mode': 'payment_safe',
        'payment_mode_until_ms': 0,
      });
      final prefs = await SharedPreferences.getInstance();
      final bridge = _DoctorFakeBridge(
        health: const NativeEnforcementHealth(
          protectionMode: 'payment_safe',
          isPaymentModeActive: true,
          missedEnforcementReason: 'Accessibility Guard stopped responding',
        ),
        doctorReport: _sampleDoctorReport(),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            todayEntriesProvider.overrideWith((_) async => []),
            yesterdayEntriesProvider.overrideWith((_) async => []),
            hourlyUsageProvider.overrideWith((_) async => List<int>.filled(24, 0)),
            categoryMinutesTodayProvider.overrideWith((_) async => {}),
            totalMinutesTodayProvider.overrideWith((_) async => 0),
            weeklyDailyTotalsProvider.overrideWith((_) async => List<int>.filled(7, 0)),
            weeklyCategoryTotalsProvider.overrideWith((_) async => {}),
            highestRiskProvider.overrideWith((_) async => null),
            usagePermissionGrantedProvider.overrideWith((_) => true),
            accessibilityEnabledProvider.overrideWith(() => _FixedAccNotifier(false)),
            accessibilityBridgeServiceProvider.overrideWithValue(bridge),
            nativeEnforcementHealthProvider.overrideWith((_) async => bridge.health),
            localDbServiceProvider.overrideWithValue(_StubDb()),
            outlierNotifierProvider.overrideWith(
              (ref) => OutlierNotifier(_StubDb(), RiskPredictionService(_StubDb())),
            ),
          ],
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: AppTheme.lightTheme(),
            home: const DashboardScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('Protection is not active:'), findsOneWidget);
      expect(find.text('Fix'), findsOneWidget);
      expect(find.textContaining('Overlay is off in Payment-safe mode'), findsOneWidget);
    });

    testWidgets('PermissionsProtectionScreen hides RestrictedSettingsCard in Basic Mode and shows Overlay Doctor link', (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      SharedPreferences.setMockInitialValues({
        'protection_mode': 'basic',
      });
      final prefs = await SharedPreferences.getInstance();
      final bridge = _DoctorFakeBridge(
        bundle: const NativePermissionBundle(
          usageGranted: true,
          overlayGranted: true,
          exactAlarmsGranted: true,
          batteryExempt: true,
          accessibilityEnabled: false,
          restrictedSettingsLikely: true,
          manufacturer: 'vivo',
          brand: 'vivo',
          sdkInt: 36,
        ),
        doctorReport: _sampleDoctorReport(),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            accessibilityBridgeServiceProvider.overrideWithValue(bridge),
            alarmSchedulerServiceProvider.overrideWithValue(_StubAlarms()),
            notificationPermissionCheckerProvider.overrideWithValue(() async => true),
            localDbServiceProvider.overrideWithValue(_StubDb()),
            nativeEnforcementHealthProvider.overrideWith((_) async => bridge.health),
          ],
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: AppTheme.darkTheme(),
            home: const PermissionsProtectionScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Basic mode intentionally keeps Accessibility off, so RestrictedSettingsCard must stay hidden.
      expect(find.byType(RestrictedSettingsCard), findsNothing);
      expect(find.text('Protection: Basic Mode Active'), findsOneWidget);
      expect(find.text("Why isn't the overlay showing? (Overlay Doctor)"), findsOneWidget);

      // Scroll down to verify Overlay Appearance & Sound controls + usability note.
      final overlayHeader = find.text('OVERLAY APPEARANCE & SOUND');
      await tester.scrollUntilVisible(
        overlayHeader,
        400.0,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();

      expect(overlayHeader, findsOneWidget);
      expect(find.byKey(const Key('overlay_bg_light_dim')), findsOneWidget);
      expect(find.byKey(const Key('overlay_bg_no_dim')), findsOneWidget);
      expect(find.byKey(const Key('overlay_bg_dark')), findsOneWidget);
      expect(
        find.textContaining('in every style, the app underneath is not usable'),
        findsOneWidget,
      );
      final audioSwitch = find.byKey(const Key('overlay_pause_audio_switch'));
      await tester.ensureVisible(audioSwitch);
      await tester.pumpAndSettle();
      expect(audioSwitch, findsOneWidget);

      await tester.ensureVisible(find.byKey(const Key('overlay_bg_no_dim')));
      await tester.tap(find.byKey(const Key('overlay_bg_no_dim')));
      await tester.pumpAndSettle();
      expect(prefs.getString('overlay_background_style'), 'no_dim');

      await tester.ensureVisible(audioSwitch);
      await tester.tap(audioSwitch);
      await tester.pumpAndSettle();
      expect(prefs.getBool('overlay_pause_audio_enabled'), isFalse);
    });
  });
}
