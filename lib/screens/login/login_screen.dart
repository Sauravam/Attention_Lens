import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../theme/app_typography.dart';
import '../../providers/auth_provider.dart';
import '../../theme/app_colors.dart';
import '../../theme/neubrutalist_decorations.dart';
import '../../widgets/app_logo.dart';
import '../../widgets/neubrutalist_button.dart';

/// Login screen — the app entry point.
///
/// Features the lens/aperture logo hero, email/password form, pink Login CTA,
/// Google Sign-In button, and registration toggle. Decorative Neubrutalist
/// geometric shapes in the background.
class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  final _nameController = TextEditingController();
  final _confirmPasswordController = TextEditingController();
  bool _isSignUp = false;
  bool _obscurePassword = true;
  bool _loading = false;

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    _nameController.dispose();
    _confirmPasswordController.dispose();
    super.dispose();
  }

  void _showError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message, style: AppTypography.spaceGrotesk()),
        backgroundColor: AppColors.error,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
    );
  }

  Future<void> _handleSubmit() async {
    final email = _emailController.text.trim();
    final password = _passwordController.text;

    if (email.isEmpty || password.isEmpty) {
      _showError('Please fill in all fields.');
      return;
    }

    if (_isSignUp) {
      final name = _nameController.text.trim();
      final confirm = _confirmPasswordController.text;
      if (name.isEmpty) { _showError('Please enter your name.'); return; }
      if (password != confirm) { _showError('Passwords do not match.'); return; }
      if (password.length < 6) { _showError('Password must be at least 6 characters.'); return; }
    }

    setState(() => _loading = true);
    try {
      final actions = ref.read(authActionsProvider);
      if (_isSignUp) {
        await actions.registerWithEmail(
          _nameController.text.trim(),
          email,
          password,
        );
      } else {
        await actions.signInWithEmail(email, password);
      }
      // GoRouter's redirect guard will automatically navigate to /dashboard
    } on FirebaseAuthException catch (e) {
      _showError(_friendlyAuthError(e.code));
    } catch (e) {
      _showError('Something went wrong. Please try again.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _handleGoogleSignIn() async {
    setState(() => _loading = true);
    try {
      await ref.read(authActionsProvider).signInWithGoogle();
      // GoRouter redirect handles navigation
    } on FirebaseAuthException catch (e) {
      _showError(_friendlyAuthError(e.code));
    } catch (_) {
      // User cancelled — silent
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _handleForgotPassword() async {
    final email = _emailController.text.trim();
    if (email.isEmpty) {
      _showError('Enter your email address first.');
      return;
    }
    try {
      await ref.read(authActionsProvider).sendPasswordReset(email);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Reset email sent to $email',
                style: AppTypography.spaceGrotesk()),
            backgroundColor: AppColors.success,
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8)),
          ),
        );
      }
    } on FirebaseAuthException catch (e) {
      _showError(_friendlyAuthError(e.code));
    }
  }

  String _friendlyAuthError(String code) {
    switch (code) {
      case 'user-not-found':
        return 'No account found with that email.';
      case 'wrong-password':
      case 'invalid-credential':
        return 'Incorrect email or password.';
      case 'email-already-in-use':
        return 'An account with this email already exists.';
      case 'weak-password':
        return 'Password is too weak. Use at least 6 characters.';
      case 'invalid-email':
        return 'Please enter a valid email address.';
      case 'user-disabled':
        return 'This account has been disabled.';
      case 'too-many-requests':
        return 'Too many attempts. Please try again later.';
      case 'network-request-failed':
        return 'Network error. Check your connection.';
      default:
        return 'Authentication error. Please try again.';
    }
  }

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final isLight = brightness == Brightness.light;
    final screenSize = MediaQuery.of(context).size;

    return Scaffold(
      backgroundColor: isLight ? AppColors.lightBackground : AppColors.darkBackground,
      body: Stack(
        children: [
          // ── Decorative background shapes ──
          _DecoShapes(isLight: isLight, screenSize: screenSize),

          // ── Main content ──
          SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Column(
                children: [
                  const SizedBox(height: 48),

                  // ── Logo hero ──
                  const AppLogo.large(),
                  const SizedBox(height: 12),
                  Text(
                    'Attention Lens',
                    style: AppTypography.spaceGrotesk(
                      fontSize: 28,
                      fontWeight: FontWeight.w900,
                      color: isLight ? AppColors.lightOnBackground : AppColors.darkOnBackground,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'SPEND YOUR TIME WISELY',
                    style: AppTypography.spaceGrotesk(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: isLight ? AppColors.lightSubtext : AppColors.darkSubtext,
                      letterSpacing: 3.0,
                    ),
                  ),
                  const SizedBox(height: 36),

                  // ── Login card (hero border) ──
                  Container(
                    padding: const EdgeInsets.all(24),
                    decoration: NeubrutalistDecorations.heroCard(brightness: brightness),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _isSignUp ? 'Create your budget' : 'Login to your budget',
                          style: AppTypography.spaceGrotesk(
                            fontSize: 22,
                            fontWeight: FontWeight.w700,
                            color: isLight ? AppColors.lightOnBackground : AppColors.darkOnBackground,
                          ),
                        ),
                        const SizedBox(height: 24),

                        // Name field (sign-up only)
                        if (_isSignUp) ...[
                          _FieldLabel('FULL NAME', isLight: isLight),
                          const SizedBox(height: 8),
                          _StyledTextField(
                            controller: _nameController,
                            hint: 'Your name',
                            brightness: brightness,
                          ),
                          const SizedBox(height: 16),
                        ],

                        // Email field
                        _FieldLabel('EMAIL ADDRESS', isLight: isLight),
                        const SizedBox(height: 8),
                        _StyledTextField(
                          controller: _emailController,
                          hint: 'you@example.com',
                          keyboardType: TextInputType.emailAddress,
                          brightness: brightness,
                        ),
                        const SizedBox(height: 16),

                        // Password field
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            _FieldLabel('PASSWORD', isLight: isLight),
                            if (!_isSignUp)
                              GestureDetector(
                                onTap: _handleForgotPassword,
                                child: Text(
                                  'FORGOT?',
                                  style: AppTypography.spaceGrotesk(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.accentText(brightness),
                                    decoration: TextDecoration.underline,
                                    letterSpacing: 0.8,
                                  ),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        _StyledTextField(
                          controller: _passwordController,
                          hint: '••••••••',
                          obscure: _obscurePassword,
                          brightness: brightness,
                          suffix: GestureDetector(
                            onTap: () => setState(() => _obscurePassword = !_obscurePassword),
                            child: Icon(
                              _obscurePassword ? Icons.visibility_off_outlined : Icons.visibility_outlined,
                              size: 20,
                              color: isLight ? AppColors.lightSubtext : AppColors.darkSubtext,
                            ),
                          ),
                        ),

                        // Confirm password (sign-up only)
                        if (_isSignUp) ...[
                          const SizedBox(height: 16),
                          _FieldLabel('CONFIRM PASSWORD', isLight: isLight),
                          const SizedBox(height: 8),
                          _StyledTextField(
                            controller: _confirmPasswordController,
                            hint: '••••••••',
                            obscure: true,
                            brightness: brightness,
                          ),
                        ],

                        const SizedBox(height: 24),

                        // Login / Sign Up CTA (pink)
                        _loading
                            ? const Center(
                                child: Padding(
                                  padding: EdgeInsets.all(8),
                                  child: CircularProgressIndicator(),
                                ),
                              )
                            : NeubrutalistButton.accent(
                                label: _isSignUp ? 'Create Account' : 'Login',
                                onPressed: _handleSubmit,
                              ),

                        const SizedBox(height: 16),

                        // Divider
                        Row(
                          children: [
                            Expanded(child: Divider(
                              color: isLight ? AppColors.lightBorder : AppColors.darkBorder,
                            )),
                            Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 12),
                              child: Text(
                                'OR',
                                style: AppTypography.spaceGrotesk(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                  color: isLight ? AppColors.lightSubtext : AppColors.darkSubtext,
                                ),
                              ),
                            ),
                            Expanded(child: Divider(
                              color: isLight ? AppColors.lightBorder : AppColors.darkBorder,
                            )),
                          ],
                        ),

                        const SizedBox(height: 16),

                        // Google Sign-In
                        NeubrutalistButton.secondary(
                          label: 'Continue with Google',
                          icon: Icons.g_mobiledata,
                          onPressed: _loading ? null : _handleGoogleSignIn,
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 24),

                  // Toggle login / signup
                  GestureDetector(
                    onTap: () => setState(() => _isSignUp = !_isSignUp),
                    child: RichText(
                      text: TextSpan(
                        style: AppTypography.spaceGrotesk(
                          fontSize: 14,
                          color: isLight ? AppColors.lightOnBackground : AppColors.darkOnBackground,
                        ),
                        children: [
                          TextSpan(text: _isSignUp ? 'Already have an account? ' : 'New here? '),
                          TextSpan(
                            text: _isSignUp ? 'Login' : 'Create an account',
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              decoration: TextDecoration.underline,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                  const SizedBox(height: 48),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// ── Helper widgets ──

class _FieldLabel extends StatelessWidget {
  final String text;
  final bool isLight;

  const _FieldLabel(this.text, {required this.isLight});

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: AppTypography.spaceGrotesk(
        fontSize: 12,
        fontWeight: FontWeight.w700,
        color: isLight ? AppColors.lightOnBackground : AppColors.darkOnBackground,
        letterSpacing: 1.0,
      ),
    );
  }
}

class _StyledTextField extends StatelessWidget {
  final TextEditingController controller;
  final String hint;
  final bool obscure;
  final TextInputType? keyboardType;
  final Brightness brightness;
  final Widget? suffix;

  const _StyledTextField({
    required this.controller,
    required this.hint,
    this.obscure = false,
    this.keyboardType,
    required this.brightness,
    this.suffix,
  });

  @override
  Widget build(BuildContext context) {
    final isLight = brightness == Brightness.light;
    return Container(
      decoration: NeubrutalistDecorations.inputField(brightness: brightness),
      child: TextField(
        controller: controller,
        obscureText: obscure,
        keyboardType: keyboardType,
        style: AppTypography.spaceGrotesk(
          fontSize: 14,
          color: isLight ? AppColors.lightOnBackground : AppColors.darkOnBackground,
        ),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: AppTypography.spaceGrotesk(
            fontSize: 14,
            color: isLight ? AppColors.lightSubtext : AppColors.darkSubtext,
          ),
          border: InputBorder.none,
          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          suffixIcon: suffix,
        ),
      ),
    );
  }
}

/// Decorative Neubrutalist shapes for the login background.
class _DecoShapes extends StatelessWidget {
  final bool isLight;
  final Size screenSize;

  const _DecoShapes({required this.isLight, required this.screenSize});

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        // Top-left pink circle
        Positioned(
          top: -30,
          left: -30,
          child: Container(
            width: 100,
            height: 100,
            decoration: BoxDecoration(
              color: AppColors.primary,
              shape: BoxShape.circle,
              border: Border.all(
                color: isLight ? AppColors.lightBorder : AppColors.darkBorder,
                width: 2,
              ),
            ),
          ),
        ),
        // Top-right black circle with eye motif
        Positioned(
          top: 20,
          right: 30,
          child: Container(
            width: 50,
            height: 50,
            decoration: BoxDecoration(
              color: isLight ? AppColors.lightOnBackground : AppColors.darkOnBackground,
              shape: BoxShape.circle,
            ),
            child: Center(
              child: Container(
                width: 16,
                height: 16,
                decoration: BoxDecoration(
                  color: isLight ? AppColors.lightSurface : AppColors.darkBackground,
                  shape: BoxShape.circle,
                ),
              ),
            ),
          ),
        ),
        // Top-center-left pink circle (smaller)
        Positioned(
          top: 60,
          left: 60,
          child: Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: AppColors.primary.withValues(alpha: 0.6),
              shape: BoxShape.circle,
            ),
          ),
        ),
        // Bottom-right pink circle
        Positioned(
          bottom: 60,
          right: -20,
          child: Container(
            width: 120,
            height: 120,
            decoration: BoxDecoration(
              color: AppColors.primary.withValues(alpha: 0.15),
              shape: BoxShape.circle,
              border: Border.all(
                color: AppColors.primary.withValues(alpha: 0.4),
                width: 2,
              ),
            ),
          ),
        ),
        // Bottom-left black circle
        Positioned(
          bottom: 120,
          left: 10,
          child: Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
              color: isLight ? AppColors.lightOnBackground : AppColors.darkOnBackground,
              shape: BoxShape.circle,
            ),
          ),
        ),
      ],
    );
  }
}
