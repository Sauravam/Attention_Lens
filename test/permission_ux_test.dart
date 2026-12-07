import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:attention_lens/models/notification_preferences.dart';
import 'package:attention_lens/providers/accessibility_provider.dart';
import 'package:attention_lens/providers/notification_prefs_provider.dart';
import 'package:attention_lens/providers/permission_provider.dart';
import 'package:attention_lens/providers/timer_provider.dart'
    show sharedPreferencesProvider;
import 'package:attention_lens/screens/settings/permissions_protection_screen.dart';
import 'package:attention_lens/services/accessibility_bridge_service.dart';
import 'package:attention_lens/services/alarm_scheduler_service.dart';
import 'package:attention_lens/services/local_db_service.dart';
import 'package:attention_lens/services/permission_guidance.dart';
import 'package:attention_lens/services/protection_policy.dart';
import 'package:attention_lens/widgets/permission_tiles.dart';

class _FakePermBridge extends AccessibilityBridgeService {
  NativePermissionBundle bundle;
  final StreamController<NativePermissionBundle> _ctrl =
      StreamController<NativePermissionBundle>.broadcast();

  int openedAppInfoCount = 0;
  int openedAccessibilityCount = 0;
  int openedOverlayCount = 0;
  int openedUsageCount = 0;
  int openedBatteryCount = 0;

  _FakePermBridge(this.bundle);

  @override
  Stream<NativePermissionBundle> get permissionEventStream => _ctrl.stream;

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
  Future<void> openAppInfoSettings() async {
    openedAppInfoCount++;
  }

  @override
  Future<void> openSettings() async {
    openedAccessibilityCount++;
  }

  @override
  Future<void> openOverlaySettings() async {
    openedOverlayCount++;
  }

  @override
  Future<void> openUsageSettings() async {
    openedUsageCount++;
  }

  @override
  Future<void> openBatteryOptimizationSettings() async {
    openedBatteryCount++;
  }

  void pushBundle(NativePermissionBundle next) {
    bundle = next;
    _ctrl.add(next);
  }

  Future<void> dispose() => _ctrl.close();
}

class _FakeAlarms extends AlarmSchedulerService {
  final bool exactGranted;
  int openedExactCount = 0;

  _FakeAlarms({this.exactGranted = false});

  @override
  Future<bool> canScheduleExactAlarms() async => exactGranted;

  @override
  Future<void> openExactAlarmSettings() async {
    openedExactCount++;
  }

  @override
  Future<void> cancelProtectionCooldown() async {}

  @override
  Future<bool> scheduleProtectionCooldown({
    required String feature,
    required String featureLabel,
    required int triggerAtMs,
  }) async =>
      true;
}

class _FakePermDb extends LocalDbService {
  final List<Map<String, dynamic>> loggedProtectionEvents = [];
  final List<Map<String, dynamic>> dailyAppUsageRows = [];

  @override
  Future<void> saveProtectionEvent({
    String? id,
    int? tsMs,
    required String date,
    required String feature,
    required String fromState,
    required String toState,
    required String source,
    String? note,
  }) async {
    loggedProtectionEvents.add({
      'feature': feature,
      'fromState': fromState,
      'toState': toState,
      'source': source,
      'note': note,
    });
  }

  @override
  Future<List<Map<String, dynamic>>> getDailyAppUsage({
    String? startDate,
    String? endDate,
  }) async =>
      dailyAppUsageRows;

  @override
  Future<Map<String, String>> getCorrections() async => const {};
}

class _FixedUsageNotifier extends UsagePermissionNotifier {
  final bool granted;
  _FixedUsageNotifier(this.granted);

