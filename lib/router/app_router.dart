import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../providers/accessibility_provider.dart';
import '../providers/auth_provider.dart';
import '../providers/onboarding_provider.dart';
import '../providers/permission_provider.dart';
import '../screens/login/login_screen.dart';
import '../screens/onboarding/accessibility_guard_screen.dart';
import '../screens/onboarding/permission_screen.dart';
import '../screens/onboarding/categorize_apps_screen.dart';
import '../screens/dashboard/dashboard_screen.dart';
import '../screens/statement/statement_screen.dart';
import '../screens/timer/timer_screen.dart';
import '../screens/insights/insights_screen.dart';
import '../screens/budget/budget_planner_screen.dart';
import '../screens/settings/settings_screen.dart';
import '../screens/settings/account_screen.dart';
import '../screens/settings/allowed_apps_screen.dart';
import '../screens/settings/notifications_screen.dart';
import '../screens/settings/permissions_protection_screen.dart';
import '../screens/settings/compatibility_troubleshooter_screen.dart';
import '../screens/settings/overlay_doctor_screen.dart';
import '../screens/nudges/nudge_screen.dart';
import 'app_shell.dart';

// ── Route path constants (single source of truth) ──────────────────────────
abstract final class AppRoutes {
  static const login                = '/login';
  static const permissionOnboard    = '/onboarding/permission';
  static const accessibilityOnboard = '/onboarding/accessibility';
  static const categorizeOnboard    = '/onboarding/categorize-apps';
  static const allowedAppsOnboard   = '/onboarding/allowed-apps';
  static const permissionCheck      = '/permission-check';
  static const dashboard            = '/dashboard';
  static const statement            = '/statement';
  static const timer                = '/timer';
  static const insights             = '/insights';
  static const settings             = '/settings';
  static const budgetEdit           = '/budget/edit';
  static const account              = '/settings/account';
  static const allowedApps          = '/settings/allowed-apps';
  static const notifications        = '/settings/notifications';
  static const permissionsProtection = '/settings/permissions-protection';
  static const compatibilityHelp    = '/settings/compatibility-help';
  static const overlayDoctor        = '/settings/overlay-doctor';
  static const nudge                = '/nudge';
  static const nudgeHard            = '/nudge/hard';
}

/// Pure, testable router redirect resolver enforcing onboarding order:
/// Login -> Permission -> Accessibility Guard (Step 1 & 2) -> Categorize -> Dashboard.
String? resolveRouterRedirect({
  required String currentPath,
  required bool isLoading,
  required bool isSignedIn,
  required bool usagePermGranted,
  required OnboardingState onboarding,
}) {
  if (isLoading) return null;

  if (!isSignedIn) {
    return currentPath == AppRoutes.login ? null : AppRoutes.login;
  }

  if (!usagePermGranted || !onboarding.permDone) {
    return currentPath == AppRoutes.permissionOnboard
        ? null
        : AppRoutes.permissionOnboard;
  }

  if (!onboarding.accessibilityDone) {
    return currentPath == AppRoutes.accessibilityOnboard
        ? null
        : AppRoutes.accessibilityOnboard;
  }

  if (!onboarding.categorizeDone) {
    return currentPath == AppRoutes.categorizeOnboard
        ? null
        : AppRoutes.categorizeOnboard;
  }

  if (!onboarding.allowedAppsDone) {
    return currentPath == AppRoutes.allowedAppsOnboard
        ? null
        : AppRoutes.allowedAppsOnboard;
  }

  // Signed in and fully onboarded: bounce out of login / onboarding routes.
  if (currentPath == AppRoutes.login ||
      currentPath == AppRoutes.permissionOnboard ||
      currentPath == AppRoutes.accessibilityOnboard ||
      currentPath == AppRoutes.categorizeOnboard ||
      currentPath == AppRoutes.allowedAppsOnboard) {
    return AppRoutes.dashboard;
  }

  return null;
}

/// A [ChangeNotifier] that bridges Riverpod providers to GoRouter's
/// [refreshListenable]. Notifies GoRouter whenever auth state, usage-permission
/// state, onboarding progress, or Accessibility Guard state changes.
class _RouterNotifier extends ChangeNotifier {
  _RouterNotifier(this._ref) {
    _ref.listen<AsyncValue>(authStateProvider, (prev, next) {
      notifyListeners();
    });
    _ref.listen<AsyncValue<bool>>(usagePermissionNotifierProvider,
        (prev, next) {
      notifyListeners();
    });
    _ref.listen<OnboardingState>(onboardingProvider, (prev, next) {
      notifyListeners();
    });
    _ref.listen<AsyncValue<bool>>(accessibilityEnabledProvider, (prev, next) {
      notifyListeners();
    });
  }
  final Ref _ref;
}

