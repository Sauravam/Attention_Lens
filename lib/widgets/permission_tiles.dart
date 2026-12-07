import 'dart:async';
import 'package:flutter/material.dart';
import '../services/permission_guidance.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';

/// Shared Neubrutalist permission status card used across Permission onboarding,
/// Accessibility Guard, and Settings -> Permissions & Protection.
class PermissionStatusCard extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String title;
  final String description;
  final bool isGranted;
  final bool isOptional;
  final bool isSkipped;
  final String actionLabel;
  final VoidCallback onRequest;
  final VoidCallback? onSkip;
  final Brightness brightness;

  const PermissionStatusCard({
    super.key,
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.description,
    required this.isGranted,
    required this.onRequest,
    required this.brightness,
    this.isOptional = false,
    this.isSkipped = false,
    this.actionLabel = 'Grant',
    this.onSkip,
  });

  @override
  Widget build(BuildContext context) {
    final isLight = brightness == Brightness.light;
    final fg = isLight ? AppColors.lightOnBackground : AppColors.darkOnBackground;
    final sub = isLight ? AppColors.lightSubtext : AppColors.darkSubtext;
    final border = isLight ? AppColors.lightBorder : AppColors.darkBorder;
    final surface = isLight ? AppColors.lightSurface : AppColors.darkSurface;

    final badgeBg = isGranted
        ? (isLight ? const Color(0xFFDCFCE7) : const Color(0xFF143521))
        : isSkipped
            ? (isLight ? const Color(0xFFF3F4F6) : const Color(0xFF27272A))
            : isOptional
                ? (isLight ? const Color(0xFFDBEAFE) : const Color(0xFF172554))
                : (isLight ? const Color(0xFFFEE2E2) : const Color(0xFF3B1518));
    final badgeFg = isGranted
        ? (isLight ? const Color(0xFF14532D) : const Color(0xFF86EFAC))
        : isSkipped
            ? (isLight ? const Color(0xFF374151) : const Color(0xFFD4D4D8))
            : isOptional
                ? (isLight ? const Color(0xFF1E3A8A) : const Color(0xFF93C5FD))
                : (isLight ? const Color(0xFF991B1B) : const Color(0xFFFCA5A5));
    final badgeLabel = isGranted
        ? 'ACTIVE'
        : isSkipped
            ? 'SKIPPED'
            : (isOptional ? 'RECOMMENDED' : 'REQUIRED');

    final iconBoxBg = isLight
        ? Color.alphaBlend(
            iconColor.withValues(alpha: 0.16),
            Colors.white,
          )
        : Color.alphaBlend(
            iconColor.withValues(alpha: 0.22),
            const Color(0xFF1E1E24),
          );

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isGranted ? (isLight ? const Color(0xFF15803D) : const Color(0xFF22C55E)) : border,
          width: 2,
        ),
        boxShadow: [
          BoxShadow(
            color: isLight ? AppColors.lightShadow : AppColors.darkShadow,
            offset: const Offset(3, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: iconBoxBg,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: border, width: 1.5),
                ),
                child: Icon(icon, color: iconColor, size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            title,
                            style: AppTypography.spaceGrotesk(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: fg,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: badgeBg,
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: badgeFg, width: 1),
                          ),
                          child: Text(
                            badgeLabel,
                            style: AppTypography.spaceGrotesk(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: badgeFg,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      description,
                      style: AppTypography.spaceGrotesk(
                        fontSize: 13,
                        color: sub,
                        height: 1.38,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (!isGranted) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 48,
                    child: ElevatedButton(
                      onPressed: onRequest,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.primary,
                        foregroundColor: AppColors.lightOnPrimary,
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                          side: BorderSide(color: border, width: 1.5),
                        ),
                      ),
                      child: Text(
                        actionLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.spaceGrotesk(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: AppColors.lightOnPrimary,
                        ),
                      ),
                    ),
                  ),
                ),
                if (isOptional && onSkip != null && !isSkipped) ...[
                  const SizedBox(width: 10),
                  SizedBox(
                    height: 48,
                    child: OutlinedButton(
                      onPressed: onSkip,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: fg,
                        side: BorderSide(color: border, width: 1.5),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                      ),
                      child: Text(
                        'Skip',
                        style: AppTypography.spaceGrotesk(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: fg,
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// 1-tap walkthrough card for Android 13+ sideloaded Restricted Settings locks.
class RestrictedSettingsCard extends StatelessWidget {
  final Brightness brightness;
  final VoidCallback onOpenAppInfo;

  const RestrictedSettingsCard({
    super.key,
    required this.brightness,
    required this.onOpenAppInfo,
  });

  @override
  Widget build(BuildContext context) {
    final isLight = brightness == Brightness.light;
    final bg = isLight ? const Color(0xFFFEF3C7) : const Color(0xFF3B2806);
    final border = isLight ? const Color(0xFFD97706) : const Color(0xFFF59E0B);
    final fg = isLight ? const Color(0xFF451A03) : const Color(0xFFFEF3C7);
    final bodyFg = isLight ? const Color(0xFF78350F) : const Color(0xFFFDE68A);

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: border, width: 2),
        boxShadow: [
          BoxShadow(
            color: isLight ? AppColors.lightShadow : AppColors.darkShadow,
            offset: const Offset(3, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.shield_outlined, color: border, size: 22),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Toggle greyed out? Unlock Restricted Settings',
                  style: AppTypography.spaceGrotesk(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    color: fg,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'Android 13+ blocks Accessibility for apps installed outside Google Play until unlocked:\n'
            '1. Tap "Open App Info" below\n'
            '2. Tap ⋮ (top-right) → Allow restricted settings\n'
            '3. Return here and enable Accessibility Guard',
            style: AppTypography.spaceGrotesk(
              fontSize: 13,
              fontWeight: FontWeight.w500,
              color: bodyFg,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            height: 48,
            child: ElevatedButton.icon(
              onPressed: onOpenAppInfo,
              icon: const Icon(Icons.open_in_new_rounded, size: 18),
              label: Text(
                'Open App Info → ⋮ Allow Restricted',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTypography.spaceGrotesk(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: isLight ? const Color(0xFF92400E) : const Color(0xFFD97706),
                foregroundColor: Colors.white,
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                  side: BorderSide(color: border, width: 1.5),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Collapsible 2–3 line OEM tip card (collapsed by default to stay uncluttered).
class CollapsibleOemHintCard extends StatefulWidget {
  final OemPermissionGuidance guidance;
  final Brightness brightness;
  final bool showAccessibilityHint;
  final bool showBatteryHint;
  final bool initiallyExpanded;

  const CollapsibleOemHintCard({
    super.key,
    required this.guidance,
    required this.brightness,
    this.showAccessibilityHint = true,
    this.showBatteryHint = true,
    this.initiallyExpanded = false,
  });

  @override
  State<CollapsibleOemHintCard> createState() => _CollapsibleOemHintCardState();
}

class _CollapsibleOemHintCardState extends State<CollapsibleOemHintCard> {
  late bool _expanded;

  @override
  void initState() {
    super.initState();
    _expanded = widget.initiallyExpanded;
  }

  @override
  Widget build(BuildContext context) {
    final isLight = widget.brightness == Brightness.light;
    final bg = isLight ? const Color(0xFFE0F2FE) : const Color(0xFF0F2537);
    final border = isLight ? const Color(0xFF0284C7) : const Color(0xFF38BDF8);
    final fg = isLight ? const Color(0xFF0C4A6E) : const Color(0xFFE0F2FE);
    final subFg = isLight ? const Color(0xFF075985) : const Color(0xFFBAE6FD);

    return Container(
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: border, width: 1.5),
        boxShadow: [
          BoxShadow(
            color: isLight ? AppColors.lightShadow : AppColors.darkShadow,
            offset: const Offset(2, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: () => setState(() => _expanded = !_expanded),
            borderRadius: BorderRadius.circular(12),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                child: Row(
                  children: [
                    Icon(Icons.phone_android_rounded, color: border, size: 20),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        '${widget.guidance.vendorName} setup tip',
                        style: AppTypography.spaceGrotesk(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: fg,
                        ),
                      ),
                    ),
                    Icon(
                      _expanded
                          ? Icons.keyboard_arrow_up_rounded
                          : Icons.keyboard_arrow_down_rounded,
                      color: fg,
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (_expanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (widget.showAccessibilityHint)
                    Text(
                      widget.guidance.accessibilityHint,
                      style: AppTypography.spaceGrotesk(
                        fontSize: 13,
                        color: subFg,
                        height: 1.4,
                      ),
                    ),
                  if (widget.showAccessibilityHint && widget.showBatteryHint)
                    const SizedBox(height: 8),
                  if (widget.showBatteryHint)
                    Text(
                      widget.guidance.backgroundBatteryHint,
                      style: AppTypography.spaceGrotesk(
                        fontSize: 13,
                        color: subFg,
                        height: 1.4,
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Interactive Section A card for OS permissions: displays a real Switch
/// reflecting actual Android permission state plus high-contrast status badge.
class OsPermissionSwitchCard extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String title;
  final String description;
  final bool isGranted;
  final bool isOptional;
  final ValueChanged<bool> onSwitchChanged;
  final Brightness brightness;

  const OsPermissionSwitchCard({
    super.key,
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.description,
    required this.isGranted,
    required this.onSwitchChanged,
    required this.brightness,
    this.isOptional = false,
  });

  @override
  Widget build(BuildContext context) {
    final isLight = brightness == Brightness.light;
    final fg = AppColors.primaryText(brightness);
    final sub = AppColors.secondaryText(brightness);
    final border = AppColors.outlineFor(brightness);
    final surface = AppColors.surfaceFor(brightness);

    final badgeBg = isGranted
        ? AppColors.surfaceSuccess(brightness)
        : (isOptional
            ? (isLight ? const Color(0xFFDBEAFE) : const Color(0xFF172554))
            : AppColors.surfaceDanger(brightness));
    final badgeFg = isGranted
        ? AppColors.onSurfaceSuccess(brightness)
        : (isOptional
            ? (isLight ? const Color(0xFF1E3A8A) : const Color(0xFF93C5FD))
            : AppColors.onSurfaceDanger(brightness));
    final badgeLabel =
        isGranted ? 'ACTIVE' : (isOptional ? 'RECOMMENDED' : 'REQUIRED');

    final iconBoxBg = isLight
        ? Color.alphaBlend(iconColor.withValues(alpha: 0.16), Colors.white)
        : Color.alphaBlend(
            iconColor.withValues(alpha: 0.22), const Color(0xFF1E1E24));

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isGranted ? AppColors.borderSuccess(brightness) : border,
          width: 2,
        ),
        boxShadow: [
          BoxShadow(
            color: isLight ? AppColors.lightShadow : AppColors.darkShadow,
            offset: const Offset(3, 3),
          ),
        ],
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: iconBoxBg,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: border, width: 1.5),
            ),
            child: Icon(icon, color: iconColor, size: 22),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      title,
                      style: AppTypography.spaceGrotesk(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: fg,
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: badgeBg,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: badgeFg, width: 1),
                      ),
                      child: Text(
                        badgeLabel,
                        style: AppTypography.spaceGrotesk(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: badgeFg,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 5),
                Text(
                  description,
                  style: AppTypography.spaceGrotesk(
                    fontSize: 13,
                    color: sub,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Semantics(
            label: '$title permission switch',
            toggled: isGranted,
            child: Switch(
              value: isGranted,
              onChanged: onSwitchChanged,
            ),
          ),
        ],
      ),
    );
  }
}

/// Interactive Section B card for in-app protection features with dependency
/// checks ("Needs Accessibility" + Fix CTA) and safe disabled states.
class FeatureToggleSwitchCard extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String title;
  final String description;
  final bool value;
  final String? dependencyBlocker;
  final VoidCallback? onFixDependency;
  final ValueChanged<bool>? onChanged;
  final String? advisoryNote;
  final Brightness brightness;

  const FeatureToggleSwitchCard({
    super.key,
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.description,
    required this.value,
    required this.brightness,
    this.dependencyBlocker,
    this.onFixDependency,
    this.onChanged,
    this.advisoryNote,
  });

  @override
  Widget build(BuildContext context) {
    final isLight = brightness == Brightness.light;
    final fg = AppColors.primaryText(brightness);
    final sub = AppColors.secondaryText(brightness);
    final border = AppColors.outlineFor(brightness);
    final surface = AppColors.surfaceFor(brightness);
    final blocked = dependencyBlocker != null;
    final effectiveValue = blocked ? false : value;

    final iconBoxBg = isLight
        ? Color.alphaBlend(iconColor.withValues(alpha: 0.16), Colors.white)
        : Color.alphaBlend(
            iconColor.withValues(alpha: 0.22), const Color(0xFF1E1E24));

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: effectiveValue ? AppColors.borderSuccess(brightness) : border,
          width: 2,
        ),
        boxShadow: [
          BoxShadow(
            color: isLight ? AppColors.lightShadow : AppColors.darkShadow,
            offset: const Offset(3, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: iconBoxBg,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: border, width: 1.5),
                ),
                child: Icon(icon, color: iconColor, size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: AppTypography.spaceGrotesk(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: fg,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      description,
                      style: AppTypography.spaceGrotesk(
                        fontSize: 13,
                        color: sub,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Semantics(
                label: '$title switch',
                toggled: effectiveValue,
                child: Switch(
                  value: effectiveValue,
                  onChanged: blocked ? null : onChanged,
                ),
              ),
            ],
          ),
          if (blocked) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: AppColors.surfaceWarning(brightness),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: AppColors.borderWarning(brightness),
                ),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      dependencyBlocker!,
                      style: AppTypography.spaceGrotesk(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: AppColors.onSurfaceWarning(brightness),
                      ),
                    ),
                  ),
                  if (onFixDependency != null)
                    ConstrainedBox(
                      constraints: const BoxConstraints(
                        minWidth: 48,
                        minHeight: 36,
                      ),
                      child: TextButton(
                        onPressed: onFixDependency,
                        child: Text(
                          'Fix',
                          style: AppTypography.spaceGrotesk(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: AppColors.accentText(brightness),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ] else if (advisoryNote != null) ...[
            const SizedBox(height: 8),
            Text(
              advisoryNote!,
              style: AppTypography.spaceGrotesk(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: AppColors.onSurfaceWarning(brightness),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

enum HoldToConfirmDisableAction {
  cancelled,
  startCooldown,
  pause15m,
  pause60m,
}

/// Anti-bypass confirmation modal shown when turning OFF core enforcement
/// while Today's budget is committed. Offers quick timed pauses OR a 3-second
/// hold-to-confirm button to start a 10-minute cancellable cool-down.
Future<HoldToConfirmDisableAction> showHoldToConfirmDisableSheet(
  BuildContext context, {
  required String featureLabel,
  required int remainingQuickPauses,
  required int maxQuickPauses,
  Duration holdDuration = const Duration(seconds: 3),
}) async {
  final res = await showModalBottomSheet<HoldToConfirmDisableAction>(
    context: context,
    isScrollControlled: true,
    backgroundColor:
        AppColors.surfaceFor(Theme.of(context).brightness),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
    ),
    builder: (ctx) => _HoldToConfirmDisableSheet(
      featureLabel: featureLabel,
      remainingQuickPauses: remainingQuickPauses,
      maxQuickPauses: maxQuickPauses,
      holdDuration: holdDuration,
    ),
  );
  return res ?? HoldToConfirmDisableAction.cancelled;
}

class _HoldToConfirmDisableSheet extends StatefulWidget {
  final String featureLabel;
  final int remainingQuickPauses;
  final int maxQuickPauses;
  final Duration holdDuration;

  const _HoldToConfirmDisableSheet({
    required this.featureLabel,
    required this.remainingQuickPauses,
    required this.maxQuickPauses,
    required this.holdDuration,
  });

  @override
  State<_HoldToConfirmDisableSheet> createState() =>
      _HoldToConfirmDisableSheetState();
}

class _HoldToConfirmDisableSheetState
    extends State<_HoldToConfirmDisableSheet> {
  Timer? _tick;
  int _elapsedMs = 0;
  double _progress = 0.0;

  void _startHold() {
    _tick?.cancel();
    _elapsedMs = 0;
    const stepMs = 50;
    _tick = Timer.periodic(const Duration(milliseconds: stepMs), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      _elapsedMs += stepMs;
      final p =
          (_elapsedMs / widget.holdDuration.inMilliseconds).clamp(0.0, 1.0);
      setState(() => _progress = p);
      if (p >= 1.0) {
        timer.cancel();
        Navigator.of(context)
            .pop(HoldToConfirmDisableAction.startCooldown);
      }
    });
  }

  void _cancelHold() {
    _tick?.cancel();
    _tick = null;
    _elapsedMs = 0;
    if (mounted && _progress > 0.0) {
      setState(() => _progress = 0.0);
    }
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final fg = AppColors.primaryText(brightness);
    final sub = AppColors.secondaryText(brightness);
    final remainingSecs =
        ((1.0 - _progress) * widget.holdDuration.inMilliseconds / 1000.0)
            .clamp(0.0, widget.holdDuration.inSeconds.toDouble());

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Turn off ${widget.featureLabel}?',
              style: AppTypography.spaceGrotesk(
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: fg,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Today\'s budget is committed. Take a timed pause instead, or hold below for 3 seconds to start a 10-minute cool-down before turning this off.',
              style: AppTypography.spaceGrotesk(
                fontSize: 14,
                color: sub,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'QUICK TIMED PAUSE (${widget.remainingQuickPauses}/${widget.maxQuickPauses} left today)',
              style: AppTypography.spaceGrotesk(
                fontSize: 12,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.8,
                color: sub,
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 48,
                    child: OutlinedButton(
                      onPressed: widget.remainingQuickPauses > 0
                          ? () => Navigator.of(context)
                              .pop(HoldToConfirmDisableAction.pause15m)
                          : null,
                      child: const Text('Pause 15 min'),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: SizedBox(
                    height: 48,
                    child: OutlinedButton(
                      onPressed: widget.remainingQuickPauses > 0
                          ? () => Navigator.of(context)
                              .pop(HoldToConfirmDisableAction.pause60m)
                          : null,
                      child: const Text('Pause 1 hour'),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            Listener(
              onPointerDown: (_) => _startHold(),
              onPointerUp: (_) => _cancelHold(),
              onPointerCancel: (_) => _cancelHold(),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Stack(
                  children: [
                    Container(
                      width: double.infinity,
                      height: 54,
                      decoration: BoxDecoration(
                        color: AppColors.surfaceDanger(brightness),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: AppColors.borderDanger(brightness),
                          width: 2,
                        ),
                      ),
                    ),
                    FractionallySizedBox(
                      widthFactor: _progress,
                      child: Container(
                        height: 54,
                        color: AppColors.error.withValues(alpha: 0.35),
                      ),
                    ),
                    SizedBox(
                      width: double.infinity,
                      height: 54,
                      child: Center(
                        child: Text(
                          _progress > 0
                              ? 'Keep holding… ${remainingSecs.toStringAsFixed(1)}s'
                              : 'Hold 3s to start 10m cool-down',
                          style: AppTypography.spaceGrotesk(
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                            color: AppColors.onSurfaceDanger(brightness),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: TextButton(
                onPressed: () => Navigator.of(context)
                    .pop(HoldToConfirmDisableAction.cancelled),
                child: Text(
                  'Keep Protection On',
                  style: AppTypography.spaceGrotesk(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: fg,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
