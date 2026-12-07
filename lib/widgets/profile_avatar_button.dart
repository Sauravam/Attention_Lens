import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../models/user_profile.dart';
import '../providers/auth_provider.dart';
import '../providers/notification_prefs_provider.dart';
import '../providers/permission_provider.dart';
import '../router/app_router.dart';
import '../services/protection_policy.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';

/// Shared header avatar widget (>= 48dp accessible hit target) showing:
/// - Cached, downscaled user profile photo when signed in with photo URL
/// - Theme-safe contrast initials fallback (or person icon when anonymous)
/// - Subtle status indicator dot when protection is Partial or Off
/// - Guarded `context.push(AppRoutes.account)` preventing double-tap / stack dupes
class ProfileAvatarButton extends ConsumerWidget {
  final VoidCallback? onTap;
  final double visualSize;

  const ProfileAvatarButton({
    super.key,
    this.onTap,
    this.visualSize = 36,
  });

  static DateTime? _lastTapAt;

  /// Clears tap debounce state between isolated widget tests.
  static void resetTapDebounceForTest() => _lastTapAt = null;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final brightness = Theme.of(context).brightness;
    UserProfile? profile;
    try {
      profile = ref.watch(currentProfileProvider);
    } catch (_) {
      // Safe fallback when Firebase isn't initialized in isolated widget tests
      profile = null;
    }

    bool showAttentionDot = false;
    var dotColor = AppColors.warning;
    try {
      final osPerm = ref.watch(permissionProtectionProvider);
      final notifPrefs = ref.watch(notificationPrefsProvider);
      final health = ProtectionHealthSummary.evaluate(
        os: osPerm,
        prefs: notifPrefs,
        cooldown: ProtectionCooldownState(
          targetFeatureKey: osPerm.cooldownTargetFeature,
          untilMs: osPerm.cooldownUntilMs,
        ),
      );
      showAttentionDot =
          !osPerm.isLoading && health.level != ProtectionStatusLevel.full;
      dotColor = health.level == ProtectionStatusLevel.off
          ? AppColors.error
          : AppColors.warning;
    } catch (_) {
      showAttentionDot = false;
    }

    return Semantics(
      button: true,
      label: 'Profile and account',
      child: Tooltip(
        message: 'Profile & Account',
        excludeFromSemantics: true,
        child: Material(
          color: Colors.transparent,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: () => _handleTap(context),
            child: ExcludeSemantics(
              child: SizedBox(
                width: 48,
                height: 48,
                child: Center(
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      ProfileAvatarGraphic(
                        profile: profile,
                        size: visualSize,
                        brightness: brightness,
                      ),
                      if (showAttentionDot)
                        Positioned(
                          right: -1,
                          top: -1,
                          child: Container(
                            width: 11,
                            height: 11,
                            decoration: BoxDecoration(
                              color: dotColor,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: AppColors.backgroundFor(brightness),
                                width: 1.5,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _handleTap(BuildContext context) {
    final now = DateTime.now();
    if (_lastTapAt != null &&
        now.difference(_lastTapAt!).inMilliseconds < 420) {
      return;
    }
    _lastTapAt = now;

    if (onTap != null) {
      onTap!();
      return;
    }

    try {
      final currentPath = GoRouterState.of(context).uri.path;
      if (currentPath == AppRoutes.account) return;
      context.push(AppRoutes.account);
    } catch (_) {
      Navigator.of(context).maybePop();
    }
  }
}

/// Reusable circular avatar visual supporting downscaled cached network images
/// and deterministic initials fallback with >= 4.5:1 contrast.
class ProfileAvatarGraphic extends StatelessWidget {
  final UserProfile? profile;
  final double size;
  final Brightness brightness;
  final double borderWidth;

  const ProfileAvatarGraphic({
    super.key,
    required this.profile,
    required this.size,
    required this.brightness,
    this.borderWidth = 2,
  });

  static String initialsFor(UserProfile? profile) {
    final name = profile?.name.trim() ?? '';
    if (name.isNotEmpty) {
      final parts = name.split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
      if (parts.length >= 2) {
        return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
      }
      return name.substring(0, name.length >= 2 ? 2 : 1).toUpperCase();
    }
    final email = profile?.email.trim() ?? '';
    if (email.isNotEmpty) {
      return email[0].toUpperCase();
    }
    return '';
  }

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 2.0;
    final decodePx = (size * dpr).round().clamp(48, 256);
    final url = profile?.avatarUrl?.trim();
    final initials = initialsFor(profile);
    final borderColor = AppColors.outlineFor(brightness);
    final fillColor = AppColors.surfaceAccent(brightness);
    final textColor = AppColors.accentText(brightness);

    Widget fallbackWidget() {
      if (initials.isNotEmpty) {
        return Center(
          child: Text(
            initials,
            style: AppTypography.spaceGrotesk(
              fontSize: (size * 0.38).clamp(12, 34),
              fontWeight: FontWeight.w800,
              color: textColor,
            ),
          ),
        );
      }
      return Center(
        child: Icon(
          Icons.person_outline,
          size: size * 0.54,
          color: AppColors.primaryText(brightness),
        ),
      );
    }

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: fillColor,
        shape: BoxShape.circle,
        border: Border.all(color: borderColor, width: borderWidth),
      ),
      child: ClipOval(
        child: (url != null && url.isNotEmpty)
            ? Image.network(
                url,
                width: size,
                height: size,
                fit: BoxFit.cover,
                cacheWidth: decodePx,
                cacheHeight: decodePx,
                errorBuilder: (_, _, _) => fallbackWidget(),
              )
            : fallbackWidget(),
      ),
    );
  }
}
