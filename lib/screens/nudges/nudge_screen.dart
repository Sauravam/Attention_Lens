import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../providers/budget_provider.dart';
import '../../services/budget_rules_service.dart';
import '../../services/equivalent_activity_service.dart';
import '../../services/overdrawn_presentation_coordinator.dart';
import '../../theme/app_typography.dart';
import '../../theme/app_colors.dart';
import '../../theme/neubrutalist_decorations.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/neubrutalist_button.dart';

/// Nudge screen — one widget, two states (hard vs. soft).
class NudgeScreen extends ConsumerStatefulWidget {
  final String severity;
  final String? categoryId;
  final int? overspendMinutes;
  final String? packageId;
  final String? appName;

  const NudgeScreen({
    super.key,
    required this.severity,
    this.categoryId,
    this.overspendMinutes,
    this.packageId,
    this.appName,
  });

  @override
  ConsumerState<NudgeScreen> createState() => _NudgeScreenState();
}

class _NudgeScreenState extends ConsumerState<NudgeScreen> {
  static const _equiv = EquivalentActivityService();
  OverdrawnPresentationCoordinator? _coordinator;

  bool get _isHard => widget.severity == 'hard';

  @override
  void initState() {
    super.initState();
    _coordinator = ref.read(overdrawnPresentationCoordinatorProvider);
  }

  @override
  void dispose() {
    _coordinator?.markDismissed();
    super.dispose();
  }

  void _dismissAndGo(String route) {
    _coordinator?.markDismissed();
    context.go(route);
  }

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final isLight = brightness == Brightness.light;

