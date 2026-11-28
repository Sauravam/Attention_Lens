import 'package:firebase_auth/firebase_auth.dart';
import 'package:google_sign_in/google_sign_in.dart';
import '../models/user_profile.dart';

/// Firebase Auth repository — the single source of truth for all auth operations.
///
/// Methods throw [FirebaseAuthException] on failure — callers should catch
/// and surface meaningful messages to the UI.
class AuthRepository {
  final FirebaseAuth _auth;
  final GoogleSignIn _googleSignIn;

  AuthRepository({
    FirebaseAuth? auth,
    GoogleSignIn? googleSignIn,
  })  : _auth = auth ?? FirebaseAuth.instance,
        _googleSignIn = googleSignIn ?? GoogleSignIn();

  // ─────────────────────────────────────────────────────────
  // Streams
  // ─────────────────────────────────────────────────────────

  /// Emits the current [User] whenever auth state changes (login / logout).
  Stream<User?> get authStateChanges => _auth.authStateChanges();

  /// The currently signed-in user, or null if unauthenticated.
  User? get currentUser => _auth.currentUser;

  // ─────────────────────────────────────────────────────────
  // Sign-in methods
  // ─────────────────────────────────────────────────────────

  /// Sign in with [email] and [password].
  ///
  /// Throws [FirebaseAuthException] with codes such as:
  ///   `user-not-found`, `wrong-password`, `invalid-email`, `user-disabled`
  Future<UserCredential> signInWithEmail(
    String email,
    String password,
  ) async {
    return _auth.signInWithEmailAndPassword(
      email: email.trim(),
      password: password,
    );
  }

  /// Create a new account with [name], [email], and [password].
  ///
  /// Also updates the Firebase Auth display name immediately after creation.
  /// Throws [FirebaseAuthException] with codes such as:
  ///   `email-already-in-use`, `weak-password`, `invalid-email`
  Future<UserCredential> registerWithEmail(
    String name,
    String email,
    String password,
  ) async {
    final credential = await _auth.createUserWithEmailAndPassword(
      email: email.trim(),
      password: password,
    );
    // Set the display name right away so it's available in currentUser
    await credential.user?.updateDisplayName(name.trim());
    return credential;
  }

  /// Sign in with a Google account via the Google Sign-In SDK.
  ///
  /// Returns null if the user cancelled the picker.
  /// Throws [FirebaseAuthException] on Firebase-side failures.
  Future<UserCredential?> signInWithGoogle() async {
    final googleUser = await _googleSignIn.signIn();
    // User dismissed the picker
    if (googleUser == null) return null;

    final googleAuth = await googleUser.authentication;
    final credential = GoogleAuthProvider.credential(
      accessToken: googleAuth.accessToken,
      idToken: googleAuth.idToken,
    );
    return _auth.signInWithCredential(credential);
  }

  // ─────────────────────────────────────────────────────────
  // Account management
  // ─────────────────────────────────────────────────────────

  /// Send a password-reset email to [email].
  Future<void> sendPasswordResetEmail(String email) async {
    await _auth.sendPasswordResetEmail(email: email.trim());
  }

  /// Update the signed-in user's password.
  /// Requires the user to have signed in recently (reauthenticate first if needed).
  Future<void> updatePassword(String newPassword) async {
    final user = _auth.currentUser;
    if (user == null) throw Exception('No signed-in user');
    await user.updatePassword(newPassword);
  }

  /// Update the signed-in user's display name.
  Future<void> updateDisplayName(String name) async {
    await _auth.currentUser?.updateDisplayName(name.trim());
  }

  /// Sign out of both Firebase Auth and Google Sign-In (if active).
  Future<void> signOut() async {
    await _googleSignIn.signOut();
    await _auth.signOut();
  }

  // ─────────────────────────────────────────────────────────
  // Helper — build a UserProfile from a Firebase User
  // ─────────────────────────────────────────────────────────

  /// Converts a Firebase [User] into a local [UserProfile] for display.
  UserProfile profileFromUser(User user) {
    return UserProfile(
      uid: user.uid,
      name: user.displayName ?? 'Attention Lens User',
      email: user.email ?? '',
      avatarUrl: user.photoURL,
    );
  }
}
