import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../repositories/auth_repository.dart';
import '../models/user_profile.dart';
import '../services/accessibility_bridge_service.dart';

// ─────────────────────────────────────────────────────────────────────────────
// Repository
// ─────────────────────────────────────────────────────────────────────────────

/// Single instance of [AuthRepository], injected throughout the app.
final authRepositoryProvider = Provider<AuthRepository>((ref) {
  return AuthRepository();
});

// ─────────────────────────────────────────────────────────────────────────────
// Auth state — the GoRouter redirect key
// ─────────────────────────────────────────────────────────────────────────────

/// Streams the Firebase [User] (or null on sign-out).
///
/// This is the provider the GoRouter `redirect` callback listens to.
/// AsyncLoading = Firebase hasn't resolved yet → no redirect.
/// AsyncData(null) = signed out → redirect to /login.
/// AsyncData(user) = signed in → redirect to /dashboard.
final authStateProvider = StreamProvider<User?>((ref) {
  return ref.watch(authRepositoryProvider).authStateChanges;
});

// ─────────────────────────────────────────────────────────────────────────────
// Derived providers
// ─────────────────────────────────────────────────────────────────────────────

/// The current Firebase [User] synchronously (nullable).
///
/// Use this in widgets that don't need to react to sign-in/sign-out transitions
/// but just need to read the current uid (e.g., Firestore queries).
final currentUserProvider = Provider<User?>((ref) {
  return ref.watch(authStateProvider).value;
});

/// A typed [UserProfile] built from the current Firebase [User].
///
/// Returns null when the user is not signed in.
final currentProfileProvider = Provider<UserProfile?>((ref) {
  final user = ref.watch(currentUserProvider);
  if (user == null) return null;
  return ref.read(authRepositoryProvider).profileFromUser(user);
});

// ─────────────────────────────────────────────────────────────────────────────
// Actions — use these in UI widgets to avoid direct repository access
// ─────────────────────────────────────────────────────────────────────────────

/// Exposes all auth operations as a single injectable object.
final authActionsProvider = Provider<AuthActions>((ref) {
  return AuthActions(ref.watch(authRepositoryProvider));
});

class AuthActions {
  final AuthRepository _repo;

  AuthActions(this._repo);

  /// Sign in with email + password.
  /// Throws [FirebaseAuthException] on failure — catch in the UI layer.
  Future<void> signInWithEmail(String email, String password) =>
      _repo.signInWithEmail(email, password);

  /// Register a new account. Also updates the Firebase display name.
  Future<void> registerWithEmail(
    String name,
    String email,
    String password,
  ) =>
      _repo.registerWithEmail(name, email, password);

  /// Launch Google Sign-In flow. Returns silently if user cancels.
  Future<void> signInWithGoogle() async {
    try {
      await AccessibilityBridgeService().markOAuthGrace();
    } catch (_) {}
    await _repo.signInWithGoogle();
  }

  /// Send a password-reset email.
  Future<void> sendPasswordReset(String email) =>
      _repo.sendPasswordResetEmail(email);

  /// Update the signed-in user's password.
  Future<void> updatePassword(String newPassword) =>
      _repo.updatePassword(newPassword);

  /// Sign out of both Firebase Auth and Google Sign-In.
  Future<void> signOut() => _repo.signOut();
}
