import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../theme/app_typography.dart';
import '../../providers/budget_provider.dart';
import '../../providers/usage_provider.dart';
import '../../services/budget_rules_service.dart';
import '../../theme/app_colors.dart';
import '../../theme/neubrutalist_decorations.dart';
import '../../widgets/sub_page_header.dart';
import '../../widgets/category_icon.dart';
import '../../widgets/neubrutalist_button.dart';
import '../../widgets/status_banner.dart';

/// Budget Planner screen — set daily time budgets per category.
///
/// Supports:
/// - #3 Daily lock after "Commit Budget" until 12:00 AM local midnight
/// - #3 Planning and pre-committing Tomorrow's budget while Today is locked
/// - #4 10h (600m) limits for Deep Work & Learning, 4h (240m) for others
/// - #4 Inline 24h (1,440m) total budget validation & Commit guard
class BudgetPlannerScreen extends ConsumerStatefulWidget {
  const BudgetPlannerScreen({super.key});

  @override
  ConsumerState<BudgetPlannerScreen> createState() =>
      _BudgetPlannerScreenState();
}

class _BudgetPlannerScreenState extends ConsumerState<BudgetPlannerScreen> {
  late bool _weekendMode;
  late bool _tomorrowWeekendMode;
  bool _editingTomorrow = false;
  late final AppLifecycleListener _lifecycleListener;

  late Map<String, double> _todayBudgets;
  late Map<String, double> _tomorrowBudgets;

  Map<String, int> get _usedLive {
    final cats = ref.read(categoriesProvider);
    return {
      for (final c in cats) c.id: c.spentMinutes,
    };
  }

  static const _orderedIds = [
    'deep_work',
    'social',
    'learning',
    'entertainment',
    'utility',
  ];

  static const Map<String, Color> _catColors = {
    'deep_work': AppColors.categoryDeepWork,
    'social': AppColors.categorySocial,
    'learning': AppColors.categoryLearning,
    'entertainment': AppColors.categoryEntertainment,
    'utility': AppColors.categoryUtility,
  };

  static const Map<String, IconData> _catIcons = {
    'deep_work': Icons.psychology_outlined,
    'social': Icons.chat_bubble_outline,
    'learning': Icons.school_outlined,
    'entertainment': Icons.play_circle_outline,
    'utility': Icons.build_outlined,
  };

  Map<String, double> get _activeBudgets =>
      _editingTomorrow ? _tomorrowBudgets : _todayBudgets;

  bool get _activeWeekendMode =>
      _editingTomorrow ? _tomorrowWeekendMode : _weekendMode;

  int get _totalAllocated =>
      _activeBudgets.values.fold<int>(0, (s, v) => s + v.round());

  int get _remaining =>
      BudgetRulesService.maxDailyTotalMinutes - _totalAllocated;

  double get _allocatedPct =>
      _totalAllocated / BudgetRulesService.maxDailyTotalMinutes;

  BudgetValidationResult get _validation =>
      BudgetRulesService.validateAllocations({
        for (final id in _orderedIds) id: (_activeBudgets[id] ?? 0).round(),
      });

  @override
  void initState() {
    super.initState();
    final categories = ref.read(categoriesProvider);
    final lockSnapshot = ref.read(budgetLockProvider);

    _todayBudgets = {
      for (final id in _orderedIds)
        id: categories
            .firstWhere(
              (c) => c.id == id,
              orElse: () => throw StateError('Missing category $id'),
            )
            .allocatedMinutes
            .toDouble(),
    };
    _weekendMode = ref.read(activeBudgetProvider).isWeekendMode;

    _tomorrowBudgets = {
      for (final id in _orderedIds)
        id: (lockSnapshot.tomorrowAllocations[id] ??
                _todayBudgets[id] ??
                BudgetRulesService.defaultAllocations[id]!)
            .toDouble(),
    };
    _tomorrowWeekendMode = lockSnapshot.tomorrowWeekendMode;

    WidgetsBinding.instance.addPostFrameCallback((_) => _syncUsage());
    _lifecycleListener = AppLifecycleListener(onResume: _syncUsage);
  }

