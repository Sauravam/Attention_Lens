import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../providers/auth_provider.dart';
import '../providers/permission_provider.dart';
import '../screens/login/login_screen.dart';
import '../screens/onboarding/permission_screen.dart';
import '../screens/onboarding/categorize_apps_screen.dart';
import '../screens/dashboard/dashboard_screen.dart';
import '../screens/statement/statement_screen.dart';
import '../screens/timer/timer_screen.dart';
import '../screens/insights/insights_screen.dart';
import '../screens/budget/budget_planner_screen.dart';
import '../screens/settings/settings_screen.dart';
import '../screens/settings/account_screen.dart';
import '../screens/settings/notifications_screen.dart';
import '../screens/settings/parental_controls_screen.dart';
import '../screens/nudges/nudge_screen.dart';
import 'app_shell.dart';

// ── Route path constants (single source of truth) ──────────────────────────
abstract final class AppRoutes {
  static const login              = '/login';
  static const permissionOnboard  = '/onboarding/permission';
  static const categorizeOnboard  = '/onboarding/categorize-apps';
  static const permissionCheck    = '/permission-check';
  static const dashboard          = '/dashboard';
  static const statement          = '/statement';
  static const timer              = '/timer';
  static const insights           = '/insights';
  static const settings           = '/settings';
  static const budgetEdit         = '/budget/edit';
  static const account            = '/settings/account';
  static const notifications      = '/settings/notifications';
  static const parental           = '/settings/parental';
  static const nudge              = '/nudge';
}

/// Paths that are reachable without being signed in.
const _publicRoutes = {AppRoutes.login};

/// Paths that are part of onboarding or permission setup.
/// These are allowed through even if usage permission is not yet granted.
const _onboardingRoutes = {
  AppRoutes.permissionOnboard,
  AppRoutes.categorizeOnboard,
  AppRoutes.permissionCheck,
};

/// A [ChangeNotifier] that bridges Riverpod providers to GoRouter's
/// [refreshListenable]. Notifies GoRouter whenever auth state OR
/// usage-permission state changes so the redirect guard re-evaluates.
class _RouterNotifier extends ChangeNotifier {
  _RouterNotifier(this._ref) {
    _ref.listen<AsyncValue>(authStateProvider, (prev, next) {
      notifyListeners();
    });
    // Also refresh when usage permission is granted/revoked
    _ref.listen<AsyncValue<bool>>(usagePermissionNotifierProvider,
        (prev, next) {
      notifyListeners();
    });
  }
  final Ref _ref;
}

final appRouterProvider = Provider<GoRouter>((ref) {
  final notifier = _RouterNotifier(ref);

  return GoRouter(
    initialLocation: AppRoutes.login,

    // Refresh the router whenever auth state changes
    refreshListenable: notifier,

    // ── Global redirect guard ──────────────────────────────────────────────
    redirect: (context, state) {
      final authState = ref.read(authStateProvider);
      final permState = ref.read(usagePermissionNotifierProvider);
      final currentPath = state.matchedLocation;

      // While Firebase or permission check is resolving — don’t redirect
      if (authState.isLoading || permState.isLoading) return null;

      final isSignedIn     = authState.value != null;
      final isPublic       = _publicRoutes.contains(currentPath);
      final isOnboard      = _onboardingRoutes.contains(currentPath);
      final permGranted    = permState.valueOrNull ?? false;

      // 1. Not signed in → always send to login
      if (!isSignedIn) {
        return isPublic ? null : AppRoutes.login;
      }

      // 2. Signed in, trying to visit /login → redirect to dashboard
      if (isPublic) return AppRoutes.dashboard;

      // 3. Signed in + onboarding/permission route → always allowed through
      if (isOnboard) return null;

      // 4. Signed in + usage permission NOT granted → redirect to permission screen
      //    This fires on first install AND if the user later revokes the permission.
      if (!permGranted) return AppRoutes.permissionOnboard;

      // 5. All other cases — let GoRouter handle normally
      return null;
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
        path: AppRoutes.categorizeOnboard,
        builder: (context, state) => const CategorizeAppsScreen(),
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
            pageBuilder: (context, state) =>
                const NoTransitionPage(child: TimerScreen()),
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
        path: AppRoutes.notifications,
        builder: (context, state) => const NotificationsScreen(),
      ),
      GoRoute(
        path: AppRoutes.parental,
        builder: (context, state) => const ParentalControlsScreen(),
      ),
      GoRoute(
        path: AppRoutes.nudge,
        builder: (context, state) {
          final severity =
              state.uri.queryParameters['severity'] ?? 'soft';
          return NudgeScreen(severity: severity);
        },
      ),
      // Standalone permission re-check (reachable any time after onboarding)
      GoRoute(
        path: AppRoutes.permissionCheck,
        builder: (context, state) => const PermissionScreen(),
      ),
    ],
  );
});
