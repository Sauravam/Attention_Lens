import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../models/allowed_app.dart';
import '../../providers/accessibility_provider.dart';
import '../../providers/allowed_apps_provider.dart';
import '../../providers/onboarding_provider.dart';
import '../../providers/timer_provider.dart' show sharedPreferencesProvider;
import '../../router/app_router.dart';
import '../../services/allowed_apps_policy.dart';
import '../../services/auto_categorization_service.dart';
import '../../services/budget_rules_service.dart';
import '../../services/enforcement_snapshot_service.dart';
import '../../services/local_db_service.dart';
import '../../services/usage_tracking_service.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_typography.dart';
import '../../theme/neubrutalist_decorations.dart';
import '../../widgets/allowed_app_sheet.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/app_logo.dart';
import '../../widgets/category_icon.dart';
import '../../widgets/neubrutalist_button.dart';

/// Onboarding Step 3 — Categorize apps with live on-device classification,
/// low-confidence / uncategorized prioritization, 1-tap confirm, and bulk confirm.
class CategorizeAppsScreen extends ConsumerStatefulWidget {
  final Future<List<({String packageId, String appLabel, int osCategory})>> Function()?
      loadAppsOverride;

  const CategorizeAppsScreen({super.key, this.loadAppsOverride});

  @override
  ConsumerState<CategorizeAppsScreen> createState() =>
      _CategorizeAppsScreenState();
}

class _CategorizeAppsScreenState extends ConsumerState<CategorizeAppsScreen> {
  static const List<String> _categoryIds = [
    'deep_work',
    'social',
    'learning',
    'entertainment',
    'utility',
  ];

  static const Map<String, String> _displayNames = {
    'deep_work': 'Deep Work',
    'social': 'Social',
    'learning': 'Learning',
    'entertainment': 'Entertainment',
    'utility': 'Utility',
  };

  static const Map<String, IconData> _categoryIcons = {
    'deep_work': Icons.psychology_outlined,
    'social': Icons.chat_bubble_outline,
    'learning': Icons.school_outlined,
    'entertainment': Icons.play_circle_outline,
    'utility': Icons.build_outlined,
  };

  static const Map<String, Color> _categoryColors = {
    'deep_work': AppColors.categoryDeepWork,
    'social': AppColors.categorySocial,
    'learning': AppColors.categoryLearning,
    'entertainment': AppColors.categoryEntertainment,
    'utility': AppColors.categoryUtility,
  };

  static const Map<String, String> _sourceLabels = {
    'user_correction': 'Manual',
    'curated_db': 'Curated DB',
    'os_category': 'Android OS',
    'tflite': 'On-device AI',
    'heuristic': 'Package Rule',
    'keyword': 'Keyword',
  };

  static const List<({String packageId, String appLabel, int osCategory})>
      _fallbackSampleApps = [
    (packageId: 'com.instagram.android', appLabel: 'Instagram', osCategory: 4),
    (packageId: 'com.google.android.youtube', appLabel: 'YouTube', osCategory: 2),
    (packageId: 'com.whatsapp', appLabel: 'WhatsApp', osCategory: 4),
    (packageId: 'com.openai.chatgpt', appLabel: 'ChatGPT', osCategory: 7),
    (packageId: 'notion.id', appLabel: 'Notion', osCategory: 7),
    (packageId: 'com.duolingo', appLabel: 'Duolingo', osCategory: -1),
    (packageId: 'com.spotify.music', appLabel: 'Spotify', osCategory: 1),
    (packageId: 'in.swiggy.android', appLabel: 'Swiggy', osCategory: -1),
    (packageId: 'com.phonepe.app', appLabel: 'PhonePe', osCategory: -1),
    (packageId: 'com.android.chrome', appLabel: 'Chrome', osCategory: -1),
  ];

  List<_AppQueueItem> _items = [];
  bool _loading = true;
  bool _bulkRunning = false;
  int _bulkDone = 0;
  int _bulkTotal = 0;

  @override
  void initState() {
    super.initState();
    _loadQueue();
  }

