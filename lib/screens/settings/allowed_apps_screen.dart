import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../models/allowed_app.dart';
import '../../providers/allowed_apps_provider.dart';
import '../../providers/onboarding_provider.dart';
import '../../router/app_router.dart';
import '../../services/allowed_apps_policy.dart';
import '../../services/budget_rules_service.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_typography.dart';
import '../../theme/neubrutalist_decorations.dart';
import '../../widgets/allowed_app_sheet.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/app_logo.dart';
import '../../widgets/category_chip.dart';
import '../../widgets/neubrutalist_button.dart';
import '../../widgets/sub_page_header.dart';

sealed class _AllowedListItem {
  const _AllowedListItem();
}

class _SectionHeaderItem extends _AllowedListItem {
  final String title;
  final String subtitle;
  final int count;
  const _SectionHeaderItem({
    required this.title,
    required this.subtitle,
    required this.count,
  });
}

class _AppRowItem extends _AllowedListItem {
  final ResolvedAllowedAppEntry entry;
  final bool inSuggestedSection;
  const _AppRowItem(this.entry, {this.inSuggestedSection = false});
}

/// Complete Allowed Apps hub supporting full launcher catalog enumeration,
/// pre-populated system/safety defaults, evidence-ranked suggestions, presets
/// preview, bulk actions with Undo, per-app modes/options, and onboarding step.
class AllowedAppsScreen extends ConsumerStatefulWidget {
  final bool isOnboarding;

  const AllowedAppsScreen({
    super.key,
    this.isOnboarding = false,
  });

  @override
  ConsumerState<AllowedAppsScreen> createState() => _AllowedAppsScreenState();
}

