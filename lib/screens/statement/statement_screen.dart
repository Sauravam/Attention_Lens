import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../theme/app_typography.dart';
import '../../models/allowed_app.dart';
import '../../models/app_usage_entry.dart';
import '../../providers/accessibility_provider.dart';
import '../../providers/allowed_apps_provider.dart';
import '../../providers/budget_provider.dart' show categoriesProvider;
import '../../providers/insights_provider.dart' show contentInsightsProvider;
import '../../providers/timer_provider.dart' show sharedPreferencesProvider;
import '../../providers/usage_provider.dart';
import '../../router/app_router.dart';
import '../../services/allowed_apps_policy.dart';
import '../../services/app_icon_service.dart';
import '../../services/auto_categorization_service.dart';
import '../../services/budget_rules_service.dart';
import '../../services/enforcement_snapshot_service.dart';
import '../../services/local_db_service.dart';
import '../../services/usage_aggregation_service.dart';
import '../../theme/app_colors.dart';
import '../../theme/neubrutalist_decorations.dart';
import '../../widgets/allowed_app_sheet.dart';
import '../../widgets/app_header.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/transaction_tile.dart';

/// Statement screen — bank-statement style live usage ledger.
///
/// Shows:
///  - "AVAILABLE ATTENTION" hero card with remaining budget + trend
///  - TODAY section: real-time UsageStatsManager data
///  - YESTERDAY section: SQLite `daily_usage` history
class StatementScreen extends ConsumerStatefulWidget {
  const StatementScreen({super.key});

  @override
  ConsumerState<StatementScreen> createState() => _StatementScreenState();
}

class _StatementScreenState extends ConsumerState<StatementScreen> {
  late final AppLifecycleListener _lifecycleListener;
  int _todayPageSize = 30;
  final Set<String> _expandedPackages = <String>{};
  String? _lastWarmedSig;

  @override
  void initState() {
    super.initState();
    _lifecycleListener = AppLifecycleListener(
      onResume: _refresh,
    );
  }

  @override
  void dispose() {
    _lifecycleListener.dispose();
    super.dispose();
  }

  void _refresh() {
    if (!mounted) return;
    ref.invalidate(todayAggregatedUsageProvider);
    ref.invalidate(todayEntriesProvider);
    ref.invalidate(yesterdayEntriesProvider);
    ref.invalidate(totalMinutesTodayProvider);
    ref.invalidate(categoryMinutesTodayProvider);
  }

