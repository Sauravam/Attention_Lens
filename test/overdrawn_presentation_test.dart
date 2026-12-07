import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:attention_lens/providers/accessibility_provider.dart';
import 'package:attention_lens/providers/auth_provider.dart';
import 'package:attention_lens/providers/onboarding_provider.dart';
import 'package:attention_lens/providers/permission_provider.dart';
import 'package:attention_lens/providers/risk_prediction_provider.dart';
import 'package:attention_lens/providers/timer_provider.dart'
    show sharedPreferencesProvider;
import 'package:attention_lens/providers/usage_provider.dart';
import 'package:attention_lens/router/app_router.dart';
import 'package:attention_lens/screens/nudges/nudge_screen.dart';
import 'package:attention_lens/services/accessibility_bridge_service.dart';
import 'package:attention_lens/services/budget_rules_service.dart';
import 'package:attention_lens/services/local_db_service.dart';
import 'package:attention_lens/services/overdrawn_presentation_coordinator.dart';
import 'package:attention_lens/services/risk_prediction_service.dart';
import 'package:attention_lens/widgets/budget_alert_overlay.dart';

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

class _FakeUser extends Fake implements User {
  @override
  final String uid = 'test_uid_overdrawn';
}

class _FakeAccBridge extends AccessibilityBridgeService {
  @override
  Future<bool> isEnabled() async => true;
}

class _AlwaysGrantedPermNotifier extends UsagePermissionNotifier {
  @override
  Future<bool> build() async => true;
}

class _AlwaysEnabledAccNotifier extends AccessibilityStatusNotifier {
  @override
  Future<bool> build() async => true;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('OverdrawnPresentationCoordinator idempotency & routing', () {
    test('normalizes /nudge/hard and query variants to /nudge', () {
      expect(OverdrawnPresentationCoordinator.normalizeRoutePath(null), '/');
      expect(OverdrawnPresentationCoordinator.normalizeRoutePath(''), '/');
      expect(OverdrawnPresentationCoordinator.normalizeRoutePath('/nudge'), '/nudge');
      expect(
        OverdrawnPresentationCoordinator.normalizeRoutePath('/nudge/hard'),
        '/nudge',
      );
      expect(
        OverdrawnPresentationCoordinator.normalizeRoutePath(
          '/nudge/hard?category=social&overspend=12',
        ),
        '/nudge',
      );
      expect(
        OverdrawnPresentationCoordinator.normalizeRoutePath('/dashboard'),
        '/dashboard',
      );
    });

    test('presents exactly once on cold start even with duplicate triggers/resumes', () {
      final coord = OverdrawnPresentationCoordinator();
      const first = OverdrawnPresentationEvent(
        dateKey: '2026-12-03',
        categoryId: 'social',
        eventId: 'alert_social_1',
        source: 'in_app_dialog',
      );
      const duplicateDeepLink = OverdrawnPresentationEvent(
        dateKey: '2026-12-03',
        categoryId: 'social',
        eventId: 'deep_link_social_1',
        source: 'deep_link',
      );
      const secondCategory = OverdrawnPresentationEvent(
        dateKey: '2026-12-03',
        categoryId: 'entertainment',
        eventId: 'alert_ent_1',
        source: 'in_app_dialog',
      );

      // Cannot present when app is backgrounded or already on /nudge/hard.
      expect(
        coord.tryBeginPresentation(first, isAppInForeground: false),
        isFalse,
      );
      expect(
        coord.tryBeginPresentation(
          first,
          isAppInForeground: true,
          currentRoute: '/nudge/hard?category=social',
        ),
        isFalse,
      );

      // First valid cold-start presentation succeeds.
      expect(
        coord.tryBeginPresentation(
          first,
          isAppInForeground: true,
          currentRoute: '/dashboard',
        ),
        isTrue,
      );
      expect(coord.isPresenting, isTrue);

      // Concurrent trigger while already presenting is blocked (even for another category).
      expect(
        coord.tryBeginPresentation(
          secondCategory,
          isAppInForeground: true,
          currentRoute: '/dashboard',
        ),
        isFalse,
      );

      // Dismiss active dialog — resume / replay for SAME category is NOT re-shown.
      coord.markDismissed();
      expect(coord.isPresenting, isFalse);
      expect(
        coord.tryBeginPresentation(
          first,
          isAppInForeground: true,
          currentRoute: '/dashboard',
        ),
        isFalse,
      );
      expect(
        coord.tryBeginPresentation(
          duplicateDeepLink,
          isAppInForeground: true,
          currentRoute: '/dashboard',
        ),
        isFalse,
      );

      // Genuinely distinct overdrawn category CAN present once after dismiss.
      expect(
        coord.tryBeginPresentation(
          secondCategory,
          isAppInForeground: true,
          currentRoute: '/dashboard',
        ),
        isTrue,
      );
      coord.markDismissed();
      expect(
        coord.tryBeginPresentation(
          secondCategory,
          isAppInForeground: true,
          currentRoute: '/dashboard',
        ),
        isFalse,
      );

      // Rollover/reset allows presenting on a new day.
      coord.resetAll();
      expect(coord.tryBeginPresentation(first), isTrue);
    });
  });

