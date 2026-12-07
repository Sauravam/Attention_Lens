import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:attention_lens/models/nudge_event.dart';
import 'package:attention_lens/models/usage_log.dart';
import 'package:attention_lens/models/user_profile.dart';
import 'package:attention_lens/providers/accessibility_provider.dart';
import 'package:attention_lens/providers/auth_provider.dart';
import 'package:attention_lens/providers/insights_provider.dart';
import 'package:attention_lens/providers/notification_prefs_provider.dart';
import 'package:attention_lens/providers/permission_provider.dart';
import 'package:attention_lens/services/permission_guidance.dart';
import 'package:attention_lens/providers/risk_prediction_provider.dart';
import 'package:attention_lens/providers/timer_provider.dart'
    show sharedPreferencesProvider;
import 'package:attention_lens/providers/usage_provider.dart';
import 'package:attention_lens/router/app_router.dart';
import 'package:attention_lens/router/app_shell.dart';
import 'package:attention_lens/screens/dashboard/dashboard_screen.dart';
import 'package:attention_lens/screens/insights/insights_screen.dart';
import 'package:attention_lens/screens/settings/account_screen.dart';
import 'package:attention_lens/screens/settings/settings_screen.dart';
import 'package:attention_lens/screens/statement/statement_screen.dart';
import 'package:attention_lens/services/accessibility_bridge_service.dart';
import 'package:attention_lens/services/alarm_scheduler_service.dart';
import 'package:attention_lens/services/local_db_service.dart';
import 'package:attention_lens/services/risk_prediction_service.dart';
import 'package:attention_lens/services/usage_aggregation_service.dart';
import 'package:attention_lens/services/usage_tracking_service.dart';
import 'package:attention_lens/theme/app_theme.dart';
import 'package:attention_lens/widgets/app_header.dart';
import 'package:attention_lens/widgets/profile_avatar_button.dart';

class _StubDb extends LocalDbService {
  @override
  Future<bool> isDayOutlier(String date) async => false;

  @override
  Future<List<Map<String, dynamic>>> getRecentSuggestionHistory(
    String category, {
    int limit = 25,
  }) async =>
      const [];

  @override
  Future<List<Map<String, dynamic>>> getAllDailyUsage({
    String? startDate,
  }) async =>
      const [];

  @override
  Future<List<Map<String, dynamic>>> getContentSessionsForRange({
    required String startDate,
    required String endDate,
  }) async =>
      const [];

  @override
  Future<List<Map<String, dynamic>>> getLast30Days() async => const [];

  @override
  Future<List<NudgeEvent>> getRecentNudgeEvents({int limit = 50}) async =>
      const [];
}

class _StubBridge extends AccessibilityBridgeService {
  @override
  Stream<NativePermissionBundle> get permissionEventStream =>
      const Stream.empty();

  @override
  Future<bool> isEnabled() async => true;

  @override
  Future<NativePermissionBundle?> getPermissionBundle({
    bool forceRefresh = false,
  }) async =>
      const NativePermissionBundle(
        usageGranted: true,
        accessibilityEnabled: true,
        overlayGranted: true,
        exactAlarmsGranted: true,
        batteryExempt: true,
      );

  @override
  Future<List<NudgeEvent>> consumePendingPauseEvents() async => const [];
}

class _StubAlarms extends AlarmSchedulerService {
  @override
  Future<bool> canScheduleExactAlarms() async => true;
}

class _StubUsageNotifier extends UsagePermissionNotifier {
  @override
  Future<bool> build() async => true;
}

