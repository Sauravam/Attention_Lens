import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:attention_lens/providers/accessibility_provider.dart';
import 'package:attention_lens/providers/onboarding_provider.dart';
import 'package:attention_lens/providers/timer_provider.dart'
    show sharedPreferencesProvider;
import 'package:attention_lens/router/app_router.dart';
import 'package:attention_lens/screens/onboarding/accessibility_guard_screen.dart';
import 'package:attention_lens/services/accessibility_bridge_service.dart';

class _FakeAccBridge extends AccessibilityBridgeService {
  final bool enabled;
  _FakeAccBridge(this.enabled);

  @override
  Future<bool> isEnabled() async => enabled;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Problem 1 — Accessibility onboarding guard & UID scoping', () {
    test('new user redirect order enforces Permission -> Accessibility -> Categorize -> Dashboard',
        () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final notifier = OnboardingNotifier(
        prefs,
        checkAccessibility: () async => false,
        initialUid: 'new_uid_1',
      );
      await notifier.refresh();

      // Cannot bypass to dashboard before permissions
      expect(
        resolveRouterRedirect(
          currentPath: AppRoutes.dashboard,
          isLoading: false,
          isSignedIn: true,
          usagePermGranted: false,
          onboarding: notifier.state,
        ),
        AppRoutes.permissionOnboard,
      );

      // Even after usage permission is granted, deep-linking /dashboard bounces to Accessibility Guard
      await notifier.completePermissions();
      expect(
        resolveRouterRedirect(
          currentPath: AppRoutes.dashboard,
          isLoading: false,
          isSignedIn: true,
          usagePermGranted: true,
          onboarding: notifier.state,
        ),
        AppRoutes.accessibilityOnboard,
      );
      expect(
        resolveRouterRedirect(
          currentPath: AppRoutes.insights,
          isLoading: false,
          isSignedIn: true,
          usagePermGranted: true,
          onboarding: notifier.state,
        ),
        AppRoutes.accessibilityOnboard,
      );

      // Step 2 progress survives app kill / reload
      await notifier.setConsent(true);
      await notifier.setAccessibilityStep(2);

      final reloaded = OnboardingNotifier(
        prefs,
        checkAccessibility: () async => false,
        initialUid: 'new_uid_1',
      );
      await reloaded.refresh();
      expect(reloaded.state.accessibilityStep, 2);
      expect(reloaded.state.consentGiven, isTrue);
      expect(reloaded.state.accessibilityDone, isFalse);

      // Completing Accessibility Guard advances to Categorize Apps, not Dashboard yet
      await reloaded.completeAccessibility(skipped: false);
      expect(
        resolveRouterRedirect(
          currentPath: AppRoutes.dashboard,
          isLoading: false,
          isSignedIn: true,
          usagePermGranted: true,
          onboarding: reloaded.state,
        ),
        AppRoutes.categorizeOnboard,
      );

      // Completing Categorize Apps advances to Allowed Apps review step
      await reloaded.completeCategorize();
      expect(
        resolveRouterRedirect(
          currentPath: AppRoutes.dashboard,
          isLoading: false,
          isSignedIn: true,
          usagePermGranted: true,
          onboarding: reloaded.state,
        ),
        AppRoutes.allowedAppsOnboard,
      );

      // Completing Allowed Apps unlocks Dashboard
      await reloaded.completeAllowedApps();
      expect(
        resolveRouterRedirect(
          currentPath: AppRoutes.accessibilityOnboard,
          isLoading: false,
          isSignedIn: true,
          usagePermGranted: true,
          onboarding: reloaded.state,
        ),
        AppRoutes.dashboard,
      );
      expect(
        resolveRouterRedirect(
          currentPath: AppRoutes.dashboard,
          isLoading: false,
          isSignedIn: true,
          usagePermGranted: true,
          onboarding: reloaded.state,
        ),
        isNull,
      );
    });

    test('returning legacy user sees Accessibility Guard once if service is off, and second UID gets full onboarding',
        () async {
      SharedPreferences.setMockInitialValues({
        OnboardingService.kLegacyOnboardingComplete: true,
      });
      final prefs = await SharedPreferences.getInstance();

      // Returning account with Accessibility disabled sees guard once
      final user1 = await OnboardingService.resolveForUser(
        prefs: prefs,
        uid: 'returning_uid',
        accessibilityEnabled: false,
      );
      expect(user1.permDone, isTrue);
      expect(user1.categorizeDone, isTrue);
      expect(user1.accessibilityDone, isFalse);
      expect(
        resolveRouterRedirect(
          currentPath: AppRoutes.dashboard,
          isLoading: false,
          isSignedIn: true,
          usagePermGranted: true,
          onboarding: user1,
        ),
        AppRoutes.accessibilityOnboard,
      );

      // Second account on same device does NOT inherit legacy onboarding_complete
      final user2 = await OnboardingService.resolveForUser(
        prefs: prefs,
        uid: 'second_uid_on_device',
        accessibilityEnabled: false,
      );
      expect(user2.permDone, isFalse);
      expect(user2.accessibilityDone, isFalse);
      expect(user2.categorizeDone, isFalse);
      expect(
        resolveRouterRedirect(
          currentPath: AppRoutes.dashboard,
          isLoading: false,
          isSignedIn: true,
          usagePermGranted: true,
          onboarding: user2,
        ),
        AppRoutes.permissionOnboard,
      );
    });

    test('returning legacy user with Accessibility already ON skips guard',
        () async {
      SharedPreferences.setMockInitialValues({
        OnboardingService.kLegacyOnboardingComplete: true,
      });
      final prefs = await SharedPreferences.getInstance();
      final user = await OnboardingService.resolveForUser(
        prefs: prefs,
        uid: 'returning_active',
        accessibilityEnabled: true,
      );
      expect(user.permDone, isTrue);
      expect(user.accessibilityDone, isTrue);
      expect(user.categorizeDone, isTrue);
    });

    testWidgets(
      'AccessibilityGuardScreen preserves Step 1 -> Step 2 flow and Skip for now',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          OnboardingService.permDoneKey('ui_uid'): true,
        });
        final prefs = await SharedPreferences.getInstance();
        final notifier = OnboardingNotifier(
          prefs,
          checkAccessibility: () async => false,
          initialUid: 'ui_uid',
        );
        await notifier.refresh();

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sharedPreferencesProvider.overrideWithValue(prefs),
              accessibilityBridgeServiceProvider
                  .overrideWithValue(_FakeAccBridge(false)),
              onboardingProvider.overrideWith((ref) => notifier),
            ],
            child: const MaterialApp(home: AccessibilityGuardScreen()),
          ),
        );
        await tester.pumpAndSettle();

        // Step 1 copy + consent switch
        expect(find.text('ACCESSIBILITY GUARD · STEP 1 OF 2'), findsOneWidget);
        expect(find.text('Protect focus &\ncontent limits'), findsOneWidget);
        expect(find.text('Continue to Step 2 →'), findsOneWidget);

        // Enable consent switch and proceed to Step 2
        final switchFinder = find.byType(Switch);
        await tester.ensureVisible(switchFinder);
        await tester.pumpAndSettle();
        await tester.tap(switchFinder);
        await tester.pumpAndSettle();

        final nextBtn = find.text('Continue to Step 2 →');
        await tester.ensureVisible(nextBtn);
        await tester.pumpAndSettle();
        await tester.tap(nextBtn);
        await tester.pumpAndSettle();

        expect(find.text('ACCESSIBILITY GUARD · STEP 2 OF 2'), findsOneWidget);
        expect(
          find.text('Enable Accessibility\nGuard in Settings'),
          findsOneWidget,
        );
        final skipBtn = find.text('Skip for now (overlay-only mode)');
        expect(skipBtn, findsOneWidget);
        expect(notifier.state.accessibilityStep, 2);

        // Skip marks skipped cleanly
        await tester.ensureVisible(skipBtn);
        await tester.pumpAndSettle();
        await tester.tap(skipBtn);
        await tester.pumpAndSettle();
        expect(notifier.state.accessibilityDone, isTrue);
        expect(notifier.state.accessibilitySkipped, isTrue);
      },
    );
  });
}