  group('BudgetAlertOverlay & NudgeScreen widget checks', () {
    testWidgets('BudgetAlertOverlay renders crisp card without blur or infinite pulse',
        (tester) async {
      var dismissed = false;
      var openedBudget = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: BudgetAlertOverlay(
                categoryName: 'Social',
                categoryId: 'social',
                overspentMinutes: 38,
                allocatedMinutes: 60,
                spentMinutes: 98,
                suggestion: 'You\'re 38m over your 60m Social budget. Start 25m of Deep Work.',
                onDismiss: () => dismissed = true,
                onViewBudget: () => openedBudget = true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('SOCIAL • BUDGET OVERDRAWN'), findsOneWidget);
      expect(find.text('Budget Overdrawn'), findsOneWidget);
      expect(
        find.text("You're 38m over your 60m Social budget."),
        findsOneWidget,
      );
      expect(find.byType(BackdropFilter), findsNothing);

      await tester.tap(find.text('Got it'));
      await tester.pump();
      expect(dismissed, isTrue);

      await tester.tap(find.text('Edit Budget'));
      await tester.pump();
      expect(openedBudget, isTrue);
    });

    testWidgets('GoRouter resolves /nudge/hard cleanly without GoException and updates coordinator',
        (tester) async {
      SharedPreferences.setMockInitialValues({
        OnboardingService.permDoneKey('test_uid_overdrawn'): true,
        OnboardingService.accDoneKey('test_uid_overdrawn'): true,
        OnboardingService.completeKey('test_uid_overdrawn'): true,
      });
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'budget_social',
        '{"allocatedMinutes":60,"spentMinutes":98}',
      );

      final onboarding = OnboardingNotifier(
        prefs,
        checkAccessibility: () async => true,
        initialUid: 'test_uid_overdrawn',
      );
      await onboarding.refresh();

      late ProviderContainer container;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            authStateProvider.overrideWith((ref) => Stream.value(_FakeUser())),
            usagePermissionNotifierProvider
                .overrideWith(_AlwaysGrantedPermNotifier.new),
            usagePermissionGrantedProvider.overrideWith((_) => true),
            accessibilityBridgeServiceProvider
                .overrideWithValue(_FakeAccBridge()),
            accessibilityEnabledProvider
                .overrideWith(_AlwaysEnabledAccNotifier.new),
            onboardingProvider.overrideWith((ref) => onboarding),
            localDbServiceProvider.overrideWithValue(_StubLocalDb()),
            outlierNotifierProvider.overrideWith(
              (ref) => OutlierNotifier(
                _StubLocalDb(),
                RiskPredictionService(_StubLocalDb()),
              ),
            ),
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
          ],
          child: Consumer(
            builder: (context, ref, _) {
              container = ProviderScope.containerOf(context, listen: false);
              final router = ref.watch(appRouterProvider);
              return MaterialApp.router(routerConfig: router);
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      final router = container.read(appRouterProvider);
      final coordinator = container.read(overdrawnPresentationCoordinatorProvider);
      expect(
        coordinator.tryBeginPresentation(
          OverdrawnPresentationEvent(
            dateKey: BudgetRulesService.dateKey(DateTime.now()),
            categoryId: 'social',
            eventId: 'router_test_1',
            source: 'deep_link',
          ),
          currentRoute: '/dashboard',
        ),
        isTrue,
      );

      router.go('/nudge/hard?category=social&overspend=38');
      await tester.pumpAndSettle();

      expect(find.byType(NudgeScreen), findsOneWidget);
      expect(find.text('SOCIAL • BUDGET OVERDRAWN'), findsOneWidget);
      expect(find.textContaining('over your 60m Social budget'), findsOneWidget);

      // Back to Dashboard dismisses screen and releases active presentation lock
      await tester.ensureVisible(find.text('BACK TO DASHBOARD'));
      await tester.tap(find.text('BACK TO DASHBOARD'));
      await tester.pumpAndSettle();
      expect(coordinator.isPresenting, isFalse);
      // Same category replay stays blocked for today unless reset
      expect(
        coordinator.tryBeginPresentation(
          OverdrawnPresentationEvent(
            dateKey: BudgetRulesService.dateKey(DateTime.now()),
            categoryId: 'social',
            eventId: 'router_test_replay',
            source: 'deep_link',
          ),
          currentRoute: '/dashboard',
        ),
        isFalse,
      );
    });
  });
}