  void _scheduleIconWarm(List<String> pkgs, AppIconService iconService) {
    final slice = pkgs.where((p) => p.contains('.')).take(24).toList();
    if (slice.isEmpty) return;
    final sig = slice.join(',');
    if (sig == _lastWarmedSig) return;
    _lastWarmedSig = sig;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 2.0;
      iconService.warmVisiblePackages(
        slice,
        sizePx: (44 * dpr).round().clamp(64, 144),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final isLight = brightness == Brightness.light;

    // Live providers
    final groupsAsync = ref.watch(todayAppGroupsProvider);
    final yesterdayAsync = ref.watch(yesterdayEntriesProvider);
    final totalAsync = ref.watch(totalMinutesTodayProvider);
    final categories = ref.watch(categoriesProvider);
    final iconService = ref.watch(appIconServiceProvider);

    final warmList = <String>[
      if (groupsAsync.valueOrNull != null)
        ...groupsAsync.valueOrNull!.take(18).map((g) => g.packageId),
      if (yesterdayAsync.valueOrNull != null)
        ...yesterdayAsync.valueOrNull!.take(12).map((e) => e.packageId),
    ];
    _scheduleIconWarm(warmList, iconService);

    // Total daily budget across all categories (minutes)
    final totalBudgetMinutes =
        categories.fold<int>(0, (s, c) => s + (c.allocatedMinutes));

    return Scaffold(
      backgroundColor:
          isLight ? AppColors.lightBackground : AppColors.darkBackground,
      body: SafeArea(
        child: CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: AppHeader(title: 'Statement'),
            ),

            // ── AVAILABLE ATTENTION hero card ──
            SliverToBoxAdapter(
              child: totalAsync.when(
                loading: () => _buildHeroSkeleton(brightness),
                error: (e, _) => _buildHeroCard(
                  brightness: brightness,
                  isLight: isLight,
                  totalBudget: totalBudgetMinutes,
                  usedMinutes: 0,
                  weeklyData: const [],
                ),
                data: (totalMinutes) => _buildHeroCard(
                  brightness: brightness,
                  isLight: isLight,
                  totalBudget: totalBudgetMinutes,
                  usedMinutes: totalMinutes,
                  weeklyData: const [], // populated via separate provider
                ),
              ),
            ),

            // ── RECENT TRANSFERS header ──
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
                child: Text(
                  'RECENT TRANSFERS',
                  style: AppTypography.spaceGrotesk(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.2,
                    color: isLight
                        ? AppColors.lightSubtext
                        : AppColors.darkSubtext,
                  ),
                ),
              ),
            ),

            // ── TODAY section ──
            SliverToBoxAdapter(
              child: _DayHeader(
                label: 'TODAY — ${_todayLabel()}',
                total: totalAsync.when(
                  loading: () => '…',
                  error: (_, _) => '0m',
                  data: (m) => _formatMinutes(m),
                ),
                isLight: isLight,
              ),
            ),

            groupsAsync.when(
              loading: () => const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: 32),
                  child: Center(child: CircularProgressIndicator()),
                ),
              ),
              error: (e, _) => SliverToBoxAdapter(
                child: _EmptyState(
                    message: 'Grant Usage Access permission to see real data.',
                    isLight: isLight),
              ),
              data: (groups) {
                if (groups.isEmpty) {
                  return SliverToBoxAdapter(
                    child: _EmptyState(
                        message:
                            'No usage data yet. Open some apps and come back!',
                        isLight: isLight),
                  );
                }
                final visibleCount =
                    groups.length > _todayPageSize ? _todayPageSize : groups.length;
                final hasMore = groups.length > visibleCount;
                return SliverList(
                  delegate: SliverChildBuilderDelegate(
                    (ctx, i) {
                      if (hasMore && i == visibleCount) {
                        return Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 20,
                            vertical: 8,
                          ),
                          child: OutlinedButton(
                            onPressed: () => setState(() => _todayPageSize += 30),
                            child: Text(
                              'Show ${groups.length - visibleCount} more entries',
                            ),
                          ),
                        );
                      }
                      final group = groups[i];
                      return RepaintBoundary(
                        child: _groupToWidget(
                          group,
                          brightness: brightness,
                          iconService: iconService,
                        ),
                      );
                    },
                    childCount: hasMore ? visibleCount + 1 : visibleCount,
                  ),
                );
              },
            ),

            // ── YESTERDAY section (real app data via yesterdayEntriesProvider) ──
            _YesterdaySection(
              isLight: isLight,
              brightness: brightness,
              iconService: iconService,
              onChangeCategory: (entry) => _showOverrideSheet(context, entry),
              onLongPressEntry: (entry) => _showRowActionsSheet(context, entry),
            ),

            const SliverToBoxAdapter(child: SizedBox(height: 24)),
          ],
        ),
      ),
    );
  }

  // ── Hero Card ───────────────────────────────────────────────────────────────

  Widget _buildHeroCard({
    required Brightness brightness,
    required bool isLight,
    required int totalBudget,
    required int usedMinutes,
    required List<int> weeklyData,
  }) {
    final remaining = (totalBudget - usedMinutes).clamp(0, totalBudget);
    final isOverBudget = usedMinutes > totalBudget && totalBudget > 0;
    final displayMinutes = isOverBudget ? usedMinutes - totalBudget : remaining;
    final prefix = isOverBudget ? '-' : '+';
    final color = isOverBudget ? AppColors.error : AppColors.success;

    // Simple trend: if under 50% of budget → good
    final trendPct = totalBudget > 0
        ? ((1 - usedMinutes / totalBudget) * 100).abs().toStringAsFixed(1)
        : '0.0';
    final trendBadge =
        isOverBudget ? '📉 $trendPct%' : '📈 $trendPct%';

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
      child: Container(
        padding: const EdgeInsets.all(20),
        decoration:
            NeubrutalistDecorations.heroCard(brightness: brightness),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'AVAILABLE ATTENTION',
              style: AppTypography.spaceGrotesk(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.2,
                color:
                    isLight ? AppColors.lightSubtext : AppColors.darkSubtext,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.end,
              spacing: 10,
              runSpacing: 8,
              children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '$prefix${_formatMinutes(displayMinutes)}',
                    style: AppTypography.spaceGrotesk(
                      fontSize: 40,
                      fontWeight: FontWeight.w900,
                      color: AppColors.accessibleColorForRaw(
                        color,
                        isLight ? Brightness.light : Brightness.dark,
                      ),
                      height: 1.0,
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 4),
                    decoration: NeubrutalistDecorations.pillBadge(
                      color: Color.alphaBlend(
                        color.withValues(alpha: 0.16),
                        isLight ? AppColors.lightSurface : AppColors.darkSurface,
                      ),
                      borderColor: AppColors.accessibleColorForRaw(
                        color,
                        isLight ? Brightness.light : Brightness.dark,
                      ),
                    ),
                    child: Text(
                      trendBadge,
                      style: AppTypography.spaceGrotesk(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: AppColors.accessibleColorForRaw(
                          color,
                          isLight ? Brightness.light : Brightness.dark,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                _StatChip(
                  label: 'Used Today',
                  value: _formatMinutes(usedMinutes),
                  color: AppColors.warning,
                  isLight: isLight,
                ),
                const SizedBox(width: 16),
                _StatChip(
                  label: 'Daily Budget',
                  value: totalBudget > 0
                      ? _formatMinutes(totalBudget)
                      : 'Not set',
                  color: AppColors.info,
                  isLight: isLight,
                ),
                const SizedBox(width: 16),
                _StatChip(
                  label: 'Status',
                  value: isOverBudget ? 'Over 🔴' : 'On Track 🟢',
                  color: isOverBudget ? AppColors.error : AppColors.success,
                  isLight: isLight,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeroSkeleton(Brightness brightness) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
      child: Container(
        height: 130,
        decoration: NeubrutalistDecorations.heroCard(brightness: brightness),
        child: const Center(child: CircularProgressIndicator()),
      ),
    );
  }

  // ── Tile builder ─────────────────────────────────────────────────────────────

  Widget _groupToWidget(
    AggregatedAppGroup group, {
    required Brightness brightness,
    required AppIconService iconService,
  }) {
    if (!group.isExpandable && group.subEntries.isNotEmpty) {
      return _entryToTile(group.subEntries.first, iconService: iconService);
    }

    final isExpanded = _expandedPackages.contains(group.packageId);
    final fg = AppColors.primaryText(brightness);
    final sub = AppColors.secondaryText(brightness);
    final parentEntry = group.toParentEntry(BudgetRulesService.dateKey(DateTime.now()));

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 20, vertical: 5),
      decoration: NeubrutalistDecorations.standardCard(brightness: brightness),
      child: Column(
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () => setState(() {
              if (isExpanded) {
                _expandedPackages.remove(group.packageId);
              } else {
                _expandedPackages.add(group.packageId);
              }
            }),
            onLongPress: () => _showRowActionsSheet(context, parentEntry),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: [
                  AppIcon(
                    packageId: group.packageId,
                    appLabel: group.appName,
                    categoryId: group.defaultCategory,
                    size: 44,
                    iconService: iconService,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                group.appName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppTypography.spaceGrotesk(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w800,
                                  color: fg,
                                ),
                              ),
                            ),
                            if (group.isExcludedFromBudget) ...[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(
                                    color: AppColors.outlineFor(brightness),
                                  ),
                                ),
                                child: Text(
                                  'Allowed',
                                  style: AppTypography.spaceGrotesk(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: sub,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 5),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: group.categoryBreakdown.entries
                              .where((e) => e.value > 0)
                              .map((e) {
                            final catColor =
                                AppColors.categoryTextColor(e.key, brightness);
                            return Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(
                                color: AppColors.categoryColor(e.key)
                                    .withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: catColor.withValues(alpha: 0.4),
                                ),
                              ),
                              child: Text(
                                '${UsageAggregationService.categoryFriendlyName(e.key)} ${_formatMinutes(e.value)}',
                                style: AppTypography.spaceGrotesk(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: catColor,
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        _formatMinutes(group.totalMinutes),
                        style: AppTypography.spaceGrotesk(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: fg,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            isExpanded ? 'Hide' : 'Split',
                            style: AppTypography.spaceGrotesk(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: AppColors.accentText(brightness),
                            ),
                          ),
                          Icon(
                            isExpanded
                                ? Icons.expand_less_rounded
                                : Icons.expand_more_rounded,
                            size: 18,
                            color: AppColors.accentText(brightness),
                          ),
                        ],
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          if (isExpanded)
            Container(
              padding: const EdgeInsets.fromLTRB(16, 4, 12, 10),
              decoration: BoxDecoration(
                color: (brightness == Brightness.light
                        ? AppColors.lightBackground
                        : AppColors.darkBackground)
                    .withValues(alpha: 0.55),
                borderRadius:
                    const BorderRadius.vertical(bottom: Radius.circular(14)),
              ),
              child: Column(
                children: [
                  for (final subEntry in group.subEntries)
                    _ContentSplitSubRow(
                      entry: subEntry,
                      iconService: iconService,
                      formattedAmount: _formatMinutes(subEntry.minutesSpent),
                      walletLabel: _categoryLabel(subEntry.categoryId),
                      onChangeTap: () => _showOverrideSheet(context, subEntry),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _entryToTile(
    AppUsageEntry entry, {
    required AppIconService iconService,
  }) {
    final (icon, color) = _categoryVisuals(entry.categoryId);
    final isContentCapable = entry.isContentSplit ||
        entry.overrideKey != null ||
        UsageAggregationService.youtubePackages.contains(entry.packageId) ||
        UsageAggregationService.browserPackages.contains(entry.packageId) ||
        _browserPackages.contains(entry.packageId);

    return TransactionTile(
      icon: icon,
      iconColor: color,
      packageId: entry.packageId.isEmpty ? null : entry.packageId,
      categoryId: entry.categoryId,
      contentTypeBadge: entry.contentType,
      iconService: iconService,
      appName: entry.appName,
      walletLabel: _categoryLabel(entry.categoryId),
      amount: _formatMinutes(entry.minutesSpent),
      isPositive: entry.isPositive,
      timestamp: _timeLabel(entry.timestamp),
      subtitle: entry.splitSummary,
      actionLabel: isContentCapable ? 'Not right? Change' : 'Change',
      onActionTap: () => _showOverrideSheet(context, entry),
      onLongPress: () => _showRowActionsSheet(context, entry),
    );
  }

  Future<void> _showRowActionsSheet(
    BuildContext context,
    AppUsageEntry entry,
  ) async {
    final brightness = Theme.of(context).brightness;
    final isLight = brightness == Brightness.light;
    final fg = AppColors.primaryText(brightness);
    final allowedState = ref.read(allowedAppsProvider);
    final notifier = ref.read(allowedAppsProvider.notifier);

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: isLight ? AppColors.lightSurface : AppColors.darkSurface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 16),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Text(
                'Allow / Categorise ${entry.appName}',
                textAlign: TextAlign.center,
                style: AppTypography.spaceGrotesk(
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                  color: fg,
                ),
              ),
            ),
            const SizedBox(height: 8),
            ListTile(
              leading: Icon(
                Icons.verified_user_outlined,
                color: AppColors.onSurfaceSuccess(brightness),
              ),
              title: Text(
                'Allow ${entry.appName}',
                style: AppTypography.spaceGrotesk(
                  fontWeight: FontWeight.w700,
                  color: fg,
                ),
              ),
              onTap: () async {
                Navigator.pop(ctx);
                final matched = allowedState.allEntries
                    .where((e) => e.app.packageId == entry.packageId)
                    .firstOrNull;
                final resolved = matched ??
                    ResolvedAllowedAppEntry(
                      app: InstalledAppInfo(
                        packageId: entry.packageId,
                        appLabel: entry.appName.split(' · ').first,
                      ),
                      categoryId: entry.categoryId,
                      categorySource: 'statement',
                      todayMinutes: entry.minutesSpent,
                    );
                if (!resolved.isSystemEssential &&
                    AllowedAppsPolicy.requiresAllowCooldown(
                        resolved.categoryId)) {
                  if (!mounted) return;
                  final ok = await showEnforcedCooldownConfirmDialog(
                    this.context,
                    appLabel: resolved.app.appLabel,
                    categoryId: resolved.categoryId,
                    isBudgetCommittedToday:
                        allowedState.isBudgetCommittedToday,
                    now: DateTime.now(),
                  );
                  if (!ok || !mounted) return;
                }
                final res = await notifier.allowOrUpdateEntry(resolved);
                if (mounted) {
                  ScaffoldMessenger.of(this.context).showSnackBar(
                    SnackBar(
                      content: Text(res.message),
                      action: SnackBarAction(
                        label: 'Undo',
                        onPressed: () => notifier.undoMutation(res),
                      ),
                    ),
                  );
                }
              },
            ),
            ListTile(
              leading: Icon(Icons.tune_rounded, color: fg),
              title: Text(
                'Open Allowed Apps options',
                style: AppTypography.spaceGrotesk(
                  fontWeight: FontWeight.w700,
                  color: fg,
                ),
              ),
              onTap: () {
                Navigator.pop(ctx);
                context.push(AppRoutes.allowedApps);
              },
            ),
            ListTile(
              leading: Icon(Icons.category_outlined, color: fg),
              title: Text(
                'Change category',
                style: AppTypography.spaceGrotesk(
                  fontWeight: FontWeight.w700,
                  color: fg,
                ),
              ),
              onTap: () {
                Navigator.pop(ctx);
                _showOverrideSheet(context, entry);
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  static const Set<String> _browserPackages = {
    'com.android.chrome',
    'org.mozilla.firefox',
    'com.brave.browser',
    'com.microsoft.emmx',
    'com.sec.android.app.sbrowser',
    'com.opera.browser',
    'com.opera.mini.native',
    'com.duckduckgo.mobile.android',
  };

  void _showOverrideSheet(BuildContext context, AppUsageEntry entry) {
    final brightness = Theme.of(context).brightness;
    final isLight = brightness == Brightness.light;
    final hasContentKey = entry.overrideKey != null;
    bool sessionOnly = false;
    const categoryOrder = [
      'deep_work',
      'learning',
      'social',
      'entertainment',
      'utility',
    ];

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor:
          isLight ? AppColors.lightSurface : AppColors.darkSurface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) => SafeArea(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(height: 16),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Row(
                    children: [
                      if (entry.packageId.isNotEmpty) ...[
                        AppIcon(
                          packageId: entry.packageId,
                          appLabel: entry.appName,
                          categoryId: entry.categoryId,
                          size: 36,
                          contentTypeBadge: entry.contentType,
                          iconService: ref.read(appIconServiceProvider),
                        ),
                        const SizedBox(width: 10),
                      ],
                      Expanded(
                        child: Text(
                          hasContentKey
                              ? 'Not right? Change category'
                              : 'Re-categorise ${entry.appName}',
                          style: AppTypography.spaceGrotesk(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: AppColors.primaryText(brightness),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                if (hasContentKey) ...[
                  const SizedBox(height: 12),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: SegmentedButton<bool>(
                      segments: const [
                        ButtonSegment<bool>(
                          value: false,
                          label: Text('Always for domain/channel'),
                        ),
                        ButtonSegment<bool>(
                          value: true,
                          label: Text('This session only'),
                        ),
                      ],
                      selected: {sessionOnly},
                      onSelectionChanged: (sel) =>
                          setSheetState(() => sessionOnly = sel.first),
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                ...categoryOrder.map((catId) {
                  final (icon, color) = _categoryVisuals(catId);
                  final label =
                      BudgetRulesService.categoryNames[catId] ?? catId;
                  final isSelected = entry.categoryId == catId;
                  return ListTile(
                    leading: Icon(icon, color: color),
                    title: Text(
                      label,
                      style: AppTypography.spaceGrotesk(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: AppColors.primaryText(brightness),
                      ),
                    ),
                    trailing:
                        isSelected ? Icon(Icons.check, color: color) : null,
                    onTap: () async {
                      Navigator.pop(ctx);
                      if (hasContentKey) {
                        await ref.read(contentCoordinatorProvider).saveOverride(
                              overrideKey: entry.overrideKey!,
                              categoryId: catId,
                              packageId: entry.packageId,
                              sessionOnly: sessionOnly,
                              sessionRowId: entry.sessionRowId,
                            );
                      } else {
                        await ref
                            .read(autoCategorizationServiceProvider)
                            .acceptCorrection(entry.packageId, catId);
                        try {
                          await EnforcementSnapshotService.buildAndSyncSnapshot(
                            prefs: ref.read(sharedPreferencesProvider),
                            db: ref.read(localDbServiceProvider),
                            bridge: ref.read(accessibilityBridgeServiceProvider),
                            extraPackageCategories: {entry.packageId: catId},
                          );
                        } catch (_) {}
                      }
                      ref.invalidate(todayAggregatedUsageProvider);
                      ref.invalidate(todayAppGroupsProvider);
                      ref.invalidate(todayEntriesProvider);
                      ref.invalidate(yesterdayEntriesProvider);
                      ref.invalidate(categoryMinutesTodayProvider);
                      ref.invalidate(contentInsightsProvider);
                      ref.invalidate(weeklyCategoryTotalsProvider);
                      final updatedMap = await ref
                          .read(categoryMinutesTodayProvider.future);
                      if (mounted) {
                        ref
                            .read(categoriesProvider.notifier)
                            .updateSpentMinutes(updatedMap);
                      }
                    },
                  );
                }),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                  child: Text(
                    'Privacy: Overrides are saved locally on this device only and excluded from data exports unless you opt in.',
                    style: AppTypography.spaceGrotesk(
                      fontSize: 12,
                      color: AppColors.secondaryText(brightness),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ── Formatters ───────────────────────────────────────────────────────────────

  static String _formatMinutes(int m) {
    if (m < 60) return '${m}m';
    final h = m ~/ 60;
    final min = m % 60;
    return min == 0 ? '${h}h' : '${h}h ${min}m';
  }

  static String _todayLabel() {
    final now = DateTime.now();
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
    ];
    return '${months[now.month - 1]} ${now.day}';
  }

  static String _timeLabel(DateTime dt) {
    final h = dt.hour;
    final m = dt.minute.toString().padLeft(2, '0');
    final period = h >= 12 ? 'PM' : 'AM';
    final h12 = h == 0 ? 12 : (h > 12 ? h - 12 : h);
    return '$h12:$m $period';
  }

  static (IconData, Color) _categoryVisuals(String catId) {
    return switch (catId) {
      'deep_work' => (Icons.psychology_outlined, AppColors.categoryDeepWork),
      'social' => (Icons.chat_bubble_outline, AppColors.categorySocial),
      'entertainment' =>
        (Icons.play_circle_outline, AppColors.categoryEntertainment),
      'learning' => (Icons.school_outlined, AppColors.categoryLearning),
      _ => (Icons.build_outlined, AppColors.categoryUtility),
    };
  }

  static String _categoryLabel(String catId) {
    return switch (catId) {
      'deep_work' => 'Deep Work Wallet',
      'social' => 'Social Wallet',
      'entertainment' => 'Entertainment Wallet',
      'learning' => 'Learning Wallet',
      _ => 'Utility Wallet',
    };
  }
}

// ── Yesterday Section (uses yesterdayEntriesProvider) ────────────────────────

class _ContentSplitSubRow extends StatelessWidget {
  final AppUsageEntry entry;
  final AppIconService iconService;
  final String formattedAmount;
  final String walletLabel;
  final VoidCallback onChangeTap;

  const _ContentSplitSubRow({
    required this.entry,
    required this.iconService,
    required this.formattedAmount,
    required this.walletLabel,
    required this.onChangeTap,
  });

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final fg = AppColors.primaryText(brightness);
    final catColor = AppColors.categoryTextColor(entry.categoryId, brightness);
    final ctLabel = contentTypeDisplayLabel(entry.contentType);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          AppIcon(
            packageId: entry.packageId,
            appLabel: entry.appName,
            categoryId: entry.categoryId,
            contentTypeBadge: entry.contentType,
            size: 34,
            iconService: iconService,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  entry.domain != null && entry.domain!.isNotEmpty
                      ? '${entry.domain} · $walletLabel'
                      : '${UsageAggregationService.categoryFriendlyName(entry.categoryId)} · $ctLabel',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.spaceGrotesk(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: fg,
                  ),
                ),
                const SizedBox(height: 3),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: AppColors.categoryColor(entry.categoryId)
                            .withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        ctLabel,
                        style: AppTypography.spaceGrotesk(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: catColor,
                        ),
                      ),
                    ),
                    if (entry.isLowConfidence)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: AppColors.surfaceWarning(brightness),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          'Low confidence',
                          style: AppTypography.spaceGrotesk(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: AppColors.onSurfaceWarning(brightness),
                          ),
                        ),
                      ),
                    GestureDetector(
                      onTap: onChangeTap,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Text(
                          'Not right? Change',
                          style: AppTypography.spaceGrotesk(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            color: AppColors.accentText(brightness),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            formattedAmount,
            style: AppTypography.spaceGrotesk(
              fontSize: 14,
              fontWeight: FontWeight.w800,
              color: catColor,
            ),
          ),
        ],
      ),
    );
  }
}

class _YesterdaySection extends ConsumerWidget {
  final bool isLight;
  final Brightness brightness;
  final AppIconService iconService;
  final void Function(AppUsageEntry entry)? onChangeCategory;
  final void Function(AppUsageEntry entry)? onLongPressEntry;

  const _YesterdaySection({
    required this.isLight,
    required this.brightness,
    required this.iconService,
    this.onChangeCategory,
    this.onLongPressEntry,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final yesterdayAsync = ref.watch(yesterdayEntriesProvider);
    final yesterday = DateTime.now().subtract(const Duration(days: 1));
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
    ];
    final dayLabel =
        'YESTERDAY — ${months[yesterday.month - 1]} ${yesterday.day}';

    return yesterdayAsync.when(
      loading: () => const SliverToBoxAdapter(
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: 20),
          child: Center(child: CircularProgressIndicator()),
        ),
      ),
      error: (e, _) => SliverToBoxAdapter(
        child: _EmptyState(
            message: 'Could not load yesterday\'s data.',
            isLight: isLight),
      ),
      data: (entries) {
        final total =
            entries.fold<int>(0, (s, e) => s + e.minutesSpent);
        return SliverMainAxisGroup(slivers: [
          SliverToBoxAdapter(
            child: _DayHeader(
              label: dayLabel,
              total: _fmtMin(total),
              isLight: isLight,
            ),
          ),
          if (entries.isEmpty)
            SliverToBoxAdapter(
              child: _EmptyState(
                  message: 'No data for yesterday yet.',
                  isLight: isLight),
            )
          else
            SliverList(
              delegate: SliverChildBuilderDelegate(
                (ctx, i) {
                  final entry = entries[i];
                  final (icon, color) =
                      _statementCategoryVisuals(entry.categoryId);
                  final ts = _timeLabel(entry.timestamp);
                  return RepaintBoundary(
                    child: TransactionTile(
                      icon: icon,
                      iconColor: color,
                      packageId:
                          entry.packageId.isEmpty ? null : entry.packageId,
                      categoryId: entry.categoryId,
                      contentTypeBadge: entry.contentType,
                      iconService: iconService,
                      appName: entry.appName,
                      walletLabel: _statementCategoryLabel(entry.categoryId),
                      subtitle: entry.splitSummary,
                      amount: _fmtMin(entry.minutesSpent),
                      isPositive: entry.isPositive,
                      timestamp: ts,
                      actionLabel: entry.isContentSplit
                          ? 'Not right? Change'
                          : 'Change',
                      onActionTap: onChangeCategory != null &&
                              entry.packageId.isNotEmpty
                          ? () => onChangeCategory!(entry)
                          : null,
                      onLongPress: onLongPressEntry != null &&
                              entry.packageId.isNotEmpty
                          ? () => onLongPressEntry!(entry)
                          : null,
                    ),
                  );
                },
                childCount: entries.length,
              ),
            ),
        ]);
      },
    );
  }

  static String _fmtMin(int m) {
    if (m < 60) return '${m}m';
    final h = m ~/ 60;
    final min = m % 60;
    return min == 0 ? '${h}h' : '${h}h ${min}m';
  }

  static String _timeLabel(DateTime dt) {
    final h = dt.hour;
    final m = dt.minute.toString().padLeft(2, '0');
    final period = h >= 12 ? 'PM' : 'AM';
    final h12 = h == 0 ? 12 : (h > 12 ? h - 12 : h);
    return '$h12:$m $period';
  }
}

(IconData, Color) _statementCategoryVisuals(String catId) {
  return switch (catId) {
    'deep_work' => (Icons.psychology_outlined, AppColors.categoryDeepWork),
    'social' => (Icons.chat_bubble_outline, AppColors.categorySocial),
    'entertainment' =>
      (Icons.play_circle_outline, AppColors.categoryEntertainment),
    'learning' => (Icons.school_outlined, AppColors.categoryLearning),
    _ => (Icons.build_outlined, AppColors.categoryUtility),
  };
}

String _statementCategoryLabel(String catId) {
  return switch (catId) {
    'deep_work' => 'Deep Work Wallet',
    'social' => 'Social Wallet',
    'entertainment' => 'Entertainment Wallet',
    'learning' => 'Learning Wallet',
    _ => 'Utility Wallet',
  };
}

// ── Shared widgets ────────────────────────────────────────────────────────────

class _DayHeader extends StatelessWidget {
  final String label;
  final String total;
  final bool isLight;

  const _DayHeader(
      {required this.label, required this.total, required this.isLight});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Flexible(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: AppTypography.spaceGrotesk(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.2,
                color:
                    isLight ? AppColors.lightSubtext : AppColors.darkSubtext,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding:
                const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: AppColors.surfaceAccent(
                isLight ? Brightness.light : Brightness.dark,
              ),
              borderRadius: BorderRadius.circular(100),
              border: Border.all(
                color: AppColors.borderAccent(
                  isLight ? Brightness.light : Brightness.dark,
                ),
                width: 1.5,
              ),
            ),
            child: Text(
              total,
              style: AppTypography.spaceGrotesk(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: AppColors.accentText(
                  isLight ? Brightness.light : Brightness.dark,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  final String message;
  final bool isLight;

  const _EmptyState({required this.message, required this.isLight});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: Center(
        child: Text(
          message,
          textAlign: TextAlign.center,
          style: AppTypography.spaceGrotesk(
            fontSize: 13,
            fontWeight: FontWeight.w500,
            color: isLight ? AppColors.lightSubtext : AppColors.darkSubtext,
          ),
        ),
      ),
    );
  }
}

class _StatChip extends StatelessWidget {
  final String label;
  final String value;
  final Color color;
  final bool isLight;

  const _StatChip(
      {required this.label,
      required this.value,
      required this.color,
      required this.isLight});

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label.toUpperCase(),
            style: AppTypography.spaceGrotesk(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.8,
              color:
                  isLight ? AppColors.lightSubtext : AppColors.darkSubtext,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            style: AppTypography.spaceGrotesk(
              fontSize: 14,
              fontWeight: FontWeight.w800,
              color: AppColors.accessibleColorForRaw(
                color,
                isLight ? Brightness.light : Brightness.dark,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