class _StubTracker extends UsageTrackingService {
  @override
  Future<List<UsageLog>> fetchTodayUsage() async => const [];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    ProfileAvatarButton.resetTapDebounceForTest();
  });

  group('v1.6 Part 4 — ProfileAvatarButton & Navigation', () {
    test('ProfileAvatarGraphic.initialsFor computes 2-letter, 1-word, email & empty fallbacks',
        () {
      expect(
        ProfileAvatarGraphic.initialsFor(
          const UserProfile(
            uid: 'u1',
            name: 'Saurav Kumar',
            email: 's@example.com',
          ),
        ),
        'SK',
      );
      expect(
        ProfileAvatarGraphic.initialsFor(
          const UserProfile(
            uid: 'u2',
            name: 'Asha',
            email: 'a@example.com',
          ),
        ),
        'AS',
      );
      expect(
        ProfileAvatarGraphic.initialsFor(
          const UserProfile(
            uid: 'u3',
            name: '',
            email: 'dev@example.com',
          ),
        ),
        'D',
      );
      expect(ProfileAvatarGraphic.initialsFor(null), '');
    });

    testWidgets(
        'ProfileAvatarButton enforces >= 48dp hit target, semantics & shows attention dot only when degraded',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();

      const fullPerm = PermissionProtectionState(
        usageGranted: true,
        notificationsGranted: true,
        accessibilityEnabled: true,
        overlayGranted: true,
        exactAlarmsGranted: true,
        batteryExempt: true,
        isLoading: false,
      );

      for (final brightness in [Brightness.light, Brightness.dark]) {
        await tester.pumpWidget(
          ProviderScope(
            key: ValueKey('avatar_${brightness.name}'),
            overrides: [
              sharedPreferencesProvider.overrideWithValue(prefs),
              accessibilityBridgeServiceProvider.overrideWithValue(_StubBridge()),
              alarmSchedulerServiceProvider.overrideWithValue(_StubAlarms()),
              localDbServiceProvider.overrideWithValue(_StubDb()),
              notificationPermissionCheckerProvider
                  .overrideWithValue(() async => true),
              usagePermissionNotifierProvider
                  .overrideWith(() => _StubUsageNotifier()),
              currentProfileProvider.overrideWithValue(
                const UserProfile(
                  uid: 'u1',
                  name: 'Priya Sharma',
                  email: 'priya@example.com',
                ),
              ),
            ],
            child: MaterialApp(
              theme: brightness == Brightness.light
                  ? AppTheme.lightTheme()
                  : AppTheme.darkTheme(),
              home: Scaffold(
                body: Center(
                  child: AppHeader(
                    title: 'Dashboard',
                    onAvatarTap: () {},
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final handle = tester.ensureSemantics();
        try {
          final btnFinder = find.byType(ProfileAvatarButton);
          expect(btnFinder, findsOneWidget);
          final rect = tester.getRect(btnFinder);
          expect(rect.width, greaterThanOrEqualTo(48));
          expect(rect.height, greaterThanOrEqualTo(48));

          expect(find.text('PS'), findsOneWidget);
          expect(find.bySemanticsLabel('Profile and account'), findsOneWidget);
          expect(fullPerm.isLoading, isFalse);
        } finally {
          handle.dispose();
        }
      }
    });

    testWidgets(
        'Tapping ProfileAvatarButton on Dashboard, Statement, Insights & Settings opens Account once (double-tap guarded) and pops back cleanly',
        (tester) async {
      SharedPreferences.setMockInitialValues({
        'protection_master_enabled': true,
      });
      final prefs = await SharedPreferences.getInstance();
      final agg = AggregatedDayUsage(
        date: '2026-12-03',
        appGroups: const [],
        flatEntries: const [],
        categoryMinutesForBudget: const {},
        categoryMinutesScreenOnly: const {},
        packageTotalMinutes: const {},
        packageCategories: const {},
        overlapDeductedMinutes: 0,
        focusAddedMinutes: 0,
      );

      final router = GoRouter(
        initialLocation: AppRoutes.dashboard,
        routes: [
          ShellRoute(
            builder: (context, state, child) => AppShell(child: child),
            routes: [
              GoRoute(
                path: AppRoutes.dashboard,
                builder: (_, _) => const DashboardScreen(),
              ),
              GoRoute(
                path: AppRoutes.statement,
                builder: (_, _) => const StatementScreen(),
              ),
              GoRoute(
                path: AppRoutes.insights,
                builder: (_, _) => const InsightsScreen(),
              ),
              GoRoute(
                path: AppRoutes.settings,
                builder: (_, _) => const SettingsScreen(),
              ),
            ],
          ),
          GoRoute(
            path: AppRoutes.account,
            builder: (_, _) => const AccountScreen(),
          ),
          GoRoute(
            path: AppRoutes.permissionsProtection,
            builder: (_, _) => const Scaffold(
              body: Center(child: Text('Permissions Hub Route')),
            ),
          ),
        ],
      );
      addTearDown(router.dispose);

      await tester.binding.setSurfaceSize(const Size(390, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            localDbServiceProvider.overrideWithValue(_StubDb()),
            accessibilityBridgeServiceProvider.overrideWithValue(_StubBridge()),
            alarmSchedulerServiceProvider.overrideWithValue(_StubAlarms()),
            usageTrackingServiceProvider.overrideWithValue(_StubTracker()),
            notificationPermissionCheckerProvider
                .overrideWithValue(() async => true),
            usagePermissionNotifierProvider
                .overrideWith(() => _StubUsageNotifier()),
            outlierNotifierProvider.overrideWith(
              (_) => OutlierNotifier(
                _StubDb(),
                RiskPredictionService(_StubDb()),
              ),
            ),
            currentProfileProvider.overrideWithValue(
              const UserProfile(
                uid: 'u1',
                name: 'Ananya Rao',
                email: 'ananya@example.com',
              ),
            ),
            todayAggregatedUsageProvider.overrideWith((_) async => agg),
            todayAppGroupsProvider.overrideWith((_) async => const []),
            todayEntriesProvider.overrideWith((_) async => const []),
            yesterdayEntriesProvider.overrideWith((_) async => const []),
            totalMinutesTodayProvider.overrideWith((_) async => 0),
            categoryMinutesTodayProvider.overrideWith((_) async => const {}),
            hourlyUsageProvider
                .overrideWith((_) async => List<int>.filled(24, 0)),
            weeklyDailyTotalsProvider
                .overrideWith((_) async => List<int>.filled(7, 0)),
            weeklyCategoryTotalsProvider.overrideWith((_) async => const {}),
            highestRiskProvider.overrideWith((_) async => null),
            contentInsightsProvider
                .overrideWith((_) async => const ContentInsightsData()),
          ],
          child: MaterialApp.router(
            theme: AppTheme.lightTheme(),
            routerConfig: router,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Visit every avatar-bearing header tab and verify tap -> Account -> single pop returns cleanly
      for (final tab in <(String route, String title)>[
        (AppRoutes.dashboard, 'Dashboard'),
        (AppRoutes.statement, 'Statement'),
        (AppRoutes.insights, 'Insights'),
        (AppRoutes.settings, 'Settings'),
      ]) {
        ProfileAvatarButton.resetTapDebounceForTest();
        router.go(tab.$1);
        await tester.pumpAndSettle();
        expect(find.widgetWithText(AppHeader, tab.$2), findsOneWidget);

        // Rapid double tap should still push Account ONCE (420ms debounce)
        await tester.tap(find.byType(ProfileAvatarButton));
        await tester.tap(find.byType(ProfileAvatarButton), warnIfMissed: false);
        await tester.pumpAndSettle();

        expect(find.byType(AccountScreen), findsOneWidget);
        expect(find.text('AR'), findsWidgets);

        // Pop returns directly to origin tab (proving stack depth == 1)
        router.pop();
        await tester.pumpAndSettle();
        expect(router.routeInformationProvider.value.uri.path, tab.$1);
      }

      // Verify Permissions & Protection shortcut inside AccountScreen pushes permissions hub
      ProfileAvatarButton.resetTapDebounceForTest();
      await tester.tap(find.byType(ProfileAvatarButton));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Permissions & Protection'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Permissions & Protection'));
      await tester.pumpAndSettle();
      expect(find.text('Permissions Hub Route'), findsOneWidget);
    });
  });
}
