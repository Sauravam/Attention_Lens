import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../theme/app_colors.dart';
import '../../theme/neubrutalist_decorations.dart';
import '../../widgets/neubrutalist_button.dart';

/// Nudge screen — one widget, two states (hard vs. soft).
///
/// Per implementation plan §5.13–14:
/// - **Hard** (white bg): "ATTENTION ALERT" badge → "BUDGET OVERDRAWN" headline,
///   info card with overspend amount + equivalent activity, "PIVOT TO LEARNING →" CTA → /timer,
///   "🕐 5-MIN RESET" secondary CTA → /timer with 5min preset
///
/// - **Soft** (yellow bg): "AFTERNOON SLUMP?" headline + wavy underline,
///   "Don't scroll, move! ⚡" subtitle, info card with overspend suggestion,
///   "START STRETCH 🏃" CTA → /timer, "CLOSE APP" secondary CTA → dismiss
class NudgeScreen extends StatelessWidget {
  final String severity;

  const NudgeScreen({super.key, required this.severity});

  bool get _isHard => severity == 'hard';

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
    return Scaffold(
      backgroundColor: isLight ? AppColors.lightSurface : AppColors.darkBackground,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            children: [
              const SizedBox(height: 40),

              // Severity badge
              Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  decoration: NeubrutalistDecorations.pillBadge(
                    color: AppColors.primary,
                    borderColor: isLight ? AppColors.lightBorder : AppColors.darkBorder,
                  ),
                  child: Text(
                    'ATTENTION ALERT',
                    style: GoogleFonts.spaceGrotesk(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: AppColors.lightOnPrimary,
                      letterSpacing: 2.0,
                    ),
                  ),
                ),
              ),

              const Spacer(),

              // Headline
              Text(
                'BUDGET\nOVERDRAWN',
                style: GoogleFonts.spaceGrotesk(
                  fontSize: 40,
                  fontWeight: FontWeight.w900,
                  color: isLight ? AppColors.lightOnBackground : AppColors.darkOnBackground,
                  height: 1.1,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 24),

              // Info card — overspend + equivalent activity
              Container(
                padding: const EdgeInsets.all(20),
                decoration: NeubrutalistDecorations.standardCard(brightness: brightness),
                child: Column(
                  children: [
                    Text(
                      'You\'ve overspent 15 mins on Social.',
                      style: GoogleFonts.spaceGrotesk(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: isLight ? AppColors.lightOnBackground : AppColors.darkOnBackground,
                        height: 1.5,
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 12),
                    // Dashed divider
                    Container(
                      height: 1,
                      color: (isLight ? AppColors.lightBorder : AppColors.darkBorder)
                          .withValues(alpha: 0.3),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'In that time, you could have',
                      style: GoogleFonts.spaceGrotesk(
                        fontSize: 14,
                        color: isLight ? AppColors.lightSubtext : AppColors.darkSubtext,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Walked 1km 🚶',
                      style: GoogleFonts.spaceGrotesk(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        color: AppColors.success,
                      ),
                    ),
                  ],
                ),
              ),

              const Spacer(),

              // CTA: Pivot to Learning
              NeubrutalistButton.accent(
                label: 'PIVOT TO LEARNING →',
                onPressed: () => context.go('/timer'),
              ),
              const SizedBox(height: 12),
              // CTA: 5-min reset
              NeubrutalistButton.secondary(
                label: '🕐 5-MIN RESET',
                onPressed: () => context.go('/timer'),
              ),
              const SizedBox(height: 32),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSoft(BuildContext context, Brightness brightness, bool isLight) {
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
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Column(
                children: [
                  const SizedBox(height: 60),
                  const Spacer(),

                  // Headline
                  Text(
                    'AFTERNOON\nSLUMP?',
                    style: GoogleFonts.spaceGrotesk(
                      fontSize: 40,
                      fontWeight: FontWeight.w900,
                      color: AppColors.lightOnBackground,
                      height: 1.1,
                    ),
                    textAlign: TextAlign.center,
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
                    style: GoogleFonts.spaceGrotesk(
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
                          style: GoogleFonts.spaceGrotesk(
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
                          style: GoogleFonts.spaceGrotesk(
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

                  // CTA: Start Stretch
                  NeubrutalistButton.primary(
                    label: 'START STRETCH 🏃',
                    onPressed: () => context.go('/timer'),
                  ),
                  const SizedBox(height: 12),
                  // CTA: Close
                  NeubrutalistButton.secondary(
                    label: 'CLOSE APP',
                    onPressed: () => context.go('/dashboard'),
                  ),
                  const SizedBox(height: 32),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