  @override
  Future<bool> build() async => granted;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('PermissionGuidanceCatalog & zero-polling DebouncedAction', () {
    test('detects all required OEM vendors and yields concise multi-line tips', () {
      expect(
        PermissionGuidanceCatalog.detectOemVendor('Samsung', 'SM-S918B'),
        OemVendor.samsung,
      );
      expect(
        PermissionGuidanceCatalog.detectOemVendor('Xiaomi', 'Redmi Note 13'),
        OemVendor.xiaomiHyperOs,
      );
      expect(
        PermissionGuidanceCatalog.detectOemVendor('POCO', '2311'),
        OemVendor.xiaomiHyperOs,
      );
      expect(
        PermissionGuidanceCatalog.detectOemVendor('OPPO', 'CPH2415'),
        OemVendor.oppoRealme,
      );
      expect(
        PermissionGuidanceCatalog.detectOemVendor('realme', 'RMX3741'),
        OemVendor.oppoRealme,
      );
      expect(
        PermissionGuidanceCatalog.detectOemVendor('vivo', 'I2515'),
        OemVendor.vivoIqoo,
      );
      expect(
        PermissionGuidanceCatalog.detectOemVendor('iQOO', 'I2218'),
        OemVendor.vivoIqoo,
      );
      expect(
        PermissionGuidanceCatalog.detectOemVendor('OnePlus', 'CPH2581'),
        OemVendor.oneplus,
      );
      expect(
        PermissionGuidanceCatalog.detectOemVendor('Google', 'Pixel 7'),
        OemVendor.googlePixel,
      );

      for (final v in OemVendor.values) {
        final g = PermissionGuidanceCatalog.forVendor(v);
        expect(g.vendorName, isNotEmpty);
        expect(g.accessibilityHint, isNotEmpty);
        expect(g.backgroundBatteryHint, isNotEmpty);
      }
    });

    test('degradationSummary accurately reflects active protection state', () {
      const noUsage = PermissionProtectionState(usageGranted: false);
      expect(noUsage.degradationSummary, contains('cannot track app time'));

      const full = PermissionProtectionState(
        usageGranted: true,
        notificationsGranted: true,
        accessibilityEnabled: true,
        overlayGranted: true,
      );
      expect(full.isFullProtectionActive, isTrue);
      expect(full.degradationSummary, contains('Full Protection active'));

      const overlayOnly = PermissionProtectionState(
        usageGranted: true,
        notificationsGranted: true,
        accessibilityEnabled: false,
        overlayGranted: true,
      );
      expect(overlayOnly.degradationSummary, contains('Overlay-only mode'));

      const fallback = PermissionProtectionState(
        usageGranted: true,
        notificationsGranted: true,
        accessibilityEnabled: false,
        overlayGranted: false,
      );
      expect(fallback.degradationSummary, contains('Notification-fallback'));
    });

    test('DebouncedAction coalesces bursts into one callback without periodic timers',
        () async {
      var calls = 0;
      final debouncer =
          DebouncedAction(delay: const Duration(milliseconds: 25));
      debouncer.schedule(() => calls++);
      debouncer.schedule(() => calls++);
      debouncer.schedule(() => calls++);
      expect(debouncer.isPending, isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(calls, 1);
      expect(debouncer.isPending, isFalse);
      debouncer.cancel();
    });
  });

  group('RestrictedSettingsCard, CollapsibleOemHintCard & PermissionsProtectionScreen', () {
    testWidgets('RestrictedSettingsCard triggers App Info action & CollapsibleOemHintCard toggles cleanly',
        (tester) async {
      var appInfoOpened = false;
      final guidance =
          PermissionGuidanceCatalog.forVendor(OemVendor.xiaomiHyperOs);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                RestrictedSettingsCard(
                  brightness: Brightness.light,
                  onOpenAppInfo: () => appInfoOpened = true,
                ),
                const SizedBox(height: 12),
                CollapsibleOemHintCard(
                  guidance: guidance,
                  brightness: Brightness.light,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Restricted Settings CTA is present and >= 48dp tall
      final appInfoBtn = find.text('Open App Info → ⋮ Allow Restricted');
      expect(appInfoBtn, findsOneWidget);
      final btnBox = tester.getSize(find.byType(ElevatedButton));
      expect(btnBox.height, greaterThanOrEqualTo(48));

      await tester.tap(appInfoBtn);
      await tester.pump();
      expect(appInfoOpened, isTrue);

      // OEM card starts collapsed, then expands and collapses cleanly
      expect(find.textContaining('Autostart'), findsNothing);
      await tester.tap(find.textContaining('Xiaomi / Redmi / POCO'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Autostart'), findsOneWidget);

      await tester.tap(find.textContaining('Xiaomi / Redmi / POCO'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Autostart'), findsNothing);
    });

    testWidgets(
        'PermissionsProtectionScreen renders live status, Restricted Settings, OEM hint & reacts to ContentObserver events',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final bridge = _FakePermBridge(
        const NativePermissionBundle(
          usageGranted: true,
          overlayGranted: true,
          exactAlarmsGranted: false,
          batteryExempt: false,
          accessibilityEnabled: false,
          restrictedSettingsLikely: true,
          manufacturer: 'vivo',
          brand: 'iQOO',
          sdkInt: 36,
          installerPackage: '',
        ),
      );
      addTearDown(bridge.dispose);
      final alarms = _FakeAlarms(exactGranted: false);

      final fakeDb = _FakePermDb();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            localDbServiceProvider.overrideWithValue(fakeDb),
            accessibilityBridgeServiceProvider.overrideWithValue(bridge),
            alarmSchedulerServiceProvider.overrideWithValue(alarms),
            notificationPermissionCheckerProvider
                .overrideWithValue(() async => true),
            usagePermissionNotifierProvider
                .overrideWith(() => _FixedUsageNotifier(true)),
          ],
          child: const MaterialApp(home: PermissionsProtectionScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('PERMISSIONS & PROTECTION'), findsOneWidget);
      expect(find.text('Protection: Partial'), findsOneWidget);
      expect(find.text('3 of 6 OS permissions active'), findsOneWidget);
      expect(find.textContaining('Accessibility Guard is off'), findsWidgets);
      expect(
        find.textContaining('Unlock Restricted Settings'),
        findsOneWidget,
      );
      await tester.scrollUntilVisible(
        find.textContaining('vivo / iQOO'),
        200,
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('vivo / iQOO'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('Content detection'),
        300,
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Needs Accessibility'), findsOneWidget);

      // Simulate native ContentObserver push when Accessibility + Overlay + Notifications granted
      bridge.pushBundle(
        const NativePermissionBundle(
          usageGranted: true,
          overlayGranted: true,
          exactAlarmsGranted: false,
          batteryExempt: false,
          accessibilityEnabled: true,
          restrictedSettingsLikely: false,
          manufacturer: 'vivo',
          brand: 'iQOO',
          sdkInt: 36,
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('4 of 6 OS permissions active'),
        -300,
      );
      await tester.pumpAndSettle();
      expect(find.text('4 of 6 OS permissions active'), findsOneWidget);
      expect(find.textContaining('Needs Accessibility'), findsNothing);
      expect(find.textContaining('Unlock Restricted Settings'), findsNothing);

      // Revoking a granted permission on resume logs `system_revoked`
      bridge.pushBundle(
        const NativePermissionBundle(
          usageGranted: true,
          overlayGranted: false,
          exactAlarmsGranted: false,
          batteryExempt: false,
          accessibilityEnabled: false,
          restrictedSettingsLikely: false,
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));
      expect(
        fakeDb.loggedProtectionEvents.any((e) =>
            e['source'] == 'system_revoked' &&
            (e['feature'] == 'os_overlay' || e['feature'] == 'os_accessibility')),
        isTrue,
      );
    });

    test('v1.6 ProtectionPolicy dependency checks, hold-to-confirm anti-bypass & cooldown expiry',
        () async {
      const noPerms = PermissionProtectionState(
        usageGranted: false,
        notificationsGranted: false,
        accessibilityEnabled: false,
        overlayGranted: false,
        isLoading: false,
      );
      const prefsAllOn = NotificationPreferences();
      expect(
        ProtectionPolicy.dependencyBlocker(
            ProtectionFeature.budgetAlerts, noPerms, prefsAllOn),
        'Needs Notifications',
      );
      expect(
        ProtectionPolicy.dependencyBlocker(
            ProtectionFeature.contentDetection, noPerms, prefsAllOn),
        'Needs Accessibility',
      );
      expect(
        ProtectionPolicy.dependencyBlocker(
            ProtectionFeature.protectionEnabled, noPerms, prefsAllOn),
        'Needs Usage Access',
      );

      final summaryOff = ProtectionHealthSummary.evaluate(
        os: noPerms,
        prefs: prefsAllOn,
      );
      expect(summaryOff.level, ProtectionStatusLevel.off);
      expect(summaryOff.headline, 'Protection: Off');

      // Anti-bypass cooldown required ONLY when budget is committed AND turning OFF enforcement
      expect(
        ProtectionPolicy.requiresCooldownToDisable(
          feature: ProtectionFeature.protectionEnabled,
          turningOff: true,
          isBudgetCommittedToday: true,
        ),
        isTrue,
      );
      expect(
        ProtectionPolicy.requiresCooldownToDisable(
          feature: ProtectionFeature.budgetAlerts,
          turningOff: true,
          isBudgetCommittedToday: true,
        ),
        isFalse,
      );
      expect(
        ProtectionPolicy.requiresCooldownToDisable(
          feature: ProtectionFeature.protectionEnabled,
          turningOff: true,
          isBudgetCommittedToday: false,
        ),
        isFalse,
      );

      // Cooldown expiry survival across kill/midnight
      SharedPreferences.setMockInitialValues({
        ProtectionCooldownState.kTargetKey: 'protection_enabled',
        ProtectionCooldownState.kUntilMsKey: 1000,
      });
      final prefs = await SharedPreferences.getInstance();
      final cd = ProtectionCooldownState.fromPrefs(prefs);
      expect(cd.isActiveAt(500), isTrue);
      expect(cd.isExpiredPendingAt(1500), isTrue);
      await ProtectionCooldownState.clearPrefs(prefs);
      expect(ProtectionCooldownState.fromPrefs(prefs).targetFeature, isNull);
    });

    testWidgets(
        'PermissionsProtectionScreen disables dependent feature switches with Fix CTA when perms missing',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final bridge = _FakePermBridge(
        const NativePermissionBundle(
          usageGranted: true,
          overlayGranted: true,
          exactAlarmsGranted: true,
          batteryExempt: true,
          accessibilityEnabled: false,
          restrictedSettingsLikely: false,
        ),
      );
      addTearDown(bridge.dispose);
      final fakeDb = _FakePermDb();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            localDbServiceProvider.overrideWithValue(fakeDb),
            accessibilityBridgeServiceProvider.overrideWithValue(bridge),
            alarmSchedulerServiceProvider.overrideWithValue(_FakeAlarms(exactGranted: true)),
            notificationPermissionCheckerProvider
                .overrideWithValue(() async => false),
            usagePermissionNotifierProvider
                .overrideWith(() => _FixedUsageNotifier(true)),
          ],
          child: const MaterialApp(home: PermissionsProtectionScreen()),
        ),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Live tracking service'),
        300,
      );
      await tester.pumpAndSettle();

      expect(find.text('Needs Accessibility'), findsOneWidget);
      expect(find.text('Fix'), findsAtLeast(1));

      await tester.scrollUntilVisible(
        find.text('Pre-exhaustion alerts'),
        -250,
      );
      await tester.pumpAndSettle();
      expect(find.text('Needs Notifications'), findsAtLeast(2));
    });

    testWidgets(
        'showHoldToConfirmDisableSheet resets on early release, confirms after 3s hold & supports quick pauses',
        (tester) async {
      HoldToConfirmDisableAction? result;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => Center(
                child: ElevatedButton(
                  onPressed: () async {
                    result = await showHoldToConfirmDisableSheet(
                      ctx,
                      featureLabel: 'Master Protection',
                      remainingQuickPauses: 2,
                      maxQuickPauses: 2,
                    );
                  },
                  child: const Text('Open Confirm'),
                ),
              ),
            ),
          ),
        ),
      );

      // 1. Open modal, start hold, release early -> resets cleanly without closing
      await tester.tap(find.text('Open Confirm'));
      await tester.pumpAndSettle();
      expect(find.text('Turn off Master Protection?'), findsOneWidget);
      expect(find.text('Hold 3s to start 10m cool-down'), findsOneWidget);

      final holdTarget = find.text('Hold 3s to start 10m cool-down');
      final g1 = await tester.startGesture(tester.getCenter(holdTarget));
      for (int i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(find.textContaining('Keep holding…'), findsOneWidget);
      await g1.up();
      await tester.pump();
      expect(find.text('Hold 3s to start 10m cool-down'), findsOneWidget);
      expect(result, isNull);

      // 2. Complete full 3s hold -> returns startCooldown and pops modal
      final g2 = await tester.startGesture(
        tester.getCenter(find.text('Hold 3s to start 10m cool-down')),
      );
      for (int i = 0; i < 65; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      await g2.up();
      await tester.pumpAndSettle();
      expect(result, HoldToConfirmDisableAction.startCooldown);

      // 3. Open again and tap 'Pause 15 min' -> returns pause15m
      result = null;
      await tester.tap(find.text('Open Confirm'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Pause 15 min'));
      await tester.pumpAndSettle();
      expect(result, HoldToConfirmDisableAction.pause15m);
    });

    testWidgets(
        'PermissionsProtectionScreen renders live cooldown countdown banner and Cancel clears it',
        (tester) async {
      final untilMs = DateTime.now()
          .add(const Duration(minutes: 9, seconds: 45))
          .millisecondsSinceEpoch;
      SharedPreferences.setMockInitialValues({
        ProtectionCooldownState.kTargetKey:
            ProtectionFeature.protectionEnabled.storageKey,
        ProtectionCooldownState.kUntilMsKey: untilMs,
      });
      final prefs = await SharedPreferences.getInstance();
      final bridge = _FakePermBridge(
        const NativePermissionBundle(
          usageGranted: true,
          overlayGranted: true,
          accessibilityEnabled: true,
          exactAlarmsGranted: true,
          batteryExempt: true,
        ),
      );
      addTearDown(bridge.dispose);
      final fakeDb = _FakePermDb();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            localDbServiceProvider.overrideWithValue(fakeDb),
            accessibilityBridgeServiceProvider.overrideWithValue(bridge),
            alarmSchedulerServiceProvider
                .overrideWithValue(_FakeAlarms(exactGranted: true)),
            notificationPermissionCheckerProvider
                .overrideWithValue(() async => true),
            usagePermissionNotifierProvider
                .overrideWith(() => _FixedUsageNotifier(true)),
          ],
          child: const MaterialApp(home: PermissionsProtectionScreen()),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('10m Cool-down Active'), findsOneWidget);
      expect(
        find.textContaining('Master Protection stays ON until the timer finishes.'),
        findsOneWidget,
      );

      await tester.tap(find.text('Cancel'));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pumpAndSettle();

      expect(find.textContaining('10m Cool-down Active'), findsNothing);
      expect(prefs.getString(ProtectionCooldownState.kTargetKey), isNull);
      expect(
        fakeDb.loggedProtectionEvents.any((e) => e['source'] == 'cooldown_cancelled'),
        isTrue,
      );
    });
  });
}
