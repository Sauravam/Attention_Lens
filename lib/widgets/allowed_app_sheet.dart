import 'package:flutter/material.dart';
import '../models/allowed_app.dart';
import '../services/allowed_apps_policy.dart';
import '../services/budget_rules_service.dart';
import '../theme/app_colors.dart';
import '../theme/app_typography.dart';
import '../theme/neubrutalist_decorations.dart';
import '../widgets/category_chip.dart';

/// Confirmation dialog shown whenever allowing an app whose category is in
/// [AllowedAppsPolicy.kEnforcedCooldownCategories] (Social / Entertainment).
Future<bool> showEnforcedCooldownConfirmDialog(
  BuildContext context, {
  required String appLabel,
  required String categoryId,
  required bool isBudgetCommittedToday,
  required DateTime now,
}) async {
  final brightness = Theme.of(context).brightness;
  final isLight = brightness == Brightness.light;
  final fg = AppColors.primaryText(brightness);
  final bg = isLight ? AppColors.lightSurface : AppColors.darkSurface;
  final border = isLight ? AppColors.lightBorder : AppColors.darkBorder;
  final reasonText = AllowedAppsPolicy.describeCooldown(
    categoryId: categoryId,
    isBudgetCommittedToday: isBudgetCommittedToday,
    now: now,
  );
  final catName = BudgetRulesService.categoryNames[categoryId] ?? categoryId;

  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: bg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: border, width: 2),
      ),
      title: Text(
        'Allow $appLabel?',
        style: AppTypography.spaceGrotesk(
          fontSize: 18,
          fontWeight: FontWeight.w800,
          color: fg,
        ),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CategoryChip(
            categoryId: categoryId,
            label: catName,
            dense: true,
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.surfaceWarning(brightness),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: AppColors.borderWarning(brightness),
                width: 1.5,
              ),
            ),
            child: Text(
              reasonText,
              style: AppTypography.spaceGrotesk(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppColors.onSurfaceWarning(brightness),
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: Text(
            'Cancel',
            style: AppTypography.spaceGrotesk(
              fontWeight: FontWeight.w700,
              color: AppColors.secondaryText(brightness),
            ),
          ),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.primary,
            foregroundColor: AppColors.lightOnPrimary,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
              side: BorderSide(color: border, width: 1.5),
            ),
          ),
          child: Text(
            isBudgetCommittedToday
                ? 'Schedule for Midnight'
                : 'Start Cooldown',
            style: AppTypography.spaceGrotesk(
              fontWeight: FontWeight.w800,
              color: AppColors.lightOnPrimary,
            ),
          ),
        ),
      ],
    ),
  );
  return ok == true;
}

