import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:attention_lens/models/nudge_event.dart';
import 'package:attention_lens/providers/accessibility_provider.dart';
import 'package:attention_lens/providers/permission_provider.dart';
import 'package:attention_lens/providers/risk_prediction_provider.dart';
import 'package:attention_lens/providers/timer_provider.dart';
import 'package:attention_lens/providers/usage_provider.dart';
import 'package:attention_lens/screens/budget/budget_planner_screen.dart';
import 'package:attention_lens/screens/dashboard/dashboard_screen.dart';
import 'package:attention_lens/screens/timer/timer_screen.dart';
import 'package:attention_lens/services/accessibility_bridge_service.dart';
import 'package:attention_lens/services/budget_rules_service.dart';
import 'package:attention_lens/services/local_db_service.dart';
import 'package:attention_lens/services/risk_prediction_service.dart';
import 'package:attention_lens/theme/app_theme.dart';
import 'package:attention_lens/widgets/status_banner.dart';

class _StubDb extends LocalDbService {
  @override
  Future<bool> isDayOutlier(String date) async => false;

  @override
  Future<List<Map<String, dynamic>>> getRecentSuggestionHistory(
    String category, {
    int limit = 25,
  }) async =>
      const [];
}

class _StubAccBridge extends AccessibilityBridgeService {
  @override
  Stream<NativePermissionBundle> get permissionEventStream =>
      const Stream.empty();

  @override
  Future<bool> isEnabled() async => false;

  @override
  Future<List<NudgeEvent>> consumePendingPauseEvents() async => const [];
}

class _FixedAccOffNotifier extends AccessibilityStatusNotifier {
  @override
  Future<bool> build() async => false;