    if (_isHard) {
      return _buildHard(context, brightness, isLight);
    } else {
      return _buildSoft(context, brightness, isLight);
    }
  }

  Widget _buildHard(BuildContext context, Brightness brightness, bool isLight) {
    final categories = ref.watch(categoriesProvider);
    final catId = widget.categoryId ?? 'social';
    final matched = categories.where((c) => c.id == catId).firstOrNull;
    final catName = matched?.name ??
        BudgetRulesService.categoryNames[catId] ??
        'Social';
    final budgetMin = matched?.allocatedMinutes ?? 0;
    final spentMin = matched?.spentMinutes ?? (widget.overspendMinutes ?? 15);
    final overMin = widget.overspendMinutes ??
        (spentMin - budgetMin).clamp(0, 1440);
    final eqText = _equiv.forMinutes(overMin);
    final successFg =
        isLight ? const Color(0xFF15803D) : const Color(0xFF86EFAC);

    return Scaffold(
      backgroundColor: isLight ? AppColors.lightSurface : AppColors.darkBackground,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: constraints.maxHeight),
              child: IntrinsicHeight(
                child: Column(
                  children: [
                    const SizedBox(height: 28),

                    // Severity badge
                    Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                        decoration: NeubrutalistDecorations.pillBadge(
                          color: AppColors.primary,
                          borderColor: isLight ? AppColors.lightBorder : AppColors.darkBorder,
                        ),
                        child: Text(
                          '${catName.toUpperCase()} • BUDGET OVERDRAWN',
                          style: AppTypography.spaceGrotesk(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            color: AppColors.lightOnPrimary,
                            letterSpacing: 1.5,
                          ),
                        ),
                      ),
                    ),

                    const Spacer(),

                    const SizedBox(height: 12),
                    if (widget.packageId != null &&
                        widget.packageId!.trim().isNotEmpty) ...[
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          AppIcon(
                            packageId: widget.packageId!,
                            appLabel: widget.appName ?? widget.packageId!,
                            categoryId: catId,
                            size: 38,
                          ),
                          if (widget.appName != null &&
                              widget.appName!.trim().isNotEmpty) ...[
                            const SizedBox(width: 10),
                            Flexible(
                              child: Text(
                                widget.appName!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppTypography.spaceGrotesk(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w800,
                                  color: isLight
                                      ? AppColors.lightOnBackground
                                      : AppColors.darkOnBackground,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 12),
                    ],
                    // Headline
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        'BUDGET\nOVERDRAWN',
                        style: AppTypography.spaceGrotesk(
                          fontSize: 40,
                          fontWeight: FontWeight.w900,
                          color: isLight ? AppColors.lightOnBackground : AppColors.darkOnBackground,
                          height: 1.1,
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ),
                    const SizedBox(height: 24),

                    // Info card — real overspend + equivalent activity
                    Container(
                      padding: const EdgeInsets.all(20),
                      decoration: NeubrutalistDecorations.standardCard(brightness: brightness),
                      child: Column(
                        children: [
                          Text(
                            budgetMin > 0
                                ? "You're ${overMin}m over your ${budgetMin}m $catName budget."
                                : "You've used ${spentMin}m on $catName today (0m budget).",
                            style: AppTypography.spaceGrotesk(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: isLight ? AppColors.lightOnBackground : AppColors.darkOnBackground,
                              height: 1.45,
                            ),
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 12),
                          Container(
                            height: 1,
                            color: (isLight ? AppColors.lightBorder : AppColors.darkBorder)
                                .withValues(alpha: 0.3),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            'In that time, you could have:',
                            style: AppTypography.spaceGrotesk(
                              fontSize: 14,
                              color: isLight ? AppColors.lightSubtext : AppColors.darkSubtext,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            eqText,
                            style: AppTypography.spaceGrotesk(
                              fontSize: 20,
                              fontWeight: FontWeight.w800,
                              color: successFg,
                            ),
                          ),
                        ],
                      ),
                    ),

                    const Spacer(),
                    const SizedBox(height: 16),

                    // CTA: Pivot to Learning
                    NeubrutalistButton.accent(
                      label: 'START 25-MIN LEARNING',
                      onPressed: () => _dismissAndGo('/timer?category=Learning&minutes=25'),
                    ),
                    const SizedBox(height: 12),
                    NeubrutalistButton.secondary(
                      label: 'BACK TO DASHBOARD',
                      onPressed: () => _dismissAndGo('/dashboard'),
                    ),
                    const SizedBox(height: 24),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSoft(BuildContext context, Brightness brightness, bool isLight) {
    final catId = widget.categoryId ?? 'social';
    return Scaffold(
      backgroundColor: AppColors.nudgeYellow,
      body: SafeArea(
        child: Stack(
          children: [
            // Decorative shapes
            Positioned(
              top: 60,
              right: 30,
              child: Container(
                width: 50,
                height: 50,
                decoration: const BoxDecoration(
                  color: AppColors.success,
                  shape: BoxShape.circle,
                ),
              ),
            ),
            Positioned(
              bottom: 180,
              left: 20,
              child: Transform.rotate(
                angle: 0.785398, // 45 degrees
                child: Container(
                  width: 30,
                  height: 30,
                  color: AppColors.info,
                ),
              ),
            ),
            Positioned(
              top: 200,
              left: 40,
              child: Container(
                width: 35,
                height: 35,
                decoration: const BoxDecoration(
                  color: AppColors.success,
                  shape: BoxShape.circle,
                ),
              ),
            ),
            Positioned(
              bottom: 300,
              right: 25,
              child: Container(
                width: 60,
                height: 24,
                decoration: BoxDecoration(
                  color: AppColors.primary,
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),

            // Main content
            LayoutBuilder(
              builder: (context, constraints) => SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: constraints.maxHeight),
                  child: IntrinsicHeight(
                    child: Column(
                      children: [
                        const SizedBox(height: 40),
                        const Spacer(),

                        const SizedBox(height: 12),
                    if (widget.packageId != null &&
                        widget.packageId!.trim().isNotEmpty) ...[
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          AppIcon(
                            packageId: widget.packageId!,
                            appLabel: widget.appName ?? widget.packageId!,
                            categoryId: catId,
                            size: 38,
                          ),
                          if (widget.appName != null &&
                              widget.appName!.trim().isNotEmpty) ...[
                            const SizedBox(width: 10),
                            Flexible(
                              child: Text(
                                widget.appName!,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppTypography.spaceGrotesk(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w800,
                                  color: isLight
                                      ? AppColors.lightOnBackground
                                      : AppColors.darkOnBackground,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 12),
                    ],
                    // Headline
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            'AFTERNOON\nSLUMP?',
                            style: AppTypography.spaceGrotesk(
                              fontSize: 40,
                              fontWeight: FontWeight.w900,
                              color: AppColors.lightOnBackground,
                              height: 1.1,
                            ),
                            textAlign: TextAlign.center,
                          ),
                        ),
                        // Wavy underline effect
                        Container(
                          width: 120,
                          height: 4,
                          margin: const EdgeInsets.only(top: 8),
                          decoration: BoxDecoration(
                            color: AppColors.primary,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          'Don\'t scroll, move! ⚡',
                          style: AppTypography.spaceGrotesk(
                            fontSize: 18,
                            fontWeight: FontWeight.w600,
                            color: AppColors.lightOnBackground,
                          ),
                        ),
                        const SizedBox(height: 24),

                        // Info card
                        Container(
                          padding: const EdgeInsets.all(20),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            border: Border.all(color: AppColors.lightBorder, width: 2),
                            borderRadius: BorderRadius.circular(12),
                            boxShadow: const [
                              BoxShadow(
                                color: AppColors.lightShadow,
                                offset: Offset(4, 4),
                              ),
                            ],
                          ),
                          child: Column(
                            children: [
                              Text(
                                'You\'re 10m over budget.',
                                style: AppTypography.spaceGrotesk(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.lightOnBackground,
                                  height: 1.5,
                                ),
                                textAlign: TextAlign.center,
                              ),
                              const SizedBox(height: 8),
                              Text(
                                'A quick stretch can refocus your attention and help you get back on track.',
                                style: AppTypography.spaceGrotesk(
                                  fontSize: 14,
                                  color: AppColors.lightSubtext,
                                  height: 1.5,
                                ),
                                textAlign: TextAlign.center,
                              ),
                            ],
                          ),
                        ),

                        const Spacer(),
                        const SizedBox(height: 16),

                        // CTA: Start Stretch
                        NeubrutalistButton.primary(
                          label: 'START STRETCH',
                          onPressed: () => _dismissAndGo('/timer'),
                        ),
                        const SizedBox(height: 12),
                        // CTA: Close
                        NeubrutalistButton.secondary(
                          label: 'CLOSE APP',
                          onPressed: () => _dismissAndGo('/dashboard'),
                        ),
                        const SizedBox(height: 24),
                      ],
                    ),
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