/// Preview modal displaying exact adds, delayed adds, and removals before applying
/// a one-tap preset (Essentials only / Study / Work).
Future<bool> showPresetPreviewDialog(
  BuildContext context, {
  required AllowedPresetPreview preview,
  required bool isBudgetCommittedToday,
  required DateTime now,
}) async {
  final brightness = Theme.of(context).brightness;
  final isLight = brightness == Brightness.light;
  final fg = AppColors.primaryText(brightness);
  final sub = AppColors.secondaryText(brightness);
  final bg = isLight ? AppColors.lightSurface : AppColors.darkSurface;
  final border = isLight ? AppColors.lightBorder : AppColors.darkBorder;

  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: bg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: border, width: 2),
      ),
      title: Text(
        'Apply "${preview.preset.label}" Preset?',
        style: AppTypography.spaceGrotesk(
          fontSize: 18,
          fontWeight: FontWeight.w800,
          color: fg,
        ),
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 360),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (preview.isEmpty)
                Text(
                  'Your allowed list already matches this preset.',
                  style: AppTypography.spaceGrotesk(
                    fontSize: 14,
                    color: sub,
                  ),
                ),
              if (preview.toAddImmediate.isNotEmpty) ...[
                Text(
                  'Allow immediately (${preview.toAddImmediate.length})',
                  style: AppTypography.spaceGrotesk(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: AppColors.onSurfaceSuccess(brightness),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  preview.toAddImmediate
                      .take(8)
                      .map((e) => e.app.appLabel)
                      .join(', ') +
                      (preview.toAddImmediate.length > 8
                          ? ' +${preview.toAddImmediate.length - 8} more'
                          : ''),
                  style: AppTypography.spaceGrotesk(fontSize: 12, color: fg),
                ),
                const SizedBox(height: 12),
              ],
              if (preview.toAddDelayed.isNotEmpty) ...[
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppColors.surfaceWarning(brightness),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: AppColors.borderWarning(brightness),
                      width: 1.5,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${isBudgetCommittedToday ? "Effective at next midnight" : "Effective after cooldown"} (${preview.toAddDelayed.length})',
                        style: AppTypography.spaceGrotesk(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: AppColors.onSurfaceWarning(brightness),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        preview.toAddDelayed
                            .take(6)
                            .map((e) => e.app.appLabel)
                            .join(', ') +
                            (preview.toAddDelayed.length > 6
                                ? ' +${preview.toAddDelayed.length - 6} more'
                                : ''),
                        style: AppTypography.spaceGrotesk(
                          fontSize: 12,
                          color: AppColors.onSurfaceWarning(brightness),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
              ],
              if (preview.toRemove.isNotEmpty) ...[
                Text(
                  'Remove from Allowed (${preview.toRemove.length})',
                  style: AppTypography.spaceGrotesk(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: AppColors.onSurfaceDanger(brightness),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  preview.toRemove
                      .take(8)
                      .map((e) => e.app.appLabel)
                      .join(', ') +
                      (preview.toRemove.length > 8
                          ? ' +${preview.toRemove.length - 8} more'
                          : ''),
                  style: AppTypography.spaceGrotesk(fontSize: 12, color: fg),
                ),
              ],
              const SizedBox(height: 10),
              Text(
                'Locked System Essentials remain protected.',
                style: AppTypography.spaceGrotesk(
                  fontSize: 12,
                  color: sub,
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: Text(
            'Cancel',
            style: AppTypography.spaceGrotesk(
              fontWeight: FontWeight.w700,
              color: sub,
            ),
          ),
        ),
        if (!preview.isEmpty)
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.primary,
              foregroundColor: AppColors.lightOnPrimary,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
                side: BorderSide(color: border, width: 1.5),
              ),
            ),
            child: Text(
              'Confirm Changes',
              style: AppTypography.spaceGrotesk(
                fontWeight: FontWeight.w800,
                color: AppColors.lightOnPrimary,
              ),
            ),
          ),
      ],
    ),
  );
  return confirmed == true;
}

/// Returned from [AllowedAppBottomSheet] describing the user's requested change.
class AllowedAppSheetAction {
  final bool remove;
  final AllowedAppMode mode;
  final int? dailyAllowanceMinutes;
  final bool excludeFromBudget;
  final String categoryId;

  const AllowedAppSheetAction({
    this.remove = false,
    this.mode = AllowedAppMode.always,
    this.dailyAllowanceMinutes,
    this.excludeFromBudget = false,
    required this.categoryId,
  });
}

/// Modal per-app configuration sheet exposing modes (`Always allowed`,
/// `Allow only during Focus Timer sessions`, `Daily allowance`), budget
/// exclusion toggle, category override, and removal.
class AllowedAppBottomSheet extends StatefulWidget {
  final ResolvedAllowedAppEntry entry;
  final bool isBudgetCommittedToday;
  final DateTime now;

  const AllowedAppBottomSheet({
    super.key,
    required this.entry,
    required this.isBudgetCommittedToday,
    required this.now,
  });

  static Future<AllowedAppSheetAction?> show(
    BuildContext context, {
    required ResolvedAllowedAppEntry entry,
    required bool isBudgetCommittedToday,
    required DateTime now,
  }) {
    final brightness = Theme.of(context).brightness;
    final isLight = brightness == Brightness.light;
    return showModalBottomSheet<AllowedAppSheetAction>(
      context: context,
      isScrollControlled: true,
      backgroundColor: isLight ? AppColors.lightSurface : AppColors.darkSurface,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
        side: BorderSide(
          color: isLight ? AppColors.lightBorder : AppColors.darkBorder,
          width: 2,
        ),
      ),
      builder: (_) => AllowedAppBottomSheet(
        entry: entry,
        isBudgetCommittedToday: isBudgetCommittedToday,
        now: now,
      ),
    );
  }

  @override
  State<AllowedAppBottomSheet> createState() => _AllowedAppBottomSheetState();
}

class _AllowedAppBottomSheetState extends State<AllowedAppBottomSheet> {
  static const List<int> _allowancePresets = [15, 30, 60];
  static const List<String> _categories = [
    'deep_work',
    'learning',
    'utility',
    'social',
    'entertainment',
  ];

