import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:attention_lens/models/allowed_app.dart';
import 'package:attention_lens/providers/accessibility_provider.dart';
import 'package:attention_lens/providers/timer_provider.dart'
    show sharedPreferencesProvider;
import 'package:attention_lens/screens/settings/compatibility_troubleshooter_screen.dart';
import 'package:attention_lens/services/accessibility_bridge_service.dart';
import 'package:attention_lens/services/allowed_apps_policy.dart';
import 'package:attention_lens/services/allowed_apps_service.dart';
import 'package:attention_lens/services/compatibility_report_service.dart';
import 'package:attention_lens/services/financial_apps_service.dart';
import 'package:attention_lens/services/local_db_service.dart';
import 'package:attention_lens/services/protection_mode_service.dart';
import 'package:attention_lens/theme/app_theme.dart';

class _FakeBridge extends AccessibilityBridgeService {
  @override
  Future<bool> isEnabled() async => false;

  @override
  Future<PaymentModeStatus> getPaymentModeStatus() async =>
      const PaymentModeStatus(
        isPaymentModeActive: false,
        protectionMode: 'basic',
        previousMode: 'full',
        usedToday: 1,
        remainingToday: 5,
      );

  @override
  Future<Map<String, dynamic>> getCompatibilityDiagnostics() async => {
        'deviceManufacturer': 'vivo',
        'deviceBrand': 'vivo',
        'deviceModel': 'I2515',
        'androidRelease': '16',
        'sdkInt': 36,
        'accessibilityEnabled': false,
        'accessibilityInstanceAlive': false,
        'overlayPermissionGranted': true,
        'usageAccessGranted': true,
        'exactAlarmsGranted': true,
        'batteryOptimizationExempt': true,
        'monitorServiceRunning': true,
        'anyOverlayWindowAttached': false,
        'activeOverlayOwner': 'none',
        'lastSafetyGateReason': 'no_focused_app',
        'financialCooldownActive': false,
        'discoveredFinancialAppsCount': 6,
        'discoveredUpiHandlersCount': 4,
        'discoveredNfcPaymentCount': 1,
        'discoveredAccessibilityServicesCount': 0,
        'detectedOemSidebarsPresent': true,
      };
}

class _FakeAllowedDb extends LocalDbService {
  final Map<String, AllowedAppRule> active = {};
  final Map<String, ({AllowedAppRule rule, bool userRemoved, int removedAtMs})>
      history = {};

  @override
  Future<int> migrateLegacyAllowlistIfNeeded(SharedPreferences prefs) async => 0;

  @override
  Future<List<AllowedAppRule>> getAllowedApps() async =>
      active.values.toList();

  @override
  Future<void> upsertAllowedAppsBatch(List<AllowedAppRule> rules) async {
    for (final r in rules) {
      active[r.packageId] = r;
    }
  }

  @override
  Future<void> deleteAllowedAppsBatch(List<String> packageIds) async {
    for (final id in packageIds) {
      active.remove(id);
    }
  }

  @override
  Future<List<({AllowedAppRule rule, bool userRemoved, int removedAtMs})>>
      getRestorableHistoryWithinDays(
    Iterable<String> packageIds, {
    required int nowMs,
    int maxAgeDays = 30,
  }) async =>
          const [];

  @override
  Future<void> deleteAllowedHistoryPackages(List<String> packageIds) async {
    for (final id in packageIds) {
      history.remove(id);
    }
  }