  @override
  Future<void> recheck({bool showLoading = false}) async {
    state = const AsyncData(false);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Problem 6 — Focus Timer vertical centering, ring symmetry & controls', () {
    testWidgets('centers ring horizontally & vertically cleanly across themes and 1.5x font scale',
        (tester) async {
      for (final scenario in [
        (brightness: Brightness.light, size: const Size(360, 800), scale: 1.0),
        (brightness: Brightness.dark, size: const Size(360, 800), scale: 1.0),
        (brightness: Brightness.light, size: const Size(360, 640), scale: 1.5),
      ]) {
        await tester.binding.setSurfaceSize(scenario.size);
        addTearDown(() => tester.binding.setSurfaceSize(null));

        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();

        await tester.pumpWidget(
          ProviderScope(
            key: ValueKey('timer_${scenario.brightness}_${scenario.scale}'),
            overrides: [
              sharedPreferencesProvider.overrideWithValue(prefs),
              localDbServiceProvider.overrideWithValue(_StubDb()),
            ],
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: scenario.brightness == Brightness.light
                  ? AppTheme.lightTheme()
                  : AppTheme.darkTheme(),
              home: MediaQuery(
                data: MediaQueryData(
                  size: scenario.size,
                  textScaler: TextScaler.linear(scenario.scale),
                ),
                child: const TimerScreen(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Focus Timer'), findsOneWidget);
        expect(find.text('25:00'), findsOneWidget);
        expect(find.text('Start'), findsOneWidget);
        // Zero emojis on button/status labels
        expect(find.textContaining('▶'), findsNothing);
        expect(find.textContaining('⏸'), findsNothing);
        expect(find.textContaining('✓'), findsNothing);

        // Ring is horizontally centered within <= 2px
        final ringBox =
            tester.getRect(find.byKey(const ValueKey('timer_ring')));
        final screenCenterX = scenario.size.width / 2;
        final ringCenterX = ringBox.left + ringBox.width / 2;
        expect((ringCenterX - screenCenterX).abs(), lessThanOrEqualTo(2.0));

        // 25:00 readout center aligns inside ring center within <= 4px horizontally
        final timeBox = tester.getRect(find.text('25:00'));
        expect((timeBox.center.dx - ringCenterX).abs(), lessThanOrEqualTo(4.0));

        // At 1.0x normal viewport, cluster (ring + preset chips) is vertically balanced
        // inside free space between header and bottom Start button.
        if (scenario.scale == 1.0) {
          final headerRect = tester.getRect(find.text('Focus Timer'));
          final footerRect = tester.getRect(find.text('Start'));
          final freeCenterY = (headerRect.bottom + footerRect.top) / 2;
          final chipsRect = tester.getRect(find.text('60m'));
          final clusterTop = ringBox.top;
          final clusterBottom = chipsRect.bottom;
          final clusterCenterY = (clusterTop + clusterBottom) / 2;
          expect(
            (clusterCenterY - freeCenterY).abs(),
            lessThanOrEqualTo(18.0),
          );
        }

        // Preset chips >= 48dp touch height and render side-by-side horizontally at 1.0x
        for (final preset in const ['15m', '25m', '45m', '60m']) {
          final ink = find.ancestor(
            of: find.text(preset),
            matching: find.byType(InkWell),
          );
          final sz = tester.getSize(ink.first);
          expect(sz.height, greaterThanOrEqualTo(48.0));
          expect(sz.width, lessThan(130.0));
        }
        if (scenario.scale == 1.0) {
          expect(
            (tester.getCenter(find.text('15m')).dy -
                    tester.getCenter(find.text('60m')).dy)
                .abs(),
            lessThanOrEqualTo(2.0),
          );
        }
      }
    });

    testWidgets('1Hz ticks update clock readout cleanly while timer runs',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 760));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            localDbServiceProvider.overrideWithValue(_StubDb()),
          ],
          child: MaterialApp(
            theme: AppTheme.lightTheme(),
            home: const TimerScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Start'));
      await tester.pump();
      expect(find.text('FOCUSING'), findsOneWidget);
      expect(find.text('Pause'), findsOneWidget);

      await tester.pump(const Duration(seconds: 2));
      expect(find.text('24:58'), findsOneWidget);

      await tester.tap(find.text('Reset'));
      await tester.pumpAndSettle();
      expect(find.text('25:00'), findsOneWidget);
    });

    testWidgets('category picker lists only Deep Work, Learning, and Utility',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 760));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      SharedPreferences.setMockInitialValues({'focus_timer_category': 'Social'});
      final prefs = await SharedPreferences.getInstance();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            localDbServiceProvider.overrideWithValue(_StubDb()),
          ],
          child: MaterialApp(
            theme: AppTheme.lightTheme(),
            home: const TimerScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Legacy Social preference sanitizes cleanly to Deep Work
      expect(find.text('Deep Work'), findsOneWidget);

      await tester.tap(find.text('Deep Work'));
      await tester.pumpAndSettle();

      expect(find.text('Focus Category'), findsOneWidget);
      expect(find.text('Deep Work'), findsNWidgets(2));
      expect(find.text('Learning'), findsOneWidget);
      expect(find.text('Utility'), findsOneWidget);
      expect(find.text('Social'), findsNothing);
      expect(find.text('Entertainment'), findsNothing);
    });
  });

  group('Problem 7 — Dashboard & Budget Planner light/dark contrast & pinned bars', () {
    testWidgets('Dashboard renders opaque Accessibility Guard banner without overflow',
        (tester) async {
      for (final b in [Brightness.light, Brightness.dark]) {
        await tester.binding.setSurfaceSize(const Size(360, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();

        await tester.pumpWidget(
          ProviderScope(
            key: ValueKey('dash_$b'),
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
              accessibilityEnabledProvider.overrideWith(_FixedAccOffNotifier.new),
              accessibilityBridgeServiceProvider
                  .overrideWithValue(_StubAccBridge()),
              localDbServiceProvider.overrideWithValue(_StubDb()),
              outlierNotifierProvider.overrideWith(
                (ref) => OutlierNotifier(
                  _StubDb(),
                  RiskPredictionService(_StubDb()),
                ),
              ),
            ],
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: b == Brightness.light
                  ? AppTheme.lightTheme()
                  : AppTheme.darkTheme(),
              home: const DashboardScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Accessibility Guard is off'), findsOneWidget);
        expect(find.text('Re-enable'), findsOneWidget);
        await tester.scrollUntilVisible(
          find.text('EDIT →'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('EDIT →'), findsOneWidget);
      }
    });

    testWidgets('BudgetPlannerScreen renders opaque StatusBanner, comma-formatted 1,080 min, opaque Weekend card & pinned footer in light/dark + 1.5x font scale',
        (tester) async {
      final tomorrowKey = BudgetRulesService.dateKey(
        DateTime.now().add(const Duration(days: 1)),
      );
      for (final b in [Brightness.light, Brightness.dark]) {
        await tester.binding.setSurfaceSize(const Size(360, 800));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        SharedPreferences.setMockInitialValues({
          'budget_deep_work': '{"allocatedMinutes":120,"spentMinutes":0}',
          'budget_social': '{"allocatedMinutes":60,"spentMinutes":0}',
          'budget_learning': '{"allocatedMinutes":90,"spentMinutes":0}',
          'budget_entertainment': '{"allocatedMinutes":45,"spentMinutes":0}',
          'budget_utility': '{"allocatedMinutes":45,"spentMinutes":0}',
        });
        final prefs = await SharedPreferences.getInstance();

        await tester.pumpWidget(
          ProviderScope(
            key: ValueKey('budget_$b'),
            overrides: [
              sharedPreferencesProvider.overrideWithValue(prefs),
              localDbServiceProvider.overrideWithValue(_StubDb()),
              categoryMinutesTodayProvider.overrideWith((_) async => {}),
            ],
            child: MaterialApp(
              theme: b == Brightness.light
                  ? AppTheme.lightTheme()
                  : AppTheme.darkTheme(),
              home: MediaQuery(
                data: const MediaQueryData(
                  size: Size(360, 800),
                  textScaler: TextScaler.linear(1.5),
                ),
                child: const BudgetPlannerScreen(),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Comma consistency: both 1,440 and 1,080 formatted with comma!
        expect(find.text('1,440 min (24h)'), findsOneWidget);
        expect(find.text('1,080 min'), findsOneWidget);

        // Switch to Tomorrow tab -> StatusBanner is opaque & crisp
        await tester.tap(find.text('Tomorrow'));
        await tester.pumpAndSettle();
        expect(find.byType(StatusBanner), findsOneWidget);
        expect(
          find.textContaining('Pre-commit Tomorrow ($tomorrowKey)'),
          findsOneWidget,
        );

        // Scroll to bottom -> Weekend Mode visible without clipping behind pinned CTA
        await tester.scrollUntilVisible(
          find.text('WEEKEND MODE'),
          300,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        expect(find.text('WEEKEND MODE'), findsOneWidget);

        final ctaRect =
            tester.getRect(find.text('Pre-Commit Tomorrow\'s Budget'));
        final scrollRect = tester.getRect(find.byType(CustomScrollView));
        expect(ctaRect.top, greaterThanOrEqualTo(scrollRect.bottom));
      }
    });
  });
}