  late AllowedAppMode _mode;
  late int _allowanceMinutes;
  late bool _excludeFromBudget;
  late String _categoryId;

  @override
  void initState() {
    super.initState();
    final r = widget.entry.rule;
    _mode = r?.mode ?? AllowedAppMode.always;
    _allowanceMinutes = r?.dailyAllowanceMinutes ?? 30;
    _excludeFromBudget = r?.excludeFromBudget ?? false;
    _categoryId = widget.entry.categoryId;
  }

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final isLight = brightness == Brightness.light;
    final fg = AppColors.primaryText(brightness);
    final sub = AppColors.secondaryText(brightness);
    final border = isLight ? AppColors.lightBorder : AppColors.darkBorder;
    final lockedSystem = widget.entry.isSystemEssential;
    final needsDelayNotice = !lockedSystem &&
        widget.entry.rule == null &&
        AllowedAppsPolicy.requiresAllowCooldown(_categoryId);

    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          20,
          16,
          20,
          20 + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: border.withValues(alpha: 0.4),
                  borderRadius: BorderRadius.circular(100),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.entry.app.appLabel,
                        style: AppTypography.spaceGrotesk(
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                          color: fg,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        widget.entry.app.packageId,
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
                if (widget.entry.app.isWorkProfile)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.surfaceInfo(brightness),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: AppColors.borderInfo(brightness),
                      ),
                    ),
                    child: Text(
                      'Work',
                      style: AppTypography.spaceGrotesk(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: AppColors.onSurfaceInfo(brightness),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),

            if (lockedSystem)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.surfaceInfo(brightness),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: AppColors.borderInfo(brightness),
                    width: 1.5,
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.lock_outline_rounded,
                      color: AppColors.onSurfaceInfo(brightness),
                      size: 20,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'System essential (${widget.entry.essentialReason ?? "Core OS"}) — Always allowed and cannot be removed.',
                        style: AppTypography.spaceGrotesk(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: AppColors.onSurfaceInfo(brightness),
                          height: 1.35,
                        ),
                      ),
                    ),
                  ],
                ),
              )
            else ...[
              Text(
                'ALLOWANCE MODE',
                style: AppTypography.spaceGrotesk(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.9,
                  color: sub,
                ),
              ),
              const SizedBox(height: 6),
              _modeOptionTile(
                mode: AllowedAppMode.always,
                title: 'Always allowed',
                subtitle: 'Never covered by overdrawn blocking overlays.',
                brightness: brightness,
              ),
              const SizedBox(height: 6),
              _modeOptionTile(
                mode: AllowedAppMode.focusOnly,
                title: 'Allow only during Focus Timer sessions',
                subtitle: 'Allowed while Focus Timer runs; normal rules otherwise.',
                brightness: brightness,
              ),
              const SizedBox(height: 6),
              _modeOptionTile(
                mode: AllowedAppMode.dailyAllowance,
                title: 'Allow with a daily allowance',
                subtitle: 'Allow up to chosen daily minutes, then enforce budget.',
                brightness: brightness,
              ),
              if (_mode == AllowedAppMode.dailyAllowance) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final m in _allowancePresets)
                      ChoiceChip(
                        label: Text(
                          '${m}m',
                          style: AppTypography.spaceGrotesk(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: _allowanceMinutes == m
                                ? AppColors.lightOnPrimary
                                : fg,
                          ),
                        ),
                        selected: _allowanceMinutes == m,
                        selectedColor: AppColors.primary,
                        backgroundColor: isLight
                            ? AppColors.lightBackground
                            : AppColors.darkSurfaceElevated,
                        side: BorderSide(color: border, width: 1.5),
                        onSelected: (_) =>
                            setState(() => _allowanceMinutes = m),
                      ),
                  ],
                ),
              ],
            ],

            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: NeubrutalistDecorations.standardCard(
                brightness: brightness,
              ),
              child: Material(
                color: Colors.transparent,
                child: SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    "Don't count toward budget",
                    style: AppTypography.spaceGrotesk(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: fg,
                    ),
                  ),
                  subtitle: Text(
                    'Default off · Usage stays visible in Statement & Insights.',
                    style: AppTypography.spaceGrotesk(
                      fontSize: 12,
                      color: sub,
                    ),
                  ),
                  value: _excludeFromBudget,
                  onChanged: (v) => setState(() => _excludeFromBudget = v),
                ),
              ),
            ),

            const SizedBox(height: 14),
            Text(
              'CATEGORY',
              style: AppTypography.spaceGrotesk(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.9,
                color: sub,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final catId in _categories)
                  GestureDetector(
                    onTap: () => setState(() => _categoryId = catId),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: _categoryId == catId
                            ? AppColors.categorySurfaceColor(catId, brightness)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(100),
                        border: Border.all(
                          color: _categoryId == catId
                              ? AppColors.categoryBorderColor(catId, brightness)
                              : border,
                          width: _categoryId == catId ? 2 : 1.2,
                        ),
                      ),
                      child: Text(
                        BudgetRulesService.categoryNames[catId] ?? catId,
                        style: AppTypography.spaceGrotesk(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: _categoryId == catId
                              ? AppColors.categoryTextColor(catId, brightness)
                              : fg,
                        ),
                      ),
                    ),
                  ),
              ],
            ),

            if (needsDelayNotice) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppColors.surfaceWarning(brightness),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: AppColors.borderWarning(brightness),
                    width: 1.5,
                  ),
                ),
                child: Text(
                  AllowedAppsPolicy.describeCooldown(
                    categoryId: _categoryId,
                    isBudgetCommittedToday: widget.isBudgetCommittedToday,
                    now: widget.now,
                  ),
                  style: AppTypography.spaceGrotesk(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AppColors.onSurfaceWarning(brightness),
                    height: 1.35,
                  ),
                ),
              ),
            ],

            const SizedBox(height: 16),
            Row(
              children: [
                if (!lockedSystem && widget.entry.rule != null) ...[
                  Expanded(
                    child: SizedBox(
                      height: 48,
                      child: OutlinedButton(
                        onPressed: () => Navigator.pop(
                          context,
                          AllowedAppSheetAction(
                            remove: true,
                            categoryId: _categoryId,
                          ),
                        ),
                        style: OutlinedButton.styleFrom(
                          side: BorderSide(
                            color: AppColors.borderDanger(brightness),
                            width: 1.5,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        child: Text(
                          'Remove from allowed list',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTypography.spaceGrotesk(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: AppColors.onSurfaceDanger(brightness),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: SizedBox(
                    height: 48,
                    child: FilledButton(
                      onPressed: () => Navigator.pop(
                        context,
                        AllowedAppSheetAction(
                          remove: false,
                          mode: _mode,
                          dailyAllowanceMinutes:
                              _mode == AllowedAppMode.dailyAllowance
                                  ? _allowanceMinutes
                                  : null,
                          excludeFromBudget: _excludeFromBudget,
                          categoryId: _categoryId,
                        ),
                      ),
                      style: FilledButton.styleFrom(
                        backgroundColor: AppColors.primary,
                        foregroundColor: AppColors.lightOnPrimary,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                          side: BorderSide(color: border, width: 2),
                        ),
                      ),
                      child: Text(
                        lockedSystem
                            ? 'Save Settings'
                            : (widget.entry.rule == null
                                ? 'Allow App'
                                : 'Save Changes'),
                        style: AppTypography.spaceGrotesk(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          color: AppColors.lightOnPrimary,
                        ),
                      ),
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

  Widget _modeOptionTile({
    required AllowedAppMode mode,
    required String title,
    required String subtitle,
    required Brightness brightness,
  }) {
    final selected = _mode == mode;
    final border = brightness == Brightness.light
        ? AppColors.lightBorder
        : AppColors.darkBorder;
    final fg = AppColors.primaryText(brightness);
    final sub = AppColors.secondaryText(brightness);
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: () => setState(() => _mode = mode),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: selected
              ? AppColors.surfaceAccent(brightness)
              : (brightness == Brightness.light
                  ? AppColors.lightBackground
                  : AppColors.darkSurfaceElevated),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? AppColors.primary : border,
            width: selected ? 2 : 1.2,
          ),
        ),
        child: Row(
          children: [
            Icon(
              selected ? Icons.radio_button_checked : Icons.radio_button_off,
              color: selected ? AppColors.accentText(brightness) : sub,
              size: 20,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: AppTypography.spaceGrotesk(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: fg,
                    ),
                  ),
                  Text(
                    subtitle,
                    style: AppTypography.spaceGrotesk(
                      fontSize: 12,
                      color: sub,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