final appRouterProvider = Provider<GoRouter>((ref) {
  final notifier = _RouterNotifier(ref);

  return GoRouter(
    initialLocation: AppRoutes.login,

    // Refresh the router whenever auth, permission, or onboarding state changes.
    refreshListenable: notifier,

    // ── Global redirect guard ──────────────────────────────────────────────
    redirect: (context, state) {
      final authState = ref.read(authStateProvider);
      final permState = ref.read(usagePermissionNotifierProvider);
      final onboarding = ref.read(onboardingProvider);
      final currentPath = state.matchedLocation;

      return resolveRouterRedirect(
        currentPath: currentPath,
        isLoading:
            authState.isLoading || permState.isLoading || onboarding.isLoading,
        isSignedIn: authState.value != null,
        usagePermGranted: permState.valueOrNull ?? false,
        onboarding: onboarding,
      );
    },

    routes: [
      // ── Auth ──────────────────────────────────────────────────────────────
      GoRoute(
        path: AppRoutes.login,
        builder: (context, state) => const LoginScreen(),
      ),

      // ── Onboarding ────────────────────────────────────────────────────────
      GoRoute(
        path: AppRoutes.permissionOnboard,
        builder: (context, state) => const PermissionScreen(),
      ),
      GoRoute(
        path: AppRoutes.accessibilityOnboard,
        builder: (context, state) => const AccessibilityGuardScreen(),
      ),
      GoRoute(
        path: AppRoutes.categorizeOnboard,
        builder: (context, state) => const CategorizeAppsScreen(),
      ),
      GoRoute(
        path: AppRoutes.allowedAppsOnboard,
        builder: (context, state) => const AllowedAppsScreen(isOnboarding: true),
      ),

      // ── Main app shell (bottom nav) ───────────────────────────────────────
      ShellRoute(
        builder: (context, state, child) => AppShell(child: child),
        routes: [
          GoRoute(
            path: AppRoutes.dashboard,
            pageBuilder: (context, state) =>
                const NoTransitionPage(child: DashboardScreen()),
          ),
          GoRoute(
            path: AppRoutes.statement,
            pageBuilder: (context, state) =>
                const NoTransitionPage(child: StatementScreen()),
          ),
          GoRoute(
            path: AppRoutes.timer,
            pageBuilder: (context, state) {
              final cat = state.uri.queryParameters['category'];
              final minStr = state.uri.queryParameters['minutes'];
              final mins = minStr != null ? int.tryParse(minStr) : null;
              return NoTransitionPage(
                child: TimerScreen(
                  initialCategory: cat,
                  initialMinutes: mins,
                ),
              );
            },
          ),
          GoRoute(
            path: AppRoutes.insights,
            pageBuilder: (context, state) =>
                const NoTransitionPage(child: InsightsScreen()),
          ),
          GoRoute(
            path: AppRoutes.settings,
            pageBuilder: (context, state) =>
                const NoTransitionPage(child: SettingsScreen()),
          ),
        ],
      ),

      // ── Push routes (no bottom nav) ───────────────────────────────────────
      GoRoute(
        path: AppRoutes.budgetEdit,
        builder: (context, state) => const BudgetPlannerScreen(),
      ),
      GoRoute(
        path: AppRoutes.account,
        builder: (context, state) => const AccountScreen(),
      ),
      GoRoute(
        path: AppRoutes.allowedApps,
        builder: (context, state) => const AllowedAppsScreen(isOnboarding: false),
      ),
      GoRoute(
        path: AppRoutes.notifications,
        builder: (context, state) => const NotificationsScreen(),
      ),
      GoRoute(
        path: AppRoutes.nudge,
        builder: (context, state) {
          final severity =
              state.uri.queryParameters['severity'] ?? 'soft';
          final categoryId = state.uri.queryParameters['category'];
          final overspendStr = state.uri.queryParameters['overspend'];
          final overspend = overspendStr != null
              ? int.tryParse(overspendStr)
              : null;
          final pkg = state.uri.queryParameters['package'];
          final appName = state.uri.queryParameters['appName'];
          return NudgeScreen(
            severity: severity,
            categoryId: categoryId,
            overspendMinutes: overspend,
            packageId: pkg,
            appName: appName,
          );
        },
      ),
      GoRoute(
        path: AppRoutes.nudgeHard,
        builder: (context, state) {
          final categoryId = state.uri.queryParameters['category'];
          final overspendStr = state.uri.queryParameters['overspend'];
          final overspend = overspendStr != null
              ? int.tryParse(overspendStr)
              : null;
          final pkg = state.uri.queryParameters['package'];
          final appName = state.uri.queryParameters['appName'];
          return NudgeScreen(
            severity: 'hard',
            categoryId: categoryId,
            overspendMinutes: overspend,
            packageId: pkg,
            appName: appName,
          );
        },
      ),
      // Standalone Permissions & Protection hub (reachable from Settings & Dashboard)
      GoRoute(
        path: AppRoutes.permissionsProtection,
        builder: (context, state) => const PermissionsProtectionScreen(),
      ),
      GoRoute(
        path: AppRoutes.permissionCheck,
        builder: (context, state) => const PermissionsProtectionScreen(),
      ),
      GoRoute(
        path: AppRoutes.compatibilityHelp,
        builder: (context, state) => const CompatibilityTroubleshooterScreen(),
      ),
      GoRoute(
        path: AppRoutes.overlayDoctor,
        builder: (context, state) => const OverlayDoctorScreen(),
      ),
    ],
  );
});
