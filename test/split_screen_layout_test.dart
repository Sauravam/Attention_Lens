import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:attention_lens/providers/timer_provider.dart';
import 'package:attention_lens/providers/usage_provider.dart';
import 'package:attention_lens/providers/permission_provider.dart';
import 'package:attention_lens/providers/risk_prediction_provider.dart';
import 'package:attention_lens/services/local_db_service.dart';
import 'package:attention_lens/services/risk_prediction_service.dart';
import 'package:attention_lens/screens/budget/budget_planner_screen.dart';
import 'package:attention_lens/screens/dashboard/dashboard_screen.dart';
import 'package:attention_lens/screens/insights/insights_screen.dart';
import 'package:attention_lens/screens/nudges/nudge_screen.dart';
import 'package:attention_lens/screens/settings/notifications_screen.dart';
import 'package:attention_lens/screens/statement/statement_screen.dart';
import 'package:attention_lens/screens/timer/timer_screen.dart';
import 'package:attention_lens/widgets/bottom_nav_bar.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Phase 3 (#8) — Narrow split-screen layouts (240dp width)', () {
    Future<void> pumpNarrow(
      WidgetTester tester,
      Widget child, {
      Size size = const Size(240, 520),
    }) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            todayEntriesProvider.overrideWith((_) async => []),
            yesterdayEntriesProvider.overrideWith((_) async => []),
            hourlyUsageProvider
                .overrideWith((_) async => List<int>.filled(24, 5)),
            categoryMinutesTodayProvider.overrideWith((_) async => {}),
            totalMinutesTodayProvider.overrideWith((_) async => 0),
            weeklyDailyTotalsProvider
                .overrideWith((_) async => List<int>.filled(7, 30)),
            weeklyCategoryTotalsProvider.overrideWith((_) async => {}),
            highestRiskProvider.overrideWith((_) async => null),
            usagePermissionGrantedProvider.overrideWith((_) => true),
            localDbServiceProvider.overrideWithValue(_StubLocalDb()),
            outlierNotifierProvider.overrideWith(
              (ref) => OutlierNotifier(
                _StubLocalDb(),
                RiskPredictionService(_StubLocalDb()),
              ),
            ),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: child,
              bottomNavigationBar: AppBottomNavBar(
                currentIndex: 0,
                onTap: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.takeException(), isNull);
    }

    testWidgets('Dashboard renders at 240x520 without overflow',
        (tester) async {
      await pumpNarrow(tester, const DashboardScreen());
      expect(find.text('Dashboard'), findsOneWidget);
    });

    testWidgets('BudgetPlanner renders at 240x520 without overflow',
        (tester) async {
      await pumpNarrow(tester, const BudgetPlannerScreen());
      expect(find.text('Commit Budget'), findsOneWidget);
    });

    testWidgets('TimerScreen renders at 240x480 without overflow',
        (tester) async {
      await pumpNarrow(
        tester,
        const TimerScreen(),
        size: const Size(240, 480),
      );
      expect(find.text('Focus Timer'), findsOneWidget);
    });

    testWidgets('StatementScreen renders at 240x520 without overflow',
        (tester) async {
      await pumpNarrow(tester, const StatementScreen());
      expect(find.text('Statement'), findsOneWidget);
    });

    testWidgets('InsightsScreen renders at 240x520 without overflow',
        (tester) async {
      await pumpNarrow(tester, const InsightsScreen());
      expect(find.text('Insights'), findsOneWidget);
    });

    testWidgets('NotificationsScreen renders at 240x520 without overflow',
        (tester) async {
      await pumpNarrow(tester, const NotificationsScreen());
      expect(find.text('Enable Nudges'), findsOneWidget);
    });

    testWidgets('NudgeScreen (hard & soft) renders at 240x480 without overflow',
        (tester) async {
      await pumpNarrow(
        tester,
        const NudgeScreen(severity: 'hard'),
        size: const Size(240, 480),
      );
      await pumpNarrow(
        tester,
        const NudgeScreen(severity: 'soft'),
        size: const Size(240, 480),
      );
    });
  });
}

class _StubLocalDb extends LocalDbService {
  @override
  Future<bool> isDayOutlier(String date) async => false;

  @override
  Future<List<Map<String, dynamic>>> getRecentSuggestionHistory(
    String category, {
    int limit = 25,
  }) async =>
      const [];
}