class _AllowedAppsScreenState extends ConsumerState<AllowedAppsScreen>
    with WidgetsBindingObserver {
  final TextEditingController _searchCtrl = TextEditingController();
  final ScrollController _scrollCtrl = ScrollController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _searchCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      ref
          .read(allowedAppsProvider.notifier)
          .load(forceRefresh: true, showSkeleton: false);
    }
  }

  List<_AllowedListItem> _buildSectionedItems(AllowedAppsState st) {
    final visible = st.visibleEntries;
    if (visible.isEmpty) return const [];

    // Narrow views (search or non-'all' filters) show flat matching rows cleanly
    if (st.searchQuery.trim().isNotEmpty || st.filter != AllowedFilterOption.all) {
      return [
        for (final e in visible)
          _AppRowItem(
            e,
            inSuggestedSection: st.filter == AllowedFilterOption.suggested,
          ),
      ];
    }

    final systemEssentials = <ResolvedAllowedAppEntry>[];
    final financialApps = <ResolvedAllowedAppEntry>[];
    final allowedByYou = <ResolvedAllowedAppEntry>[];
    final suggested = <ResolvedAllowedAppEntry>[];
    final restAllApps = <ResolvedAllowedAppEntry>[];

    for (final e in visible) {
      if (e.isSystemEssential) {
        systemEssentials.add(e);
      } else if (e.isFinancial) {
        financialApps.add(e);
      } else if (e.rule != null) {
        allowedByYou.add(e);
      } else if (e.isSuggested) {
        suggested.add(e);
      } else {
        restAllApps.add(e);
      }
    }

    suggested.sort((a, b) => b.suggestionScore.compareTo(a.suggestionScore));

    final out = <_AllowedListItem>[];
    if (systemEssentials.isNotEmpty) {
      out.add(_SectionHeaderItem(
        title: 'Always allowed (system essentials)',
        subtitle: 'Phone, safety, navigation, payments & core OS · Locked',
        count: systemEssentials.length,
      ));
      for (final e in systemEssentials) {
        out.add(_AppRowItem(e));
      }
    }
    if (financialApps.isNotEmpty) {
      out.add(_SectionHeaderItem(
        title: 'Financial, UPI & banking',
        subtitle: 'Banks, brokers, wallets & 2FA · Pre-allowed & editable',
        count: financialApps.length,
      ));
      for (final e in financialApps) {
        out.add(_AppRowItem(e));
      }
    }
    if (allowedByYou.isNotEmpty) {
      out.add(_SectionHeaderItem(
        title: 'Allowed by you',
        subtitle: 'Defaults, presets & custom allowances',
        count: allowedByYou.length,
      ));
      for (final e in allowedByYou) {
        out.add(_AppRowItem(e));
      }
    }
    if (suggested.isNotEmpty) {
      out.add(_SectionHeaderItem(
        title: 'Suggested',
        subtitle: 'Frequent Focus & productive apps with zero overdrawn history',
        count: suggested.length,
      ));
      for (final e in suggested) {
        out.add(_AppRowItem(e, inSuggestedSection: true));
      }
    }
    if (restAllApps.isNotEmpty) {
      out.add(_SectionHeaderItem(
        title: 'All apps',
        subtitle: 'Remaining launcher-visible apps on this device',
        count: restAllApps.length,
      ));
      for (final e in restAllApps) {
        out.add(_AppRowItem(e));
      }
    }
    return out;
  }

  Future<void> _toggleEntrySwitch(
    ResolvedAllowedAppEntry entry,
    bool targetAllowed,
  ) async {
    if (entry.isSystemEssential) return;
    final notifier = ref.read(allowedAppsProvider.notifier);
    final st = ref.read(allowedAppsProvider);
    final now = DateTime.now();

    if (targetAllowed) {
      if (AllowedAppsPolicy.requiresAllowCooldown(entry.categoryId)) {
        final confirmed = await showEnforcedCooldownConfirmDialog(
          context,
          appLabel: entry.app.appLabel,
          categoryId: entry.categoryId,
          isBudgetCommittedToday: st.isBudgetCommittedToday,
          now: now,
        );
        if (!confirmed || !mounted) return;
      }
      final mutation = await notifier.allowOrUpdateEntry(entry);
      if (mounted) {
        _showUndoSnack(
          mutation.message,
          () => notifier.undoMutation(mutation),
        );
      }
    } else {
      final mutation = await notifier.removeEntry(entry);
      if (mutation != null && mounted) {
        _showUndoSnack(
          mutation.message,
          () => notifier.undoMutation(mutation),
        );
      }
    }
  }

  Future<void> _openAppSheet(ResolvedAllowedAppEntry entry) async {
    final notifier = ref.read(allowedAppsProvider.notifier);
    final st = ref.read(allowedAppsProvider);
    final now = DateTime.now();
    final action = await AllowedAppBottomSheet.show(
      context,
      entry: entry,
      isBudgetCommittedToday: st.isBudgetCommittedToday,
      now: now,
    );
    if (action == null || !mounted) return;

    if (action.remove) {
      final mutation = await notifier.removeEntry(entry);
      if (mutation != null && mounted) {
        _showUndoSnack(
          mutation.message,
          () => notifier.undoMutation(mutation),
        );
      }
      return;
    }

    // Check cooldown confirmation when newly allowing an enforced category
    final needsConfirm = !entry.isSystemEssential &&
        entry.rule == null &&
        AllowedAppsPolicy.requiresAllowCooldown(action.categoryId);
    if (needsConfirm) {
      final confirmed = await showEnforcedCooldownConfirmDialog(
        context,
        appLabel: entry.app.appLabel,
        categoryId: action.categoryId,
        isBudgetCommittedToday: st.isBudgetCommittedToday,
        now: now,
      );
      if (!confirmed || !mounted) return;
    }

    final mutation = await notifier.allowOrUpdateEntry(
      entry,
      mode: action.mode,
      dailyAllowanceMinutes: action.dailyAllowanceMinutes,
      excludeFromBudget: action.excludeFromBudget,
      newCategoryId: action.categoryId,
    );
    if (mounted) {
      _showUndoSnack(
        mutation.message,
        () => notifier.undoMutation(mutation),
      );
    }
  }

  Future<void> _handlePresetTap(AllowedPresetKind preset) async {
    if (preset == AllowedPresetKind.custom) return;
    final notifier = ref.read(allowedAppsProvider.notifier);
    final st = ref.read(allowedAppsProvider);
    final preview = notifier.previewPreset(preset);
    final ok = await showPresetPreviewDialog(
      context,
      preview: preview,
      isBudgetCommittedToday: st.isBudgetCommittedToday,
      now: DateTime.now(),
    );
    if (!ok || !mounted) return;

    final undoMap = await notifier.applyPreset(preview);
    if (mounted) {
      _showUndoSnack(
        'Applied "${preset.label}" preset (${preview.totalAddCount} added, ${preview.toRemove.length} removed)',
        () => notifier.undoBulk(undoMap),
      );
    }
  }

  Future<void> _runBulkAllow() async {
    final notifier = ref.read(allowedAppsProvider.notifier);
    final st = ref.read(allowedAppsProvider);
    final targets = st.allEntries
        .where((e) => st.selectedKeys.contains(e.app.appKey) && !e.isSystemEssential)
        .toList();
    if (targets.isEmpty) return;

    final delayedTargets = targets
        .where((e) =>
            e.rule == null &&
            AllowedAppsPolicy.requiresAllowCooldown(e.categoryId))
        .toList();
    if (delayedTargets.isNotEmpty) {
      final ok = await showEnforcedCooldownConfirmDialog(
        context,
        appLabel: '${delayedTargets.length} Social/Entertainment app(s)',
        categoryId: delayedTargets.first.categoryId,
        isBudgetCommittedToday: st.isBudgetCommittedToday,
        now: DateTime.now(),
      );
      if (!ok || !mounted) return;
    }

    final undoMap = await notifier.bulkAllowSelected(targets);
    if (mounted) {
      _showUndoSnack(
        'Allowed ${targets.length} selected apps',
        () => notifier.undoBulk(undoMap),
      );
    }
  }

  Future<void> _runBulkRemove() async {
    final notifier = ref.read(allowedAppsProvider.notifier);
    final st = ref.read(allowedAppsProvider);
    final targets = st.allEntries
        .where((e) =>
            st.selectedKeys.contains(e.app.appKey) &&
            !e.isSystemEssential &&
            e.rule != null)
        .toList();
    if (targets.isEmpty) return;
    final undoMap = await notifier.bulkRemoveSelected(targets);
    if (mounted) {
      _showUndoSnack(
        'Removed ${targets.length} apps from Allowed Apps',
        () => notifier.undoBulk(undoMap),
      );
    }
  }

  Future<void> _runBulkCategory() async {
    final notifier = ref.read(allowedAppsProvider.notifier);
    final st = ref.read(allowedAppsProvider);
    final targets = st.allEntries
        .where((e) => st.selectedKeys.contains(e.app.appKey))
        .toList();
    if (targets.isEmpty) return;

    final picked = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 12),
            Text(
              'Change category for ${targets.length} apps',
              style: AppTypography.spaceGrotesk(
                fontSize: 16,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 8),
            for (final catId in BudgetRulesService.categoryNames.keys)
              ListTile(
                title: Text(BudgetRulesService.categoryNames[catId] ?? catId),
                onTap: () => Navigator.pop(ctx, catId),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
    if (picked == null || !mounted) return;
    await notifier.bulkChangeCategorySelected(targets, picked);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Updated category to ${BudgetRulesService.categoryNames[picked] ?? picked}',
          ),
        ),
      );
    }
  }

  void _showUndoSnack(String message, Future<void> Function() onUndo) {
    final messenger = ScaffoldMessenger.of(context);
    messenger.clearSnackBars();
    messenger.showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        content: Text(message),
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () {
            onUndo();
          },
        ),
      ),
    );
  }

  Future<void> _finishOnboarding() async {
    await ref.read(onboardingProvider.notifier).completeAllowedApps();
    if (mounted) {
      context.go(AppRoutes.dashboard);
    }
  }

  @override
  Widget build(BuildContext context) {
    final st = ref.watch(allowedAppsProvider);
    final notifier = ref.read(allowedAppsProvider.notifier);
    final iconCache = ref.read(installedIconCacheProvider);
    final brightness = Theme.of(context).brightness;
    final isLight = brightness == Brightness.light;
    final bg = isLight ? AppColors.lightBackground : AppColors.darkBackground;
    final fg = AppColors.primaryText(brightness);
    final sub = AppColors.secondaryText(brightness);
    final border = isLight ? AppColors.lightBorder : AppColors.darkBorder;

    final scale = MediaQuery.textScalerOf(context).scale(14.0) / 14.0;
    final rowExtent = computeAllowedRowExtent(scale);
    final items = _buildSectionedItems(st);

    return PopScope(
      canPop: !widget.isOnboarding,
      child: Scaffold(
        backgroundColor: bg,
        body: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (widget.isOnboarding)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const AppLogo(size: 32),
                          const SizedBox(width: 10),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.surfaceAccent(brightness),
                              borderRadius: BorderRadius.circular(100),
                              border: Border.all(
                                color: AppColors.primary,
                                width: 1.5,
                              ),
                            ),
                            child: Text(
                              'STEP 4 OF 4',
                              style: AppTypography.spaceGrotesk(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: AppColors.onSurfaceAccent(brightness),
                                letterSpacing: 1.1,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Text(
                        'Allowed Apps',
                        style: AppTypography.spaceGrotesk(
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                          color: fg,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'We pre-selected your essentials. Review or continue — these apps will never be blocked.',
                        style: AppTypography.spaceGrotesk(
                          fontSize: 13,
                          color: sub,
                          height: 1.35,
                        ),
                      ),
                    ],
                  ),
                )
              else
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SubPageHeader(pageTitle: 'Allowed Apps'),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${st.allowedCount} allowed · ${st.allEntries.length} launcher apps',
                              style: AppTypography.spaceGrotesk(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: sub,
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Refresh installed apps',
                            onPressed: st.isRefreshing
                                ? null
                                : () => notifier.load(forceRefresh: true),
                            icon: st.isRefreshing
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : Icon(Icons.refresh_rounded, color: fg),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),

              // One-time batched new app prompt card
              if (!st.newAppPrompt.isEmpty)
                _buildNewAppPromptBanner(
                  st.newAppPrompt,
                  brightness: brightness,
                  notifier: notifier,
                  st: st,
                ),

              // Search, sort & system toggle controls
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Semantics(
                            textField: true,
                            label: 'Search installed apps',
                            child: TextField(
                              controller: _searchCtrl,
                              onChanged: notifier.setSearchQuery,
                              style: AppTypography.spaceGrotesk(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: fg,
                              ),
                              decoration: InputDecoration(
                                hintText: 'Search all apps...',
                                hintStyle: AppTypography.spaceGrotesk(
                                  fontSize: 14,
                                  color: sub,
                                ),
                                prefixIcon: Icon(Icons.search, color: sub),
                                suffixIcon: st.searchQuery.isNotEmpty
                                    ? IconButton(
                                        tooltip: 'Clear search',
                                        icon: Icon(Icons.close, color: sub),
                                        onPressed: () {
                                          _searchCtrl.clear();
                                          notifier.setSearchQuery('');
                                        },
                                      )
                                    : null,
                                filled: true,
                                fillColor: isLight
                                    ? AppColors.lightSurface
                                    : AppColors.darkSurface,
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 10,
                                ),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  borderSide: BorderSide(
                                    color: border,
                                    width: 1.5,
                                  ),
                                ),
                                enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  borderSide: BorderSide(
                                    color: border,
                                    width: 1.5,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        PopupMenuButton<AllowedSortMode>(
                          tooltip: 'Sort apps',
                          initialValue: st.sortMode,
                          onSelected: notifier.setSortMode,
                          itemBuilder: (_) => [
                            for (final m in AllowedSortMode.values)
                              PopupMenuItem(
                                value: m,
                                child: Text('Sort: ${m.label}'),
                              ),
                          ],
                          child: Container(
                            constraints: const BoxConstraints(
                              minHeight: 48,
                              minWidth: 48,
                            ),
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            decoration: BoxDecoration(
                              color: isLight
                                  ? AppColors.lightSurface
                                  : AppColors.darkSurface,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: border, width: 1.5),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.sort_rounded, color: fg, size: 20),
                                const SizedBox(width: 4),
                                Text(
                                  st.sortMode.label,
                                  style: AppTypography.spaceGrotesk(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: fg,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),

                    // Filter chips + Show system apps toggle
                    SizedBox(
                      height: 40,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        children: [
                          FilterChip(
                            label: Text(
                              'System apps',
                              style: AppTypography.spaceGrotesk(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: st.showSystemApps
                                    ? AppColors.lightOnPrimary
                                    : fg,
                              ),
                            ),
                            selected: st.showSystemApps,
                            selectedColor: AppColors.primary,
                            backgroundColor: isLight
                                ? AppColors.lightSurface
                                : AppColors.darkSurface,
                            side: BorderSide(color: border, width: 1.2),
                            onSelected: notifier.setShowSystemApps,
                          ),
                          const SizedBox(width: 6),
                          for (final opt in AllowedFilterOption.values) ...[
                            ChoiceChip(
                              label: Text(
                                opt.label,
                                style: AppTypography.spaceGrotesk(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: st.filter == opt
                                      ? AppColors.lightOnPrimary
                                      : fg,
                                ),
                              ),
                              selected: st.filter == opt,
                              selectedColor: AppColors.primary,
                              backgroundColor: isLight
                                  ? AppColors.lightSurface
                                  : AppColors.darkSurface,
                              side: BorderSide(color: border, width: 1.2),
                              onSelected: (_) => notifier.setFilter(opt),
                            ),
                            const SizedBox(width: 6),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 6),

                    // One-tap Presets bar
                    SizedBox(
                      height: 36,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        children: [
                          Center(
                            child: Text(
                              'PRESETS:',
                              style: AppTypography.spaceGrotesk(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                color: sub,
                                letterSpacing: 0.7,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          for (final preset in AllowedPresetKind.values) ...[
                            ActionChip(
                              backgroundColor: st.activePreset == preset
                                  ? AppColors.surfaceAccent(brightness)
                                  : (isLight
                                      ? AppColors.lightSurface
                                      : AppColors.darkSurface),
                              side: BorderSide(
                                color: st.activePreset == preset
                                    ? AppColors.primary
                                    : border,
                                width: st.activePreset == preset ? 1.8 : 1.2,
                              ),
                              label: Text(
                                preset.label,
                                style: AppTypography.spaceGrotesk(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: st.activePreset == preset
                                      ? AppColors.onSurfaceAccent(brightness)
                                      : fg,
                                ),
                              ),
                              onPressed: preset == AllowedPresetKind.custom
                                  ? null
                                  : () => _handlePresetTap(preset),
                            ),
                            const SizedBox(width: 6),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),

              if (st.isMultiSelectMode)
                _buildMultiSelectBar(st, notifier, brightness),

              Expanded(
                child: _buildListBody(
                  st: st,
                  items: items,
                  rowExtent: rowExtent,
                  notifier: notifier,
                  iconCache: iconCache,
                  brightness: brightness,
                ),
              ),

              if (widget.isOnboarding)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                  child: NeubrutalistButton.accent(
                    label: 'Continue to Dashboard →',
                    onPressed: _finishOnboarding,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildNewAppPromptBanner(
    NewInstalledAppPrompt prompt, {
    required Brightness brightness,
    required AllowedAppsNotifier notifier,
    required AllowedAppsState st,
  }) {
    final first = prompt.apps.first;
    final matched = st.allEntries.where((e) => e.app.appKey == first.appKey);
    final headline = prompt.apps.length == 1
        ? 'New app: ${first.appLabel}. Pick a category / allow it?'
        : '${prompt.apps.length} new apps installed (${first.appLabel}, ...). Review them?';

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: AppColors.surfaceInfo(brightness),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: AppColors.borderInfo(brightness),
            width: 1.8,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              headline,
              style: AppTypography.spaceGrotesk(
                fontSize: 13,
                fontWeight: FontWeight.w800,
                color: AppColors.onSurfaceInfo(brightness),
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                if (matched.isNotEmpty)
                  FilledButton(
                    onPressed: () async {
                      final entry = matched.first;
                      await _openAppSheet(entry);
                      await notifier.dismissNewAppPrompt();
                    },
                    child: const Text('Pick / Allow'),
                  ),
                OutlinedButton(
                  onPressed: () => notifier.dismissNewAppPrompt(),
                  child: Text(
                    'Dismiss',
                    style: AppTypography.spaceGrotesk(
                      fontWeight: FontWeight.w700,
                      color: AppColors.onSurfaceInfo(brightness),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMultiSelectBar(
    AllowedAppsState st,
    AllowedAppsNotifier notifier,
    Brightness brightness,
  ) {
    final fg = AppColors.onSurfaceAccent(brightness);
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 2, 16, 6),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: AppColors.surfaceAccent(brightness),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.borderAccent(brightness), width: 1.5),
      ),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            '${st.selectedKeys.length} selected',
            style: AppTypography.spaceGrotesk(
              fontSize: 13,
              fontWeight: FontWeight.w800,
              color: fg,
            ),
          ),
          TextButton(
            onPressed: notifier.selectAllVisible,
            child: const Text('Select all'),
          ),
          TextButton(
            onPressed: _runBulkAllow,
            child: const Text('Allow selected'),
          ),
          TextButton(
            onPressed: _runBulkRemove,
            child: const Text('Remove selected'),
          ),
          TextButton(
            onPressed: _runBulkCategory,
            child: const Text('Change category'),
          ),
          IconButton(
            tooltip: 'Cancel selection',
            icon: Icon(Icons.close, color: fg, size: 18),
            onPressed: notifier.clearSelection,
          ),
        ],
      ),
    );
  }

  Widget _buildListBody({
    required AllowedAppsState st,
    required List<_AllowedListItem> items,
    required double rowExtent,
    required AllowedAppsNotifier notifier,
    required InstalledIconCache iconCache,
    required Brightness brightness,
  }) {
    final isLight = brightness == Brightness.light;
    final fg = AppColors.primaryText(brightness);
    final sub = AppColors.secondaryText(brightness);

    if (st.isLoading && st.allEntries.isEmpty) {
      return ListView.builder(
        itemCount: 8,
        itemExtent: rowExtent,
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        itemBuilder: (_, _) => Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.all(12),
          decoration: NeubrutalistDecorations.standardCard(
            brightness: brightness,
          ),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: sub.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      height: 14,
                      width: 150,
                      color: sub.withValues(alpha: 0.2),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      height: 12,
                      width: 96,
                      color: sub.withValues(alpha: 0.14),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (st.errorMessage != null && st.allEntries.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Container(
            padding: const EdgeInsets.all(20),
            decoration: NeubrutalistDecorations.standardCard(
              brightness: brightness,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.error_outline_rounded,
                  size: 40,
                  color: AppColors.onSurfaceDanger(brightness),
                ),
                const SizedBox(height: 10),
                Text(
                  st.errorMessage!,
                  textAlign: TextAlign.center,
                  style: AppTypography.spaceGrotesk(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: fg,
                  ),
                ),
                const SizedBox(height: 14),
                SizedBox(
                  height: 48,
                  child: FilledButton.icon(
                    onPressed: () =>
                        notifier.load(forceRefresh: true, showSkeleton: true),
                    icon: const Icon(Icons.refresh_rounded),
                    label: const Text('Retry'),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    if (items.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.apps_outage_rounded, size: 44, color: sub),
              const SizedBox(height: 10),
              Text(
                st.allEntries.isEmpty
                    ? 'No launchable apps detected.'
                    : 'No apps match your search or filter.',
                textAlign: TextAlign.center,
                style: AppTypography.spaceGrotesk(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: fg,
                ),
              ),
              const SizedBox(height: 10),
              if (st.searchQuery.isNotEmpty ||
                  st.filter != AllowedFilterOption.all)
                TextButton(
                  onPressed: () {
                    _searchCtrl.clear();
                    notifier.setSearchQuery('');
                    notifier.setFilter(AllowedFilterOption.all);
                  },
                  child: const Text('Clear filters'),
                )
              else
                TextButton(
                  onPressed: () =>
                      notifier.load(forceRefresh: true, showSkeleton: true),
                  child: const Text('Refresh apps'),
                ),
            ],
          ),
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: () => notifier.load(forceRefresh: true, showSkeleton: false),
      child: ListView.builder(
        key: const PageStorageKey<String>('allowed_apps_list'),
        controller: _scrollCtrl,
        itemCount: items.length,
        itemExtent: rowExtent,
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
        itemBuilder: (context, index) {
          final item = items[index];
          if (item is _SectionHeaderItem) {
            return _buildSectionHeaderRow(item, brightness: brightness);
          }
          final row = item as _AppRowItem;
          return _buildAppRow(
            entry: row.entry,
            inSuggestedSection: row.inSuggestedSection,
            st: st,
            notifier: notifier,
            iconCache: iconCache,
            brightness: brightness,
            isLight: isLight,
          );
        },
      ),
    );
  }

  Widget _buildSectionHeaderRow(
    _SectionHeaderItem header, {
    required Brightness brightness,
  }) {
    final fg = AppColors.primaryText(brightness);
    final sub = AppColors.secondaryText(brightness);
    return Align(
      alignment: Alignment.bottomLeft,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 8, top: 8),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: brightness == Brightness.light
                ? const Color(0xFFEAEAE4)
                : AppColors.darkSurfaceElevated,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: brightness == Brightness.light
                  ? AppColors.lightBorder
                  : AppColors.darkBorder,
              width: 1.5,
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      header.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.spaceGrotesk(
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                        color: fg,
                      ),
                    ),
                    Text(
                      header.subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTypography.spaceGrotesk(
                        fontSize: 12,
                        color: sub,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: AppColors.primary,
                  borderRadius: BorderRadius.circular(100),
                ),
                child: Text(
                  '${header.count}',
                  style: AppTypography.spaceGrotesk(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: AppColors.lightOnPrimary,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAppRow({
    required ResolvedAllowedAppEntry entry,
    required bool inSuggestedSection,
    required AllowedAppsState st,
    required AllowedAppsNotifier notifier,
    required InstalledIconCache iconCache,
    required Brightness brightness,
    required bool isLight,
  }) {
    final fg = AppColors.primaryText(brightness);
    final sub = AppColors.secondaryText(brightness);
    final catName =
        BudgetRulesService.categoryNames[entry.categoryId] ?? entry.categoryId;
    final isSelected = st.selectedKeys.contains(entry.app.appKey);
    final isAllowed = entry.isAllowed;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final isPending = entry.rule?.isPendingAt(nowMs) ?? false;

    final sourceLabel = entry.isSystemEssential
        ? 'System'
        : (entry.rule != null
            ? entry.rule!.source.badgeLabel
            : (entry.isSuggested ? 'Suggested' : null));

    final modeSuffix = switch (entry.rule?.mode) {
      AllowedAppMode.focusOnly => 'Focus only',
      AllowedAppMode.dailyAllowance =>
        '${entry.rule!.dailyAllowanceMinutes ?? 30}m cap',
      _ => null,
    };

    return Semantics(
      label:
          '${entry.app.appLabel}, $catName, ${entry.isSystemEssential ? "Always allowed system essential" : (isAllowed ? "Allowed" : "Not allowed")}',
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        decoration: isSelected
            ? NeubrutalistDecorations.standardCard(brightness: brightness)
                .copyWith(color: AppColors.surfaceAccent(brightness))
            : NeubrutalistDecorations.standardCard(brightness: brightness),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onLongPress: entry.isSystemEssential
                ? null
                : () => notifier.toggleSelection(entry.app.appKey),
            onTap: () {
              if (st.isMultiSelectMode) {
                if (!entry.isSystemEssential) {
                  notifier.toggleSelection(entry.app.appKey);
                }
              } else {
                _openAppSheet(entry);
              }
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Row(
                children: [
                  AppIcon(
                    packageId: entry.app.packageId,
                    appLabel: entry.app.appLabel,
                    categoryId: entry.categoryId,
                    userSerial: entry.app.userSerial,
                    appKey: entry.app.appKey,
                    isSystem: entry.app.isSystem,
                    size: 40,
                    iconService: iconCache,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                entry.app.appLabel,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppTypography.spaceGrotesk(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w800,
                                  color: fg,
                                ),
                              ),
                            ),
                            if (entry.app.isWorkProfile) ...[
                              const SizedBox(width: 4),
                              Text(
                                'Work',
                                style: AppTypography.spaceGrotesk(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.onSurfaceInfo(brightness),
                                ),
                              ),
                            ],
                            if (isPending) ...[
                              const SizedBox(width: 4),
                              Icon(
                                Icons.schedule_rounded,
                                size: 15,
                                color: AppColors.onSurfaceWarning(brightness),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 4),
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              CategoryChip(
                                categoryId: entry.categoryId,
                                label: catName,
                                dense: true,
                              ),
                              if (sourceLabel != null) ...[
                                const SizedBox(width: 6),
                                _badge(sourceLabel, brightness),
                              ],
                              if (modeSuffix != null) ...[
                                const SizedBox(width: 6),
                                _badge(modeSuffix, brightness),
                              ],
                              if (entry.todayMinutes > 0) ...[
                                const SizedBox(width: 6),
                                Text(
                                  '${entry.todayMinutes}m',
                                  style: AppTypography.spaceGrotesk(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                    color: sub,
                                  ),
                                ),
                              ],
                              if (inSuggestedSection &&
                                  entry.suggestionReason != null) ...[
                                const SizedBox(width: 6),
                                Text(
                                  '· ${entry.suggestionReason!}',
                                  style: AppTypography.spaceGrotesk(
                                    fontSize: 12,
                                    color: sub,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 4),
                  if (st.isMultiSelectMode)
                    Checkbox(
                      value: isSelected,
                      onChanged: entry.isSystemEssential
                          ? null
                          : (_) => notifier.toggleSelection(entry.app.appKey),
                    )
                  else if (inSuggestedSection)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: 'Accept suggestion ${entry.app.appLabel}',
                          icon: Icon(
                            Icons.check_circle_outline_rounded,
                            color: AppColors.onSurfaceSuccess(brightness),
                          ),
                          onPressed: () async {
                            final res = await notifier.allowOrUpdateEntry(
                              entry,
                              source: AllowedAppSource.suggested,
                              reason: entry.suggestionReason ??
                                  'Suggested by usage',
                            );
                            if (mounted) {
                              _showUndoSnack(
                                res.message,
                                () => notifier.undoMutation(res),
                              );
                            }
                          },
                        ),
                        IconButton(
                          tooltip: 'Dismiss suggestion ${entry.app.appLabel}',
                          icon: Icon(Icons.close_rounded, color: sub),
                          onPressed: () => notifier.dismissSuggestion(entry),
                        ),
                      ],
                    )
                  else if (entry.isSystemEssential)
                    Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: Tooltip(
                        message:
                            entry.essentialReason ?? 'System essential (locked)',
                        child: Icon(
                          Icons.lock_outline_rounded,
                          color: AppColors.onSurfaceInfo(brightness),
                          size: 20,
                        ),
                      ),
                    )
                  else ...[
                    Transform.scale(
                      scale: 0.9,
                      child: Switch(
                        value: isAllowed,
                        onChanged: (v) => _toggleEntrySwitch(entry, v),
                      ),
                    ),
                    IconButton(
                      tooltip: 'More options for ${entry.app.appLabel}',
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 36,
                        minHeight: 48,
                      ),
                      icon: Icon(Icons.more_vert_rounded, color: fg, size: 20),
                      onPressed: () => _openAppSheet(entry),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _badge(String text, Brightness brightness) {
    final isLight = brightness == Brightness.light;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: isLight
            ? const Color(0xFFF3F4F6)
            : AppColors.darkSurfaceElevated,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: isLight ? AppColors.lightBorder : AppColors.darkBorder,
          width: 1,
        ),
      ),
      child: Text(
        text,
        style: AppTypography.spaceGrotesk(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: AppColors.primaryText(brightness),
        ),
      ),
    );
  }
}
