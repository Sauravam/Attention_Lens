import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../providers/timer_provider.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_typography.dart';
import '../../widgets/neubrutalist_button.dart';

/// Focus Timer screen — isolated 1Hz clock updates inside a centered ring,
/// uniform bordered preset chips, and crisp vector icon controls.
class TimerScreen extends ConsumerStatefulWidget {
  final String? initialCategory;
  final int? initialMinutes;

  const TimerScreen({
    super.key,
    this.initialCategory,
    this.initialMinutes,
  });

  @override
  ConsumerState<TimerScreen> createState() => _TimerScreenState();
}

class _TimerScreenState extends ConsumerState<TimerScreen>
    with WidgetsBindingObserver {
  static const List<int> _presets = [15, 25, 45, 60];
  static const _categories = [
    'Deep Work',
    'Learning',
    'Utility',
  ];

  static const _catToId = {
    'Deep Work': 'deep_work',
    'Learning': 'learning',
    'Utility': 'utility',
  };

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _applyInitialDeepLink();
  }

  @override
  void didUpdateWidget(covariant TimerScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialCategory != widget.initialCategory ||
        oldWidget.initialMinutes != widget.initialMinutes) {
      _applyInitialDeepLink();
    }
  }

  void _applyInitialDeepLink() {
    if (widget.initialCategory != null || widget.initialMinutes != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ref.read(timerProvider.notifier).configureFromDeepLink(
              category: widget.initialCategory,
              minutes: widget.initialMinutes,
            );
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      ref.read(timerProvider.notifier).syncClockFromTimestamp();
    }
  }

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final isLight = brightness == Brightness.light;
    final border = isLight ? AppColors.lightBorder : AppColors.darkBorder;
    final fg = isLight ? AppColors.lightOnBackground : AppColors.darkOnBackground;

    // Watch ONLY structural/mode fields here — 1Hz second ticks are scoped to
    // `_TimerRingClockView` so preset chips, header, and buttons don't rebuild every second.
    final activeCategory =
        ref.watch(timerProvider.select((s) => s.activeCategory));
    final isRunning = ref.watch(timerProvider.select((s) => s.isRunning));
    final isFinished = ref.watch(timerProvider.select((s) => s.isFinished));
    final selectedPresetMinutes =
        ref.watch(timerProvider.select((s) => s.selectedPresetMinutes));
    final notifier = ref.read(timerProvider.notifier);

    final catId = _catToId[activeCategory] ?? 'deep_work';
    final catFill = AppColors.categoryAccentFill(catId);
    final catText = AppColors.categoryTextColor(catId, brightness);
    final catSurface = AppColors.categorySurfaceColor(catId, brightness);
    final catBorder = AppColors.categoryBorderColor(catId, brightness);

    return Scaffold(
      backgroundColor:
          isLight ? AppColors.lightBackground : AppColors.darkBackground,
      body: SafeArea(
        child: Column(
          children: [
            // ── Header ──
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Focus Timer',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.spaceGrotesk(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        color: fg,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    flex: 0,
                    child: InkWell(
                      onTap: () =>
                          _showCategorySheet(context, brightness, notifier),
                      borderRadius: BorderRadius.circular(10),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(minHeight: 48),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: catSurface,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: catBorder, width: 2),
                            boxShadow: [
                              BoxShadow(
                                color: isLight
                                    ? AppColors.lightShadow
                                    : AppColors.darkShadow,
                                offset: const Offset(2, 2),
                              ),
                            ],
                          ),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.center_focus_strong_rounded,
                                  color: catText,
                                  size: 16,
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  activeCategory,
                                  style: AppTypography.spaceGrotesk(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: catText,
                                  ),
                                ),
                                const SizedBox(width: 2),
                                Icon(
                                  Icons.keyboard_arrow_down_rounded,
                                  color: catText,
                                  size: 18,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // ── Centered Timer Cluster in Free Space ──
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final compactH = constraints.maxHeight < 400;
                  final ringDiameter = (math.min(
                            constraints.maxWidth - 48,
                            constraints.maxHeight * (compactH ? 0.56 : 0.48),
                          ))
                      .clamp(168.0, 240.0);

                  return SingleChildScrollView(
                    physics: const ClampingScrollPhysics(),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 8,
                    ),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        minHeight: math.max(0.0, constraints.maxHeight - 16),
                      ),
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            _TimerRingClockView(
                              diameter: ringDiameter,
                              catFill: catFill,
                              catText: catText,
                              catId: catId,
                              isRunning: isRunning,
                              isFinished: isFinished,
                              totalSeconds: selectedPresetMinutes * 60,
                            ),
                            const SizedBox(height: 24),
                            if (!isRunning && !isFinished) ...[
                              Text(
                                'SET DURATION',
                                style: AppTypography.spaceGrotesk(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 1.3,
                                  color: isLight
                                      ? AppColors.lightSubtext
                                      : AppColors.darkSubtext,
                                ),
                              ),
                              const SizedBox(height: 12),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                alignment: WrapAlignment.center,
                                children: _presets.map((preset) {
                                  final selected =
                                      preset == selectedPresetMinutes;
                                  return _PresetDurationChip(
                                    label: '${preset}m',
                                    selected: selected,
                                    catId: catId,
                                    onTap: () => notifier.setPreset(preset),
                                  );
                                }).toList(),
                              ),
                            ],
                            if (isFinished) ...[
                              Container(
                                margin: const EdgeInsets.only(top: 16),
                                padding: const EdgeInsets.all(14),
                                decoration: BoxDecoration(
                                  color: AppColors.surfaceSuccess(brightness),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: AppColors.borderSuccess(brightness),
                                    width: 2,
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      Icons.savings_outlined,
                                      color: AppColors.borderSuccess(brightness),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Text(
                                        '${selectedPresetMinutes}m logged to your $activeCategory wallet!',
                                        style: AppTypography.spaceGrotesk(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w700,
                                          color: AppColors.onSurfaceSuccess(
                                            brightness,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),

            // ── Pinned Controls Footer (balanced clearance above nav bar) ──
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 22),
              child: Row(
                children: [
                  Expanded(
                    child: NeubrutalistButton.accent(
                      icon: isFinished
                          ? Icons.refresh_rounded
                          : isRunning
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                      label: isFinished
                          ? 'New Session'
                          : isRunning
                              ? 'Pause'
                              : 'Start',
                      onPressed: notifier.startStop,
                    ),
                  ),
                  if (isRunning ||
                      ref.watch(
                        timerProvider.select(
                          (s) => s.secondsLeft < s.selectedPresetMinutes * 60,
                        ),
                      )) ...[
                    const SizedBox(width: 12),
                    SizedBox(
                      height: 52,
                      child: OutlinedButton.icon(
                        onPressed: notifier.reset,
                        icon: const Icon(Icons.stop_rounded, size: 20),
                        label: Text(
                          'Reset',
                          style: AppTypography.spaceGrotesk(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: fg,
                          ),
                        ),
                        style: OutlinedButton.styleFrom(
                          backgroundColor: isLight
                              ? AppColors.lightSurface
                              : AppColors.darkSurface,
                          side: BorderSide(color: border, width: 2),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showCategorySheet(
    BuildContext context,
    Brightness brightness,
    TimerNotifier notifier,
  ) {
    final isLight = brightness == Brightness.light;
    final fg = isLight ? AppColors.lightOnBackground : AppColors.darkOnBackground;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: isLight ? AppColors.lightSurface : AppColors.darkSurface,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
        side: BorderSide(
          color: isLight ? AppColors.lightBorder : AppColors.darkBorder,
          width: 2,
        ),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 16),
            Text(
              'Focus Category',
              style: AppTypography.spaceGrotesk(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                color: fg,
              ),
            ),
            const SizedBox(height: 8),
            ..._categories.map((cat) {
              final id = _catToId[cat] ?? 'deep_work';
              final swatch = AppColors.categoryAccentFill(id);
              final textCol = AppColors.categoryTextColor(id, brightness);
              final current = ref.read(timerProvider).activeCategory;
              return ListTile(
                leading: Container(
                  width: 14,
                  height: 14,
                  decoration: BoxDecoration(
                    color: swatch,
                    shape: BoxShape.circle,
                    border: Border.all(color: textCol, width: 1.5),
                  ),
                ),
                title: Text(
                  cat,
                  style: AppTypography.spaceGrotesk(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: fg,
                  ),
                ),
                trailing: current == cat
                    ? Icon(Icons.check_rounded, color: textCol)
                    : null,
                onTap: () {
                  notifier.setCategory(cat);
                  Navigator.pop(ctx);
                },
              );
            }),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }
}

/// Dedicated 1Hz ring + tabular clock readout inside a [RepaintBoundary] so second
/// ticks repaint only the timer circle cleanly.
class _TimerRingClockView extends ConsumerWidget {
  final double diameter;
  final Color catFill;
  final Color catText;
  final String catId;
  final bool isRunning;
  final bool isFinished;
  final int totalSeconds;

  const _TimerRingClockView({
    required this.diameter,
    required this.catFill,
    required this.catText,
    required this.catId,
    required this.isRunning,
    required this.isFinished,
    required this.totalSeconds,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final brightness = Theme.of(context).brightness;
    final isLight = brightness == Brightness.light;
    final secondsLeft = ref.watch(timerProvider.select((s) => s.secondsLeft));

    final mins = (secondsLeft ~/ 60).toString().padLeft(2, '0');
    final secs = (secondsLeft % 60).toString().padLeft(2, '0');
    final timeLabel = '$mins:$secs';

    final progress = totalSeconds > 0
        ? (secondsLeft / totalSeconds).clamp(0.0, 1.0)
        : 0.0;
    final activeArcColor =
        isFinished ? AppColors.borderSuccess(brightness) : catFill;
    final emptyTrackColor =
        isLight ? const Color(0xFFE5E7EB) : const Color(0xFF27272A);
    final ringBorderColor = isLight ? AppColors.lightBorder : AppColors.darkBorder;
    final surfaceColor = isLight ? AppColors.lightSurface : AppColors.darkSurface;
    final primaryFg =
        isLight ? AppColors.lightOnBackground : AppColors.darkOnBackground;
    final secondaryFg =
        isLight ? AppColors.lightSubtext : AppColors.darkSubtext;

    final statusLabel = isFinished
        ? 'COMPLETE'
        : isRunning
            ? 'FOCUSING'
            : (secondsLeft < totalSeconds ? 'PAUSED' : 'READY');

    final timeFontSize = (diameter * 0.21).clamp(30.0, 48.0);

    return RepaintBoundary(
      key: const ValueKey('timer_ring'),
      child: SizedBox(
        width: diameter,
        height: diameter,
        child: CustomPaint(
          painter: _TimerRingPainter(
            progress: isFinished ? 1.0 : progress,
            trackColor: emptyTrackColor,
            arcColor: activeArcColor,
            ringOutlineColor: ringBorderColor,
            surfaceColor: surfaceColor,
            strokeWidth: (diameter * 0.065).clamp(10.0, 14.0),
          ),
          child: Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (isFinished)
                    Icon(
                      Icons.check_circle_rounded,
                      color: AppColors.borderSuccess(brightness),
                      size: 42,
                    )
                  else
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        timeLabel,
                        maxLines: 1,
                        style: AppTypography.spaceGrotesk(
                          fontSize: timeFontSize,
                          fontWeight: FontWeight.w800,
                          color: primaryFg,
                          letterSpacing: 1.0,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: isRunning
                          ? AppColors.categorySurfaceColor(catId, brightness)
                          : (isLight
                              ? const Color(0xFFF3F4F6)
                              : const Color(0xFF27272A)),
                      borderRadius: BorderRadius.circular(100),
                      border: Border.all(
                        color: isRunning
                            ? AppColors.categoryBorderColor(catId, brightness)
                            : ringBorderColor,
                        width: 1.2,
                      ),
                    ),
                    child: Text(
                      statusLabel,
                      style: AppTypography.spaceGrotesk(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.1,
                        color: isRunning ? catText : secondaryFg,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TimerRingPainter extends CustomPainter {
  final double progress;
  final Color trackColor;
  final Color arcColor;
  final Color ringOutlineColor;
  final Color surfaceColor;
  final double strokeWidth;

  const _TimerRingPainter({
    required this.progress,
    required this.trackColor,
    required this.arcColor,
    required this.ringOutlineColor,
    required this.surfaceColor,
    required this.strokeWidth,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (math.min(size.width, size.height) - strokeWidth) / 2;

    // Inner clean circle fill
    final fillPaint = Paint()
      ..color = surfaceColor
      ..style = PaintingStyle.fill;
    canvas.drawCircle(center, radius, fillPaint);

    // Neutral background track
    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;
    canvas.drawCircle(center, radius, trackPaint);

    // Colored remaining arc starting cleanly from 12 o'clock (-pi / 2)
    if (progress > 0.001) {
      final arcPaint = Paint()
        ..color = arcColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round;
      final rect = Rect.fromCircle(center: center, radius: radius);
      canvas.drawArc(
        rect,
        -math.pi / 2,
        2 * math.pi * progress.clamp(0.0, 1.0),
        false,
        arcPaint,
      );
    }

    // Single subtle outer crisp border
    final borderPaint = Paint()
      ..color = ringOutlineColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    canvas.drawCircle(center, radius + strokeWidth / 2, borderPaint);
  }

  @override
  bool shouldRepaint(_TimerRingPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.trackColor != trackColor ||
      oldDelegate.arcColor != arcColor ||
      oldDelegate.surfaceColor != surfaceColor ||
      oldDelegate.ringOutlineColor != ringOutlineColor;
}

class _PresetDurationChip extends StatelessWidget {
  final String label;
  final bool selected;
  final String catId;
  final VoidCallback onTap;

  const _PresetDurationChip({
    required this.label,
    required this.selected,
    required this.catId,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final isLight = brightness == Brightness.light;
    final border = selected
        ? AppColors.categoryBorderColor(catId, brightness)
        : (isLight ? AppColors.lightBorder : AppColors.darkBorder);
    final bg = selected
        ? AppColors.categorySurfaceColor(catId, brightness)
        : (isLight ? AppColors.lightSurface : AppColors.darkSurface);
    final fg = selected
        ? AppColors.categoryTextColor(catId, brightness)
        : (isLight ? AppColors.lightOnBackground : AppColors.darkOnBackground);

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        constraints: const BoxConstraints(minHeight: 48, minWidth: 60),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: border, width: 2),
          boxShadow: [
            BoxShadow(
              color: isLight ? AppColors.lightShadow : AppColors.darkShadow,
              offset: const Offset(2, 2),
            ),
          ],
        ),
        child: Center(
          widthFactor: 1.0,
          heightFactor: 1.0,
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: AppTypography.spaceGrotesk(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: fg,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ),
    );
  }
}