  Future<void> _loadQueue() async {
    final categorizer = ref.read(autoCategorizationServiceProvider);
    await categorizer.initialize();

    final loaded = widget.loadAppsOverride != null
        ? await widget.loadAppsOverride!()
        : await UsageTrackingService().fetchInstalledApps();
    final apps = loaded.isNotEmpty ? loaded : _fallbackSampleApps;

    final queue = <_AppQueueItem>[];
    for (final app in apps) {
      final s = await categorizer.suggest(
        appName: app.appLabel,
        packageId: app.packageId,
        osCategory: app.osCategory >= 0 ? app.osCategory : null,
      );
      queue.add(
        _AppQueueItem(
          packageId: app.packageId,
          appLabel: app.appLabel,
          categoryId: s?.suggestedCategory,
          source: s?.source,
          confidence: s?.confidenceScore ?? 0.0,
          confirmed: s?.source == 'user_correction',
        ),
      );
    }

    // Prioritize uncategorized -> low-confidence (< 0.80) -> unconfirmed suggested -> confirmed.
    queue.sort((a, b) {
      int rank(_AppQueueItem it) {
        if (it.categoryId == null) return 0;
        if (!it.confirmed && it.confidence < 0.80) return 1;
        if (!it.confirmed) return 2;
        return 3;
      }

      final r = rank(a).compareTo(rank(b));
      if (r != 0) return r;
      final c = a.confidence.compareTo(b.confidence);
      if (c != 0) return c;
      return a.appLabel.toLowerCase().compareTo(b.appLabel.toLowerCase());
    });

    if (mounted) {
      setState(() {
        _items = queue;
        _loading = false;
      });
    }
  }

  Future<void> _setCategory(int index, String categoryId) async {
    final item = _items[index];
    setState(() {
      _items[index] = item.copyWith(
        categoryId: categoryId,
        source: 'user_correction',
        confidence: 1.0,
        confirmed: true,
      );
    });
    try {
      await ref
          .read(localDbServiceProvider)
          .saveCorrection(item.packageId, categoryId);
      await EnforcementSnapshotService.buildAndSyncSnapshot(
        prefs: ref.read(sharedPreferencesProvider),
        db: ref.read(localDbServiceProvider),
        bridge: ref.read(accessibilityBridgeServiceProvider),
      );
    } catch (_) {}
  }

  Future<void> _confirmSingle(int index) async {
    final item = _items[index];
    final cat = item.categoryId;
    if (cat == null) return;
    await _setCategory(index, cat);
  }

  Future<void> _confirmAllSuggested() async {
    final targets = <int>[];
    for (int i = 0; i < _items.length; i++) {
      if (!_items[i].confirmed && _items[i].categoryId != null) {
        targets.add(i);
      }
    }
    if (targets.isEmpty) return;

    setState(() {
      _bulkRunning = true;
      _bulkDone = 0;
      _bulkTotal = targets.length;
    });

    final db = ref.read(localDbServiceProvider);
    for (final idx in targets) {
      final item = _items[idx];
      final cat = item.categoryId!;
      try {
        await db.saveCorrection(item.packageId, cat);
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _items[idx] = item.copyWith(
          source: 'user_correction',
          confidence: 1.0,
          confirmed: true,
        );
        _bulkDone++;
      });
    }

