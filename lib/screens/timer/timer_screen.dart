import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../theme/app_colors.dart';
import '../../widgets/neubrutalist_button.dart';
import '../../providers/timer_provider.dart';

/// Timer screen — focus / attention timer.
///
/// Backed by [timerProvider] so the countdown survives navigation and
/// app minimisation (state is persisted via SharedPreferences wall-clock).
class TimerScreen extends ConsumerStatefulWidget {
  const TimerScreen({super.key});

  @override
  ConsumerState<TimerScreen> createState() => _TimerScreenState();
}

class _TimerScreenState extends ConsumerState<TimerScreen>
    with SingleTickerProviderStateMixin {
  static const _presets = [15, 25, 45, 60];
  static const _categories = ['Deep Work', 'Learning', 'Utility'];
  static const Map<String, Color> _catColors = {
    'Deep Work': AppColors.categoryDeepWork,
    'Learning': AppColors.categoryLearning,
    'Utility': AppColors.categoryUtility,
  };

  late AnimationController _pulseController;
  late Animation<double> _pulseAnimation;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1000),
    )..repeat(reverse: true);
    _pulseAnimation =
        Tween<double>(begin: 0.95, end: 1.05).animate(_pulseController);
    _pulseController.stop();
  }

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final isLight = brightness == Brightness.light;
    final timer = ref.watch(timerProvider);
    final notifier = ref.read(timerProvider.notifier);
    final catColor =
        _catColors[timer.activeCategory] ?? AppColors.categoryDeepWork;

    // Sync pulse animation with running state
    if (timer.isRunning && !_pulseController.isAnimating) {
      _pulseController.repeat(reverse: true);
    } else if (!timer.isRunning && _pulseController.isAnimating) {
      _pulseController.stop();
      _pulseController.reset();
    }

    return Scaffold(
      backgroundColor:
          isLight ? AppColors.lightBackground : AppColors.darkBackground,
      body: SafeArea(
        child: Column(
          children: [
            // ── Top bar ──
            Padding(
              padding:
                  const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
              child: Row(
                children: [
                  Text(
                    'Focus Timer',
                    style: GoogleFonts.spaceGrotesk(
                      fontSize: 22,
                      fontWeight: FontWeight.w900,
                      color: isLight
                          ? AppColors.lightOnBackground
                          : AppColors.darkOnBackground,
                    ),
                  ),
                  const Spacer(),
                  // Category selector
                  GestureDetector(
                    onTap: () =>
                        _showCategorySheet(context, brightness, notifier),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: catColor.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: isLight
                              ? AppColors.lightBorder
                              : AppColors.darkBorder,
                          width: 2,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.lens_blur, color: catColor, size: 16),
                          const SizedBox(width: 6),
                          Text(
                            timer.activeCategory,
                            style: GoogleFonts.spaceGrotesk(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: catColor,
                            ),
                          ),
                          const SizedBox(width: 4),
                          Icon(Icons.expand_more,
                              color: catColor, size: 16),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),

            const Spacer(),

            // ── Circular timer ──
            ScaleTransition(
              scale: timer.isRunning
                  ? _pulseAnimation
                  : const AlwaysStoppedAnimation(1.0),
              child: SizedBox(
                width: 240,
                height: 240,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    SizedBox(
                      width: 240,
                      height: 240,
                      child: CircularProgressIndicator(
                        value: timer.progress,
                        strokeWidth: 10,
                        backgroundColor: isLight
                            ? AppColors.lightBorder
                            : AppColors.darkBorder,
                        valueColor: AlwaysStoppedAnimation<Color>(
                            timer.isFinished
                                ? AppColors.success
                                : catColor),
                      ),
                    ),
                    Container(
                      width: 200,
                      height: 200,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: isLight
                            ? AppColors.lightSurface
                            : AppColors.darkSurface,
                        border: Border.all(
                          color: isLight
                              ? AppColors.lightBorder
                              : AppColors.darkBorder,
                          width: 2,
                        ),
                      ),
                      child: Center(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            if (timer.isFinished)
                              Icon(Icons.check_circle,
                                  color: AppColors.success, size: 40)
                            else
                              Text(
                                timer.timeLabel,
                                style: GoogleFonts.spaceGrotesk(
                                  fontSize: 48,
                                  fontWeight: FontWeight.w900,
                                  color: isLight
                                      ? AppColors.lightOnBackground
                                      : AppColors.darkOnBackground,
                                ),
                              ),
                            Text(
                              timer.isFinished
                                  ? 'DONE! ✓'
                                  : timer.isRunning
                                      ? 'FOCUSING'
                                      : 'PAUSED',
                              style: GoogleFonts.spaceGrotesk(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 2.0,
                                color: timer.isFinished
                                    ? AppColors.success
                                    : isLight
                                        ? AppColors.lightSubtext
                                        : AppColors.darkSubtext,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),

            const SizedBox(height: 40),

            // ── Preset selector (only when stopped) ──
            if (!timer.isRunning && !timer.isFinished) ...[
              Text(
                'SET DURATION',
                style: GoogleFonts.spaceGrotesk(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.5,
                  color: isLight
                      ? AppColors.lightSubtext
                      : AppColors.darkSubtext,
                ),
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: _presets.map((p) {
                  final selected = p == timer.selectedPresetMinutes;
                  return GestureDetector(
                    onTap: () => notifier.setPreset(p),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      margin:
                          const EdgeInsets.symmetric(horizontal: 6),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 10),
                      decoration: BoxDecoration(
                        color:
                            selected ? catColor : Colors.transparent,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: selected
                              ? catColor
                              : isLight
                                  ? AppColors.lightBorder
                                  : AppColors.darkBorder,
                          width: 2,
                        ),
                      ),
                      child: Text(
                        '${p}m',
                        style: GoogleFonts.spaceGrotesk(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: selected
                              ? AppColors.lightOnPrimary
                              : isLight
                                  ? AppColors.lightOnBackground
                                  : AppColors.darkOnBackground,
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
            ],

            // ── Completion message ──
            if (timer.isFinished)
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
                child: Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppColors.success.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                        color: AppColors.success, width: 1.5),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.savings_outlined,
                          color: AppColors.success),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          '${timer.selectedPresetMinutes}m logged to your ${timer.activeCategory} wallet!',
                          style: GoogleFonts.spaceGrotesk(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: AppColors.success,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),

            const Spacer(),

            // ── Controls ──
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Row(
                children: [
                  Expanded(
                    child: NeubrutalistButton.accent(
                      label: timer.isFinished
                          ? '✓ New Session'
                          : timer.isRunning
                              ? '⏸ Pause'
                              : '▶ Start',
                      onPressed: notifier.startStop,
                    ),
                  ),
                  if (timer.isRunning ||
                      timer.secondsLeft < timer.selectedPresetMinutes * 60) ...[
                    const SizedBox(width: 12),
                    GestureDetector(
                      onTap: notifier.reset,
                      child: Container(
                        width: 54,
                        height: 54,
                        decoration: BoxDecoration(
                          color: isLight
                              ? AppColors.lightSurface
                              : AppColors.darkSurface,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: isLight
                                ? AppColors.lightBorder
                                : AppColors.darkBorder,
                            width: 2,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: AppColors.lightShadow
                                  .withValues(alpha: 0.6),
                              offset: const Offset(4, 4),
                            ),
                          ],
                        ),
                        child: Icon(
                          Icons.refresh,
                          color: isLight
                              ? AppColors.lightSubtext
                              : AppColors.darkSubtext,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }

  void _showCategorySheet(BuildContext context, Brightness brightness,
      TimerNotifier notifier) {
    final isLight = brightness == Brightness.light;
    showModalBottomSheet(
      context: context,
      backgroundColor:
          isLight ? AppColors.lightSurface : AppColors.darkSurface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 16),
            Text(
              'Focus Category',
              style: GoogleFonts.spaceGrotesk(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: isLight
                    ? AppColors.lightOnBackground
                    : AppColors.darkOnBackground,
              ),
            ),
            const SizedBox(height: 8),
            ..._categories.map((cat) {
              final color = _catColors[cat]!;
              final currentCategory = ref.read(timerProvider).activeCategory;
              return ListTile(
                leading: Icon(Icons.circle, color: color, size: 14),
                title: Text(
                  cat,
                  style: GoogleFonts.spaceGrotesk(
                    fontWeight: FontWeight.w600,
                    color: isLight
                        ? AppColors.lightOnBackground
                        : AppColors.darkOnBackground,
                  ),
                ),
                trailing: currentCategory == cat
                    ? Icon(Icons.check, color: color)
                    : null,
                onTap: () {
                  notifier.setCategory(cat);
                  Navigator.pop(ctx);
                },
              );
            }),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}