  @override
  void dispose() {
    _lifecycleListener.dispose();
    super.dispose();
  }

  Future<void> _syncUsage() async {
    if (!mounted) return;
    try {
      await ref.read(budgetActionsProvider).refreshForDate();
      ref.invalidate(categoryMinutesTodayProvider);
      final categoryMinutes =
          await ref.read(categoryMinutesTodayProvider.future);
      if (mounted) {
        ref
            .read(categoriesProvider.notifier)
            .updateSpentMinutes(categoryMinutes);
        final snapshot = ref.read(budgetLockProvider);
        setState(() {
          for (final id in _orderedIds) {
            _todayBudgets[id] = (snapshot.allocations[id] ??
                    BudgetRulesService.defaultAllocations[id]!)
                .toDouble();
            _tomorrowBudgets[id] = (snapshot.tomorrowAllocations[id] ??
                    snapshot.allocations[id] ??
                    BudgetRulesService.defaultAllocations[id]!)
                .toDouble();
          }
          _weekendMode = snapshot.weekendMode;
          _tomorrowWeekendMode = snapshot.tomorrowWeekendMode;
        });
      }
    } catch (_) {}
  }

  Future<void> _save(BuildContext context) async {
    if (!_validation.isValid) return;

    final actions = ref.read(budgetActionsProvider);
    final map = {
      for (final id in _orderedIds) id: (_activeBudgets[id] ?? 0).round(),
    };

    if (_editingTomorrow) {
      await actions.commitTomorrowBudget(
        allocations: map,
        weekendMode: _tomorrowWeekendMode,
      );
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AppColors.success,
            behavior: SnackBarBehavior.floating,
            content: Text(
              'Tomorrow\'s budget pre-committed! Takes effect at 12:00 AM.',
              style: AppTypography.spaceGrotesk(
                fontWeight: FontWeight.w700,
                color: Colors.black,
              ),
            ),
          ),
        );
      }
      return;
    }

    final isLocked = ref.read(isBudgetLockedTodayProvider);
    if (isLocked) return;

    final confirmed = await _confirmCommitDialog(context);
    if (!confirmed || !context.mounted) return;

    await actions.commitBudget(
      allocations: map,
      weekendMode: _weekendMode,
    );
    if (context.mounted) {
      Navigator.of(context).pop();
    }
  }

  Future<bool> _confirmCommitDialog(BuildContext context) async {
    final brightness = Theme.of(context).brightness;
    final isLight = brightness == Brightness.light;
    final res = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor:
            isLight ? AppColors.lightSurface : AppColors.darkSurface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
            color: isLight ? AppColors.lightBorder : AppColors.darkBorder,
            width: 2.5,
          ),
        ),
        title: Row(
          children: [
            const Icon(Icons.lock_outline, color: AppColors.primary),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Commit Today\'s Budget?',
                style: AppTypography.spaceGrotesk(
                  fontWeight: FontWeight.w800,
                  fontSize: 17,
                  color: isLight
                      ? AppColors.lightOnBackground
                      : AppColors.darkOnBackground,
                ),
              ),
            ),
          ],
        ),
        content: Text(
          'You can\'t change this until tomorrow at 12:00 AM. You can still plan tomorrow\'s budget anytime.',
          style: AppTypography.spaceGrotesk(
            fontSize: 13,
            color: isLight ? AppColors.lightSubtext : AppColors.darkSubtext,
            height: 1.4,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(
              'Cancel',
              style: AppTypography.spaceGrotesk(fontWeight: FontWeight.w700),
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primary,
              foregroundColor: Colors.black,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
                side: const BorderSide(color: Colors.black, width: 2),
              ),
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(
              'Lock Budget',
              style: AppTypography.spaceGrotesk(fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ),
    );
    return res ?? false;
  }

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final isLight = brightness == Brightness.light;
    final lockSnapshot = ref.watch(budgetLockProvider);
    final isLoading = lockSnapshot.isLoading;
    final isLockedToday = !isLoading && lockSnapshot.isLockedToday;
    final readOnly = isLoading || (!_editingTomorrow && isLockedToday);
    final validation = _validation;
    final isOver24h = _totalAllocated > BudgetRulesService.maxDailyTotalMinutes;

    return Scaffold(
      backgroundColor:
          isLight ? AppColors.lightBackground : AppColors.darkBackground,
      body: SafeArea(
        child: Column(
          children: [
            // Opaque pinned header + scope tabs with clean divider (zero scroll peek-through)
            Container(
              decoration: BoxDecoration(
                color: isLight
                    ? AppColors.lightBackground
                    : AppColors.darkBackground,
                border: Border(
                  bottom: BorderSide(
                    color: isLight
                        ? AppColors.lightBorder.withValues(alpha: 0.25)
                        : AppColors.darkBorder,
                    width: 1.5,
                  ),
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SubPageHeader(pageTitle: 'Budget'),
                  // ── Today / Tomorrow segmented selector ──
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
                    child: Row(
                      children: [
                        Expanded(
                          child: _ScopeTab(
                            label: isLockedToday ? 'Today (Locked)' : 'Today',
                            icon: isLockedToday
                                ? Icons.lock_outline
                                : Icons.today_outlined,
                            selected: !_editingTomorrow,
                            isLight: isLight,
                            onTap: () =>
                                setState(() => _editingTomorrow = false),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _ScopeTab(
                            label: lockSnapshot.isTomorrowCommitted
                                ? 'Tomorrow ✓'
                                : 'Tomorrow',
                            icon: Icons.event_outlined,
                            selected: _editingTomorrow,
                            isLight: isLight,
                            onTap: () =>
                                setState(() => _editingTomorrow = true),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            Expanded(
              child: CustomScrollView(
                slivers: [
                  // ── Loading / Lock / Tomorrow status banner ──
                  if (isLoading)
                    const SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(20, 4, 20, 8),
                        child: LinearProgressIndicator(
                          minHeight: 3,
                          color: AppColors.primary,
                        ),
                      ),
                    )
                  else if (!_editingTomorrow && isLockedToday)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
                        child: StatusBanner(
                          tone: StatusBannerTone.warning,
                          icon: Icons.lock_outline,
                          title: 'Locked until 12:00 AM',
                          subtitle:
                              'Today\'s budget is committed. Tap Tomorrow to pre-commit next day.',
                          trailing: InkWell(
                            onTap: () => setState(() => _editingTomorrow = true),
                            borderRadius: BorderRadius.circular(100),
                            child: Container(
                              constraints: const BoxConstraints(minHeight: 40),
                              alignment: Alignment.center,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                              decoration: NeubrutalistDecorations.pillBadge(
                                color: AppColors.primary,
                                borderColor: AppColors.lightBorder,
                              ),
                              child: Text(
                                'Plan →',
                                style: AppTypography.spaceGrotesk(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                  color: AppColors.lightOnPrimary,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    )
                  else if (_editingTomorrow)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
                        child: StatusBanner(
                          tone: StatusBannerTone.info,
                          icon: Icons.schedule_outlined,
                          title: lockSnapshot.isTomorrowCommitted
                              ? 'Tomorrow (${lockSnapshot.tomorrowTargetDate}) is pre-committed. You can adjust and re-commit until 12:00 AM.'
                              : 'Pre-commit Tomorrow (${lockSnapshot.tomorrowTargetDate}). Takes effect automatically at 12:00 AM.',
                        ),
                      ),
                    ),

                  // ── Hero card: donut + stats ──
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
                      child: Container(
                        padding: const EdgeInsets.all(16),
                        decoration: NeubrutalistDecorations.heroCard(
                            brightness: brightness),
                        child: LayoutBuilder(
                          builder: (context, constraints) {
                            final compact = constraints.maxWidth < 210;
                            final ringSize = compact ? 64.0 : 90.0;
                            final donut = SizedBox(
                              width: ringSize,
                              height: ringSize,
                              child: RepaintBoundary(
                                child: Stack(
                                  alignment: Alignment.center,
                                  children: [
                                    CustomPaint(
                                      size: Size(ringSize, ringSize),
                                      painter: _DonutPainter(
                                        budgets: _activeBudgets,
                                        isOverLimit: isOver24h,
                                        trackColor: isLight
                                            ? AppColors.lightBorder
                                                .withValues(alpha: 0.15)
                                            : AppColors.darkBorder,
                                      ),
                                    ),
                                    Text(
                                      '${(_allocatedPct * 100).round()}%',
                                      style: AppTypography.spaceGrotesk(
                                        fontSize: compact ? 13 : 16,
                                        fontWeight: FontWeight.w900,
                                        color: isOver24h
                                            ? AppColors.error
                                            : (isLight
                                                ? AppColors.lightOnBackground
                                                : AppColors.darkOnBackground),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                            final stats = Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'DAILY INCOME',
                                  style: AppTypography.spaceGrotesk(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 1.0,
                                    color: isLight
                                        ? AppColors.lightSubtext
                                        : AppColors.darkSubtext,
                                  ),
                                ),
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.centerLeft,
                                  child: Text(
                                    '${NumberFormat('#,##0').format(BudgetRulesService.maxDailyTotalMinutes)} min (24h)',
                                    style: AppTypography.spaceGrotesk(
                                      fontSize: 18,
                                      fontWeight: FontWeight.w900,
                                      color: isLight
                                          ? AppColors.lightOnBackground
                                          : AppColors.darkOnBackground,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  isOver24h ? 'OVER LIMIT' : 'REMAINING',
                                  style: AppTypography.spaceGrotesk(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 1.0,
                                    color: isOver24h
                                        ? AppColors.error
                                        : (isLight
                                            ? AppColors.lightSubtext
                                            : AppColors.darkSubtext),
                                  ),
                                ),
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.centerLeft,
                                  child: Text(
                                    '${NumberFormat('#,##0').format(_remaining)} min',
                                    style: AppTypography.spaceGrotesk(
                                      fontSize: 20,
                                      fontWeight: FontWeight.w900,
                                      color: isOver24h
                                          ? AppColors.error
                                          : AppColors.accentText(brightness),
                                    ),
                                  ),
                                ),
                              ],
                            );
                            if (compact) {
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Center(child: donut),
                                  const SizedBox(height: 12),
                                  stats,
                                ],
                              );
                            }
                            return Row(
                              children: [
                                donut,
                                const SizedBox(width: 16),
                                Expanded(child: stats),
                              ],
                            );
                          },
                        ),
                      ),
                    ),
                  ),

                  // ── Inline 24h validation error ──
                  if (!validation.isValid && validation.errorMessage != null)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
                        child: Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: AppColors.error.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: AppColors.error, width: 2),
                          ),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.error_outline,
                                color: AppColors.error,
                                size: 20,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  validation.errorMessage!,
                                  style: AppTypography.spaceGrotesk(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.error,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),

                  // ── Section label ──
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 24, 20, 8),
                      child: Text(
                        'SPENDING CATEGORIES',
                        style: AppTypography.spaceGrotesk(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.5,
                          color: isLight
                              ? AppColors.lightSubtext
                              : AppColors.darkSubtext,
                        ),
                      ),
                    ),
                  ),

                  // ── Category slider cards ──
                  SliverList(
                    delegate: SliverChildBuilderDelegate(
                      (context, i) {
                        final id = _orderedIds[i];
                        final catName = BudgetRulesService.categoryNames[id]!;
                        final maxMinutes =
                            BudgetRulesService.maxMinutesForCategory(id)
                                .toDouble();
                        final divisions =
                            BudgetRulesService.sliderDivisionsForCategory(id);
                        final allocated = (_activeBudgets[id] ?? 60)
                            .clamp(
                              BudgetRulesService.minCategoryMinutes.toDouble(),
                              maxMinutes,
                            );
                        final used = _usedLive[id] ?? 0;
                        final color = _catColors[id]!;
                        final h = allocated ~/ 60;
                        final m = allocated.toInt() % 60;
                        final maxH = maxMinutes ~/ 60;

                        return Opacity(
                          opacity: readOnly ? 0.72 : 1.0,
                          child: Container(
                            margin: const EdgeInsets.symmetric(
                                horizontal: 20, vertical: 6),
                            padding: const EdgeInsets.all(16),
                            decoration: NeubrutalistDecorations.standardCard(
                                brightness: brightness),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    CategoryIcon(
                                      icon: _catIcons[id]!,
                                      color: color,
                                      size: 38,
                                    ),
                                    const SizedBox(width: 12),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Wrap(
                                              crossAxisAlignment:
                                                  WrapCrossAlignment.center,
                                              spacing: 6,
                                              runSpacing: 2,
                                              children: [
                                                Text(
                                                  catName,
                                                  style: AppTypography
                                                      .spaceGrotesk(
                                                    fontSize: 15,
                                                    fontWeight: FontWeight.w700,
                                                    color: isLight
                                                        ? AppColors
                                                            .lightOnBackground
                                                        : AppColors
                                                            .darkOnBackground,
                                                  ),
                                                ),
                                                Text(
                                                  'max ${maxH}h',
                                                  style: AppTypography
                                                      .spaceGrotesk(
                                                    fontSize: 12,
                                                    fontWeight: FontWeight.w600,
                                                    color: isLight
                                                        ? AppColors.lightSubtext
                                                        : AppColors.darkSubtext,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          if (!_editingTomorrow)
                                            Text(
                                              '${used}m / ${allocated.toInt()}m used',
                                              style: AppTypography.spaceGrotesk(
                                                fontSize: 12,
                                                fontWeight: FontWeight.w600,
                                                color: BudgetRulesService
                                                        .isCategoryOverdrawn(
                                                  categoryId: id,
                                                  spentMinutes: used,
                                                  budgetMinutes:
                                                      allocated.round(),
                                                )
                                                    ? AppColors.error
                                                    : (isLight
                                                        ? AppColors.lightSubtext
                                                        : AppColors.darkSubtext),
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 10, vertical: 4),
                                      decoration:
                                          NeubrutalistDecorations.pillBadge(
                                        color: AppColors.categorySurfaceColor(
                                          id,
                                          brightness,
                                        ),
                                        borderColor:
                                            AppColors.categoryBorderColor(
                                          id,
                                          brightness,
                                        ),
                                      ),
                                      child: Text(
                                        h > 0 ? '${h}h ${m}m' : '${m}m',
                                        style: AppTypography.spaceGrotesk(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w800,
                                          color: AppColors.categoryTextColor(
                                            id,
                                            brightness,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                Row(
                                  children: [
                                    _FineStepButton(
                                      label: '-1m',
                                      enabled: !readOnly &&
                                          allocated.round() >
                                              BudgetRulesService
                                                  .minCategoryMinutes,
                                      isLight: isLight,
                                      onTap: () {
                                        final next = (allocated.round() - 1)
                                            .clamp(
                                              BudgetRulesService
                                                  .minCategoryMinutes,
                                              maxMinutes.toInt(),
                                            )
                                            .toDouble();
                                        setState(() {
                                          _activeBudgets[id] = next;
                                        });
                                        if (!_editingTomorrow) {
                                          ref
                                              .read(budgetActionsProvider)
                                              .updateAllocation(
                                                id,
                                                next.round(),
                                              );
                                        }
                                      },
                                    ),
                                    Expanded(
                                      child: SliderTheme(
                                        data: SliderTheme.of(context).copyWith(
                                          activeTrackColor: color,
                                          thumbColor: color,
                                          disabledActiveTrackColor:
                                              color.withValues(alpha: 0.45),
                                          disabledThumbColor:
                                              color.withValues(alpha: 0.55),
                                          inactiveTrackColor: isLight
                                              ? AppColors.lightBorder
                                                  .withValues(alpha: 0.3)
                                              : AppColors.darkBorder,
                                          overlayColor:
                                              color.withValues(alpha: 0.15),
                                          trackHeight: 6,
                                        ),
                                        child: Slider(
                                          value: allocated,
                                          min: BudgetRulesService
                                              .minCategoryMinutes
                                              .toDouble(),
                                          max: maxMinutes,
                                          divisions: divisions,
                                          onChanged: readOnly
                                              ? null
                                              : (v) {
                                                  final snapped = ((v / 5)
                                                              .round() *
                                                          5.0)
                                                      .clamp(
                                                    BudgetRulesService
                                                        .minCategoryMinutes
                                                        .toDouble(),
                                                    maxMinutes,
                                                  );
                                                  setState(() {
                                                    _activeBudgets[id] =
                                                        snapped;
                                                  });
                                                  if (!_editingTomorrow) {
                                                    ref
                                                        .read(
                                                            budgetActionsProvider)
                                                        .updateAllocation(
                                                          id,
                                                          snapped.round(),
                                                        );
                                                  }
                                                },
                                        ),
                                      ),
                                    ),
                                    _FineStepButton(
                                      label: '+1m',
                                      enabled: !readOnly &&
                                          allocated.round() <
                                              maxMinutes.toInt(),
                                      isLight: isLight,
                                      onTap: () {
                                        final next = (allocated.round() + 1)
                                            .clamp(
                                              BudgetRulesService
                                                  .minCategoryMinutes,
                                              maxMinutes.toInt(),
                                            )
                                            .toDouble();
                                        setState(() {
                                          _activeBudgets[id] = next;
                                        });
                                        if (!_editingTomorrow) {
                                          ref
                                              .read(budgetActionsProvider)
                                              .updateAllocation(
                                                id,
                                                next.round(),
                                              );
                                        }
                                      },
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                      childCount: _orderedIds.length,
                    ),
                  ),

                  // ── Weekend Mode toggle ──
                  SliverToBoxAdapter(
                    child: Opacity(
                      opacity: readOnly ? 0.72 : 1.0,
                      child: Container(
                        margin: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: AppColors.surfaceAccent(brightness),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: AppColors.borderAccent(brightness),
                            width: 2,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: isLight
                                  ? AppColors.lightShadow
                                  : AppColors.darkShadow,
                              offset: const Offset(4, 4),
                            ),
                          ],
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 42,
                              height: 42,
                              decoration: BoxDecoration(
                                color: isLight
                                    ? Colors.white.withValues(alpha: 0.72)
                                    : const Color(0xFF18181B),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: AppColors.borderAccent(brightness),
                                  width: 1.5,
                                ),
                              ),
                              child: Icon(
                                Icons.weekend_outlined,
                                color: AppColors.borderAccent(brightness),
                                size: 22,
                              ),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'WEEKEND MODE',
                                    style: AppTypography.spaceGrotesk(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w700,
                                      color: AppColors.onSurfaceAccent(
                                        brightness,
                                      ),
                                    ),
                                  ),
                                  Text(
                                    'Relaxed limits on Saturdays & Sundays.',
                                    style: AppTypography.spaceGrotesk(
                                      fontSize: 12,
                                      color: isLight
                                          ? AppColors.lightSubtext
                                          : AppColors.darkSubtext,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Switch(
                              value: _activeWeekendMode,
                              onChanged: readOnly
                                  ? null
                                  : (v) {
                                      setState(() {
                                        if (_editingTomorrow) {
                                          _tomorrowWeekendMode = v;
                                        } else {
                                          _weekendMode = v;
                                        }
                                      });
                                      if (!_editingTomorrow) {
                                        ref
                                            .read(budgetActionsProvider)
                                            .toggleWeekendMode(v);
                                      }
                                    },
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),

                  const SliverToBoxAdapter(child: SizedBox(height: 28)),
                ],
              ),
            ),

            // ── Opaque Pinned Commit Budget Footer (zero card clipping) ──
            Container(
              decoration: BoxDecoration(
                color: isLight ? AppColors.lightSurface : AppColors.darkSurface,
                border: Border(
                  top: BorderSide(
                    color: isLight
                        ? AppColors.lightBorder.withValues(alpha: 0.25)
                        : AppColors.darkBorder,
                    width: 1.5,
                  ),
                ),
              ),
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 18),
              child: NeubrutalistButton.primary(
                icon: (!isLoading && !_editingTomorrow && isLockedToday)
                    ? Icons.lock_outline
                    : null,
                label: isLoading
                    ? 'Loading budget...'
                    : (!_editingTomorrow && isLockedToday)
                        ? 'Locked until 12:00 AM'
                        : _editingTomorrow
                            ? (lockSnapshot.isTomorrowCommitted
                                ? 'Update Tomorrow\'s Budget'
                                : 'Pre-Commit Tomorrow\'s Budget')
                            : 'Commit Budget',
                onPressed:
                    (!readOnly && validation.isValid) ? () => _save(context) : null,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ScopeTab extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool selected;
  final bool isLight;
  final VoidCallback onTap;

  const _ScopeTab({
    required this.label,
    required this.icon,
    required this.selected,
    required this.isLight,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final borderColor = isLight ? AppColors.lightBorder : AppColors.darkBorder;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        decoration: BoxDecoration(
          color: selected
              ? AppColors.primary
              : (isLight ? AppColors.lightSurface : AppColors.darkSurface),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: borderColor, width: 2),
          boxShadow: selected
              ? [
                  BoxShadow(
                    color: isLight
                        ? AppColors.lightShadow
                        : AppColors.darkShadow.withValues(alpha: 0.5),
                    offset: const Offset(3, 3),
                  ),
                ]
              : const [],
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 16,
              color: selected
                  ? AppColors.lightOnPrimary
                  : (isLight
                      ? AppColors.lightOnBackground
                      : AppColors.darkOnBackground),
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: AppTypography.spaceGrotesk(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: selected
                      ? AppColors.lightOnPrimary
                      : (isLight
                          ? AppColors.lightOnBackground
                          : AppColors.darkOnBackground),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DonutPainter extends CustomPainter {
  final Map<String, double> budgets;
  final bool isOverLimit;
  final Color trackColor;

  static const Map<String, Color> _catColors = {
    'deep_work': AppColors.categoryDeepWork,
    'social': AppColors.categorySocial,
    'learning': AppColors.categoryLearning,
    'entertainment': AppColors.categoryEntertainment,
    'utility': AppColors.categoryUtility,
  };

  _DonutPainter({
    required this.budgets,
    required this.isOverLimit,
    required this.trackColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final total = budgets.values.fold(0.0, (s, v) => s + v);
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2 - 6;
    const strokeW = 14.0;
    final rect = Rect.fromCircle(center: center, radius: radius);

    // Full 24h track background
    canvas.drawArc(
      rect,
      0,
      2 * pi,
      false,
      Paint()
        ..color = trackColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeW,
    );

    if (total <= 0) return;

    final scaleBase = max(
      BudgetRulesService.maxDailyTotalMinutes.toDouble(),
      total,
    );
    double startAngle = -pi / 2;

    for (final entry in budgets.entries) {
      final sweep = (entry.value / scaleBase) * 2 * pi;
      if (sweep <= 0) continue;
      final gap = min(0.05, sweep * 0.25);
      final paint = Paint()
        ..color = isOverLimit
            ? AppColors.error
            : (_catColors[entry.key] ?? Colors.grey)
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeW
        ..strokeCap = StrokeCap.butt;

      canvas.drawArc(
        rect,
        startAngle,
        max(0.01, sweep - gap),
        false,
        paint,
      );
      startAngle += sweep;
    }
  }

  @override
  bool shouldRepaint(covariant _DonutPainter old) => true;
}

class _FineStepButton extends StatelessWidget {
  final String label;
  final bool enabled;
  final bool isLight;
  final VoidCallback onTap;

  const _FineStepButton({
    required this.label,
    required this.enabled,
    required this.isLight,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: enabled ? onTap : null,
      child: Opacity(
        opacity: enabled ? 1.0 : 0.38,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          decoration: BoxDecoration(
            color: isLight ? AppColors.lightSurface : AppColors.darkSurface,
            borderRadius: BorderRadius.circular(4),
            border: Border.all(
              color: isLight ? AppColors.lightBorder : AppColors.darkBorder,
              width: 1.5,
            ),
          ),
          child: Text(
            label,
            style: AppTypography.spaceGrotesk(
              fontSize: 11,
              fontWeight: FontWeight.w800,
              color: isLight
                  ? AppColors.lightOnBackground
                  : AppColors.darkOnBackground,
            ),
          ),
        ),
      ),
    );
  }
}