    if (mounted) {
      setState(() => _bulkRunning = false);
      try {
        await EnforcementSnapshotService.buildAndSyncSnapshot(
          prefs: ref.read(sharedPreferencesProvider),
          db: ref.read(localDbServiceProvider),
          bridge: ref.read(accessibilityBridgeServiceProvider),
        );
      } catch (_) {}
    }
  }

  Future<void> _markAsEssential(_AppQueueItem item) async {
    final notifier = ref.read(allowedAppsProvider.notifier);
    final cat = item.categoryId ?? 'utility';
    if (AllowedAppsPolicy.requiresAllowCooldown(cat)) {
      final prefs = ref.read(sharedPreferencesProvider);
      final snap = BudgetRulesService.resolveSnapshotSync(
        prefs,
        uid: prefs.getString(BudgetRulesService.kActiveBudgetUid),
      );
      final ok = await showEnforcedCooldownConfirmDialog(
        context,
        appLabel: item.appLabel,
        categoryId: cat,
        isBudgetCommittedToday: snap.isLockedToday,
        now: DateTime.now(),
      );
      if (!ok || !mounted) return;
    }

    final entry = ResolvedAllowedAppEntry(
      app: InstalledAppInfo(
        packageId: item.packageId,
        appLabel: item.appLabel,
      ),
      categoryId: cat,
      categorySource: item.source ?? 'heuristic',
    );
    final res = await notifier.allowOrUpdateEntry(
      entry,
      reason: 'Marked essential during setup',
    );
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(res.message)),
      );
    }
  }

  Future<void> _finish() async {
    await ref.read(onboardingProvider.notifier).completeCategorize();
    if (mounted) context.go(AppRoutes.allowedAppsOnboard);
  }

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final isLight = brightness == Brightness.light;
    final fg = isLight ? AppColors.lightOnBackground : AppColors.darkOnBackground;
    final sub = isLight ? AppColors.lightSubtext : AppColors.darkSubtext;
    final border = isLight ? AppColors.lightBorder : AppColors.darkBorder;

    final uncategorizedCount = _items.where((i) => i.categoryId == null).length;
    final pendingConfirmCount =
        _items.where((i) => !i.confirmed && i.categoryId != null).length;

    return PopScope(
      canPop: false,
      child: Scaffold(
        backgroundColor:
            isLight ? AppColors.lightBackground : AppColors.darkBackground,
        body: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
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
                            color: isLight
                                ? const Color(0xFFFDF2FA)
                                : const Color(0xFF2E1629),
                            borderRadius: BorderRadius.circular(100),
                            border: Border.all(
                              color: AppColors.primary,
                              width: 1.5,
                            ),
                          ),
                          child: Text(
                            'STEP 3 OF 4',
                            style: AppTypography.spaceGrotesk(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: isLight
                                  ? const Color(0xFF831843)
                                  : const Color(0xFFFBCFE8),
                              letterSpacing: 1.2,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'Categorize Your Apps',
                      style: AppTypography.spaceGrotesk(
                        fontSize: 24,
                        fontWeight: FontWeight.w700,
                        color: fg,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      uncategorizedCount > 0 || pendingConfirmCount > 0
                          ? '$uncategorizedCount unclassified, $pendingConfirmCount auto-suggested — review or confirm all below.'
                          : 'All detected apps are categorized cleanly.',
                      style: AppTypography.spaceGrotesk(
                        fontSize: 14,
                        color: sub,
                        height: 1.35,
                      ),
                    ),
                    if (!_loading && pendingConfirmCount > 0) ...[
                      const SizedBox(height: 12),
                      ConstrainedBox(
                        constraints: const BoxConstraints(
                          minWidth: double.infinity,
                          minHeight: 48,
                        ),
                        child: OutlinedButton.icon(
                          onPressed: _bulkRunning ? null : _confirmAllSuggested,
                          icon: const Icon(Icons.done_all_rounded, size: 18),
                          label: Text(
                            _bulkRunning
                                ? 'Confirming $_bulkDone / $_bulkTotal...'
                                : 'Confirm All Suggested ($pendingConfirmCount)',
                            style: AppTypography.spaceGrotesk(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: fg,
                              height: 1.25,
                            ),
                          ),
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 12,
                            ),
                            backgroundColor: isLight
                                ? AppColors.lightSurface
                                : AppColors.darkSurface,
                            side: BorderSide(color: border, width: 1.5),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                        ),
                      ),
                      if (_bulkRunning) ...[
                        const SizedBox(height: 8),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: LinearProgressIndicator(
                            value: _bulkTotal > 0 ? _bulkDone / _bulkTotal : 0,
                            minHeight: 6,
                            color: AppColors.primary,
                          ),
                        ),
                      ],
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 12),

              // Live Queue List
              Expanded(
                child: _loading
                    ? const Center(child: CircularProgressIndicator())
                    : ListView.separated(
                        padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                        itemCount: _items.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 10),
                        itemBuilder: (context, i) {
                          final item = _items[i];
                          final cat = item.categoryId;
                          final catColor = cat != null
                              ? (_categoryColors[cat] ?? AppColors.primary)
                              : (isLight
                                  ? const Color(0xFFB45309)
                                  : const Color(0xFFF59E0B));
                          final catLabel =
                              cat != null ? (_displayNames[cat] ?? cat) : 'Needs Review';
                          final sourceLabel = item.source != null
                              ? (_sourceLabels[item.source] ?? item.source!)
                              : 'Unclassified';
                          final confPct = '${(item.confidence * 100).round()}%';

                          return Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 12,
                            ),
                            decoration: NeubrutalistDecorations.standardCard(
                              brightness: brightness,
                            ),
                            child: Row(
                              children: [
                                AppIcon(
                                  packageId: item.packageId,
                                  appLabel: item.appLabel,
                                  categoryId: cat ?? 'utility',
                                  size: 42,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        item.appLabel,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: AppTypography.spaceGrotesk(
                                          fontSize: 15,
                                          fontWeight: FontWeight.w700,
                                          color: fg,
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      Wrap(
                                        spacing: 6,
                                        runSpacing: 4,
                                        crossAxisAlignment:
                                            WrapCrossAlignment.center,
                                        children: [
                                          _metaBadge(
                                            text: catLabel,
                                            bg: isLight
                                                ? const Color(0xFFF3F4F6)
                                                : const Color(0xFF27272A),
                                            fg: fg,
                                            border: catColor,
                                          ),
                                          if (cat != null)
                                            _metaBadge(
                                              text: '$sourceLabel · $confPct',
                                              bg: isLight
                                                  ? const Color(0xFFDBEAFE)
                                                  : const Color(0xFF172554),
                                              fg: isLight
                                                  ? const Color(0xFF1E3A8A)
                                                  : const Color(0xFFBFDBFE),
                                              border: isLight
                                                  ? const Color(0xFF3B82F6)
                                                  : const Color(0xFF60A5FA),
                                            ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                // Category picker button (>=48dp touch height)
                                InkWell(
                                  onTap: () => _showCategoryPicker(context, i),
                                  borderRadius: BorderRadius.circular(8),
                                  child: ConstrainedBox(
                                    constraints: const BoxConstraints(
                                      minHeight: 48,
                                      minWidth: 48,
                                    ),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                      ),
                                      decoration: BoxDecoration(
                                        color: isLight
                                            ? AppColors.lightBackground
                                            : AppColors.darkBackground,
                                        borderRadius: BorderRadius.circular(8),
                                        border: Border.all(
                                          color: border,
                                          width: 1.5,
                                        ),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Text(
                                            cat != null ? 'Edit' : 'Pick',
                                            style: AppTypography.spaceGrotesk(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w700,
                                              color: fg,
                                            ),
                                          ),
                                          const SizedBox(width: 2),
                                          Icon(
                                            Icons.arrow_drop_down,
                                            size: 18,
                                            color: fg,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                                if (cat != null && !item.confirmed) ...[
                                  const SizedBox(width: 6),
                                  SizedBox(
                                    width: 48,
                                    height: 48,
                                    child: IconButton(
                                      tooltip: 'Confirm ${item.appLabel}',
                                      onPressed: () => _confirmSingle(i),
                                      style: IconButton.styleFrom(
                                        backgroundColor: AppColors.primary,
                                        foregroundColor: AppColors.lightOnPrimary,
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(8),
                                          side: BorderSide(
                                            color: border,
                                            width: 1.5,
                                          ),
                                        ),
                                      ),
                                      icon: const Icon(Icons.check, size: 18),
                                    ),
                                  ),
                                ],
                                const SizedBox(width: 4),
                                SizedBox(
                                  width: 48,
                                  height: 48,
                                  child: IconButton(
                                    tooltip: 'Mark ${item.appLabel} as essential',
                                    onPressed: () => _markAsEssential(item),
                                    icon: Icon(
                                      Icons.verified_user_outlined,
                                      size: 20,
                                      color: fg,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
              ),

              // Continue button
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                child: NeubrutalistButton.accent(
                  label: 'Continue →',
                  onPressed: _bulkRunning ? null : _finish,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _metaBadge({
    required String text,
    required Color bg,
    required Color fg,
    required Color border,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: border, width: 1),
      ),
      child: Text(
        text,
        style: AppTypography.spaceGrotesk(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: fg,
        ),
      ),
    );
  }

  void _showCategoryPicker(BuildContext context, int index) {
    final brightness = Theme.of(context).brightness;
    final isLight = brightness == Brightness.light;
    final item = _items[index];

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
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Categorize ${item.appLabel}',
                  style: AppTypography.spaceGrotesk(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: isLight
                        ? AppColors.lightOnBackground
                        : AppColors.darkOnBackground,
                  ),
                ),
                const SizedBox(height: 14),
                ..._categoryIds.map((catId) {
                  final color = _categoryColors[catId] ?? AppColors.primary;
                  final label = _displayNames[catId] ?? catId;
                  return ListTile(
                    leading: CategoryIcon(
                      icon: _categoryIcons[catId] ?? Icons.apps,
                      color: color,
                      size: 36,
                    ),
                    title: Text(
                      label,
                      style: AppTypography.spaceGrotesk(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    trailing: item.categoryId == catId
                        ? const Icon(Icons.check_circle, color: AppColors.primary)
                        : null,
                    onTap: () {
                      Navigator.pop(ctx);
                      _setCategory(index, catId);
                    },
                  );
                }),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _AppQueueItem {
  final String packageId;
  final String appLabel;
  final String? categoryId;
  final String? source;
  final double confidence;
  final bool confirmed;

  const _AppQueueItem({
    required this.packageId,
    required this.appLabel,
    this.categoryId,
    this.source,
    this.confidence = 0.0,
    this.confirmed = false,
  });

  _AppQueueItem copyWith({
    String? categoryId,
    String? source,
    double? confidence,
    bool? confirmed,
  }) {
    return _AppQueueItem(
      packageId: packageId,
      appLabel: appLabel,
      categoryId: categoryId ?? this.categoryId,
      source: source ?? this.source,
      confidence: confidence ?? this.confidence,
      confirmed: confirmed ?? this.confirmed,
    );
  }
}
