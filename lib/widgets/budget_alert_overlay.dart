import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../theme/app_colors.dart';

/// Beautiful full-screen overlay that fires when a category exceeds its
/// committed budget. Shows the category, overspend amount, an AI suggestion,
/// and two action buttons.
class BudgetAlertOverlay extends StatefulWidget {
  final String categoryName;
  final String categoryId;
  final int overspentMinutes;
  final String suggestion;
  final VoidCallback onDismiss;
  final VoidCallback onViewBudget;

  const BudgetAlertOverlay({
    super.key,
    required this.categoryName,
    required this.categoryId,
    required this.overspentMinutes,
    required this.suggestion,
    required this.onDismiss,
    required this.onViewBudget,
  });

  /// Show as a modal route over the current screen.
  static Future<void> show(
    BuildContext context, {
    required String categoryName,
    required String categoryId,
    required int overspentMinutes,
    required String suggestion,
    required VoidCallback onViewBudget,
  }) {
    return showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Budget Alert',
      barrierColor: Colors.black87,
      transitionDuration: const Duration(milliseconds: 350),
      transitionBuilder: (ctx, anim, _, child) => SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0, 1),
          end: Offset.zero,
        ).animate(CurvedAnimation(parent: anim, curve: Curves.easeOutCubic)),
        child: child,
      ),
      pageBuilder: (ctx, anim1, anim2) => BudgetAlertOverlay(
        categoryName: categoryName,
        categoryId: categoryId,
        overspentMinutes: overspentMinutes,
        suggestion: suggestion,
        onDismiss: () => Navigator.of(ctx).pop(),
        onViewBudget: () {
          Navigator.of(ctx).pop();
          onViewBudget();
        },
      ),
    );
  }

  @override
  State<BudgetAlertOverlay> createState() => _BudgetAlertOverlayState();
}

class _BudgetAlertOverlayState extends State<BudgetAlertOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse;

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 800),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final (icon, color) = _visuals(widget.categoryId);
    final isLight = Theme.of(context).brightness == Brightness.light;

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Container(
            padding: const EdgeInsets.all(28),
            decoration: BoxDecoration(
              color: isLight ? Colors.white : const Color(0xFF1A1A2E),
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: AppColors.error, width: 2.5),
              boxShadow: [
                BoxShadow(
                  color: AppColors.error.withValues(alpha: 0.3),
                  blurRadius: 40,
                  spreadRadius: 4,
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // ── Pulsing warning icon ──
                AnimatedBuilder(
                  animation: _pulse,
                  builder: (ctx2, _) => Transform.scale(
                    scale: 1.0 + _pulse.value * 0.08,
                    child: Container(
                      width: 72,
                      height: 72,
                      decoration: BoxDecoration(
                        color: AppColors.error.withValues(alpha: 0.12),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(icon, color: AppColors.error, size: 36),
                    ),
                  ),
                ),
                const SizedBox(height: 20),

                // ── Title ──
                Text(
                  '⚠️ Budget Overdrawn',
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 22,
                    fontWeight: FontWeight.w900,
                    color: AppColors.error,
                  ),
                ),
                const SizedBox(height: 8),

                // ── Category pill ──
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: color, width: 1.5),
                  ),
                  child: Text(
                    widget.categoryName,
                    style: GoogleFonts.spaceGrotesk(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: color,
                    ),
                  ),
                ),
                const SizedBox(height: 16),

                // ── Overspend amount ──
                RichText(
                  textAlign: TextAlign.center,
                  text: TextSpan(
                    style: GoogleFonts.spaceGrotesk(
                      fontSize: 15,
                      color:
                          isLight ? AppColors.lightOnBackground : Colors.white,
                    ),
                    children: [
                      const TextSpan(text: 'You are '),
                      TextSpan(
                        text: '+${widget.overspentMinutes}m ',
                        style: const TextStyle(
                          color: AppColors.error,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      TextSpan(
                          text: 'over your ${widget.categoryName} budget today.'),
                    ],
                  ),
                ),
                const SizedBox(height: 20),

                // ── AI Suggestion card ──
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: AppColors.primary.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: AppColors.primary.withValues(alpha: 0.3),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.psychology_outlined,
                              color: AppColors.primary, size: 16),
                          const SizedBox(width: 6),
                          Text(
                            'AI SUGGESTION',
                            style: GoogleFonts.spaceGrotesk(
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 1.2,
                              color: AppColors.primary,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        widget.suggestion,
                        style: GoogleFonts.spaceGrotesk(
                          fontSize: 14,
                          height: 1.5,
                          color: isLight
                              ? AppColors.lightOnBackground
                              : Colors.white70,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 24),

                // ── Action buttons ──
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: widget.onDismiss,
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          side: BorderSide(
                            color: isLight
                                ? AppColors.lightBorder
                                : AppColors.darkBorder,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        child: Text(
                          'Got it',
                          style: GoogleFonts.spaceGrotesk(
                            fontWeight: FontWeight.w700,
                            color: isLight
                                ? AppColors.lightOnBackground
                                : Colors.white,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: ElevatedButton(
                        onPressed: widget.onViewBudget,
                        style: ElevatedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          backgroundColor: AppColors.primary,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          elevation: 0,
                        ),
                        child: Text(
                          'Edit Budget',
                          style: GoogleFonts.spaceGrotesk(
                              fontWeight: FontWeight.w700),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static (IconData, Color) _visuals(String catId) {
    return switch (catId) {
      'deep_work'     => (Icons.psychology_outlined,    AppColors.categoryDeepWork),
      'social'        => (Icons.chat_bubble_outline,    AppColors.categorySocial),
      'entertainment' => (Icons.play_circle_outline,    AppColors.categoryEntertainment),
      'learning'      => (Icons.school_outlined,        AppColors.categoryLearning),
      _               => (Icons.build_outlined,         AppColors.categoryUtility),
    };
  }
}