  @override
  Future<void> mirrorFlatAllowlistToPrefs(SharedPreferences prefs) async {
    final list = active.values.map((r) => r.packageId).toList()..sort();
    await prefs.setString('enforcement_exempt_packages_v1', jsonEncode(list));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ProtectionModePolicy state machine & 6/day 15m cap', () {
    test('enablePaymentMode clamps duration <= 15m and increments daily counter', () {
      final now = DateTime(2026, 12, 8, 10, 0);
      const initial = ProtectionModeState(
        mode: OperatingMode.full,
        previousBaseMode: OperatingMode.full,
        dateKey: '2026-12-08',
      );

      final res = ProtectionModePolicy.enablePaymentMode(
        initial,
        durationMinutes: 45, // over limit -> clamped to 15
        now: now,
        source: 'dashboard',
      );

      expect(res.allowed, isTrue);
      expect(res.state.mode, OperatingMode.paymentSafe);
      expect(res.state.previousBaseMode, OperatingMode.full);
      expect(res.state.paymentUsedToday, 1);
      expect(res.state.paymentRemainingToday, 5);
      expect(
        res.state.paymentUntilMs,
        now.millisecondsSinceEpoch + 15 * 60 * 1000,
      );
      expect(res.auditEntry, isNotNull);
      expect(res.auditEntry!.toState, 'payment_safe');
    });

    test('disabling or expiring Payment mode restores previous base mode (basic or full)', () {
      final t0 = DateTime(2026, 12, 8, 10, 0);
      const basicStart = ProtectionModeState(
        mode: OperatingMode.basic,
        previousBaseMode: OperatingMode.basic,
        dateKey: '2026-12-08',
      );

      final enabled = ProtectionModePolicy.enablePaymentMode(
        basicStart,
        durationMinutes: 10,
        now: t0,
      );
      expect(enabled.state.mode, OperatingMode.paymentSafe);
      expect(enabled.state.previousBaseMode, OperatingMode.basic);

      final mid = ProtectionModePolicy.reconcileExpiry(
        enabled.state,
        now: t0.add(const Duration(minutes: 5)),
      );
      expect(mid.state.isPaymentModeActive, isTrue);

      final expired = ProtectionModePolicy.reconcileExpiry(
        enabled.state,
        now: t0.add(const Duration(minutes: 10)),
      );
      expect(expired.state.isPaymentModeActive, isFalse);
      expect(expired.state.mode, OperatingMode.basic);
      expect(expired.state.paymentUntilMs, 0);
      expect(expired.auditEntry?.source, 'payment_timer_expired');

      final disabled = ProtectionModePolicy.disablePaymentMode(
        enabled.state,
        now: t0.add(const Duration(minutes: 2)),
      );
      expect(disabled.state.mode, OperatingMode.basic);
      expect(disabled.auditEntry?.toState, 'basic');
    });

    test('enforces daily cap of 6 uses per day and resets on next day', () {
      var st = const ProtectionModeState(
        mode: OperatingMode.full,
        previousBaseMode: OperatingMode.full,
        dateKey: '2026-12-08',
      );
      var clock = DateTime(2026, 12, 8, 8, 0);

      for (int i = 1; i <= 6; i++) {
        final on = ProtectionModePolicy.enablePaymentMode(
          st,
          durationMinutes: 15,
          now: clock,
        );
        expect(on.allowed, isTrue, reason: 'Activation $i should succeed');
        expect(on.state.paymentUsedToday, i);
        clock = clock.add(const Duration(minutes: 20));
        st = ProtectionModePolicy.disablePaymentMode(on.state, now: clock).state;
      }

      final seventh = ProtectionModePolicy.enablePaymentMode(
        st,
        durationMinutes: 15,
        now: clock.add(const Duration(minutes: 5)),
      );
      expect(seventh.allowed, isFalse);
      expect(seventh.denialReason, contains('6/6'));
      expect(seventh.state.isPaymentCapped, isTrue);

      final nextDay = DateTime(2026, 12, 9, 9, 0);
      final dayAfter = ProtectionModePolicy.enablePaymentMode(
        seventh.state,
        durationMinutes: 15,
        now: nextDay,
      );
      expect(dayAfter.allowed, isTrue);
      expect(dayAfter.state.paymentUsedToday, 1);
      expect(dayAfter.state.dateKey, '2026-12-09');
    });

    test('shouldSuppressHeadsUpInPrefs suppresses while Payment mode active', () async {
      final now = DateTime(2026, 12, 8, 12, 0);
      SharedPreferences.setMockInitialValues({
        ProtectionModePolicy.kProtectionMode: 'payment_safe',
        ProtectionModePolicy.kPrePaymentMode: 'full',
        ProtectionModePolicy.kPaymentModeUntilMs:
            now.add(const Duration(minutes: 10)).millisecondsSinceEpoch,
      });
      final prefs = await SharedPreferences.getInstance();
      expect(
        ProtectionModePolicy.shouldSuppressHeadsUpInPrefs(prefs, now: now),
        isTrue,
      );
      expect(
        ProtectionModePolicy.shouldSuppressHeadsUpInPrefs(
          prefs,
          now: now.add(const Duration(minutes: 16)),
        ),
        isFalse,
      );
    });
  });

  group('FinancialAppsCatalog & AllowedApps integration', () {
    test('recognizes verified UPI, banks, brokers, authenticators, work suffixes, and ignores Chrome', () {
      final catalog = FinancialAppsCatalog.compiledFallback;

      expect(catalog.isFinancialPackage('in.org.npci.upiapp'), isTrue);
      expect(catalog.isFinancialPackage('com.phonepe.app#u10'), isTrue);
      expect(catalog.isFinancialPackage('com.google.android.apps.nbu.paisa.user'), isTrue);
      expect(catalog.isFinancialPackage('net.one97.paytm'), isTrue);
      expect(catalog.isFinancialPackage('com.boi.ua.android'), isTrue);
      expect(catalog.isFinancialPackage('com.sbi.lotusintouch'), isTrue);
      expect(catalog.isFinancialPackage('com.msf.angelmobile'), isTrue);
      expect(catalog.isFinancialPackage('com.zerodha.kite3'), isTrue);
      expect(catalog.isFinancialPackage('com.google.android.apps.authenticator2'), isTrue);
      expect(catalog.isFinancialPackage('com.digilocker.android'), isTrue);

      expect(
        catalog.isFinancialPackage('com.federal.fedmobile', appLabel: 'FedMobile Banking'),
        isTrue,
      );
      expect(
        catalog.isFinancialPackage('com.example.someapp', appLabel: 'My UPI Pay'),
        isTrue,
      );
      expect(
        catalog.isFinancialPackage('com.android.chrome', appLabel: 'Chrome'),
        isFalse,
      );
    });

    test('AllowedAppsService pre-populates editable banking defaults without touching locked PhonePe', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final db = _FakeAllowedDb();

      final catalog = AllowedDefaultsCatalog.fromJsonString('''
      {
        "version": 1,
        "systemEssentials": [
          {
            "group": "finance_upi",
            "reason": "UPI & core payments (protected)",
            "packages": ["com.phonepe.app"]
          }
        ],
        "defaults": [],
        "presetCommunicationPackages": []
      }
      ''');

      final service = AllowedAppsService(catalog: catalog);
      final installed = [
        const InstalledAppInfo(packageId: 'com.phonepe.app', appLabel: 'PhonePe'),
        const InstalledAppInfo(packageId: 'com.boi.ua.android', appLabel: 'BOI Mobile'),
        const InstalledAppInfo(packageId: 'com.zerodha.kite3', appLabel: 'Zerodha Kite'),
        const InstalledAppInfo(packageId: 'com.instagram.android', appLabel: 'Instagram'),
      ];

      final res = await service.reconcileWithInstalledApps(
        db: db,
        prefs: prefs,
        installedApps: installed,
        roles: const OsRoleHoldersInfo(),
        now: DateTime(2026, 12, 8, 11, 0),
        promptForNewApps: false,
      );

      final byPkg = {for (final r in res.rules) r.packageId: r};
      expect(byPkg['com.phonepe.app']?.source, AllowedAppSource.system);
      expect(byPkg['com.boi.ua.android']?.source, AllowedAppSource.defaultEssential);
      expect(byPkg['com.zerodha.kite3']?.source, AllowedAppSource.defaultEssential);
      expect(byPkg.containsKey('com.instagram.android'), isFalse);

      final entries = [
        const ResolvedAllowedAppEntry(
          app: InstalledAppInfo(packageId: 'com.phonepe.app', appLabel: 'PhonePe'),
          categoryId: 'utility',
          categorySource: 'heuristic',
          isSystemEssential: true,
          isFinancial: true,
        ),
        ResolvedAllowedAppEntry(
          app: const InstalledAppInfo(packageId: 'com.boi.ua.android', appLabel: 'BOI Mobile'),
          categoryId: 'utility',
          categorySource: 'heuristic',
          isFinancial: true,
          rule: byPkg['com.boi.ua.android'],
        ),
        const ResolvedAllowedAppEntry(
          app: InstalledAppInfo(packageId: 'com.instagram.android', appLabel: 'Instagram'),
          categoryId: 'social',
          categorySource: 'curated',
          isFinancial: false,
        ),
      ];

      final finFiltered = AllowedAppsPolicy.filterAndSortEntries(
        entries: entries,
        query: '',
        filter: AllowedFilterOption.financial,
        sortMode: AllowedSortMode.name,
        showSystemApps: true,
        nowMs: DateTime(2026, 12, 8, 11, 0).millisecondsSinceEpoch,
      );
      expect(
        finFiltered.map((e) => e.app.packageId),
        containsAll(['com.phonepe.app', 'com.boi.ua.android']),
      );
      expect(
        finFiltered.any((e) => e.app.packageId == 'com.instagram.android'),
        isFalse,
      );
    });
  });

  group('CompatibilityReportService & Troubleshooter UI', () {
    test('excludes email, uid, package names, window titles, and raw notes from exported JSON', () {
      final report = CompatibilityReportService.buildRedactedReportMap(
        nativeDiag: {
          'deviceManufacturer': 'vivo',
          'deviceBrand': 'vivo',
          'deviceModel': 'V2515',
          'androidRelease': '16',
          'sdkInt': 36,
          'accessibilityEnabled': true,
          'accessibilityInstanceAlive': true,
          'overlayPermissionGranted': true,
          'usageAccessGranted': true,
          'exactAlarmsGranted': true,
          'batteryOptimizationExempt': false,
          'monitorServiceRunning': true,
          'anyOverlayWindowAttached': false,
          'activeOverlayOwner': 'none',
          'lastSafetyGateReason': 'financial_cooldown',
          'financialCooldownActive': true,
          'discoveredFinancialAppsCount': 6,
          'discoveredUpiHandlersCount': 4,
          'discoveredNfcPaymentCount': 1,
          'discoveredAccessibilityServicesCount': 1,
          'detectedOemSidebarsPresent': true,
        },
        modeState: const ProtectionModeState(
          mode: OperatingMode.paymentSafe,
          previousBaseMode: OperatingMode.full,
          paymentUsedToday: 2,
        ),
        recentProtectionEvents: [
          {
            'id': 'evt_1',
            'date': '2026-12-08',
            'feature': 'protection_mode',
            'from_state': 'full',
            'to_state': 'payment_safe',
            'source': 'dashboard_toggle',
            'note': 'Sensitive user note user@example.com uid_12345 com.phonepe.app',
          },
        ],
        now: DateTime(2026, 12, 8, 14, 30),
      );

      final encoded = jsonEncode(report);
      expect(report['redacted'], isTrue);
      expect(encoded, contains('vivo'));
      expect(encoded, contains('financial_cooldown'));
      expect(encoded, contains('payment_safe'));
      expect(encoded, isNot(contains('user@example.com')));
      expect(encoded, isNot(contains('uid_12345')));
      expect(encoded, isNot(contains('com.phonepe.app')));
      expect(encoded, isNot(contains('Sensitive user note')));
    });

    testWidgets('CompatibilityTroubleshooterScreen renders cleanly on narrow screen at 1.5x text scale', (tester) async {
      await tester.binding.setSurfaceSize(const Size(260, 560));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            localDbServiceProvider.overrideWithValue(_FakeAllowedDb()),
            accessibilityBridgeServiceProvider.overrideWithValue(_FakeBridge()),
          ],
          child: MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(1.5)),
            child: MaterialApp(
              theme: AppTheme.lightTheme(),
              home: const CompatibilityTroubleshooterScreen(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('BANKING & UPI DIAGNOSTICS'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Export compatibility report'),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Export compatibility report'), findsOneWidget);
    });
  });
}
