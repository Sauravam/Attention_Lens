import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../theme/app_typography.dart';
import '../providers/accessibility_provider.dart';
import '../providers/auth_provider.dart';
import '../providers/budget_provider.dart';
import '../providers/notification_prefs_provider.dart';
import '../providers/timer_provider.dart' show sharedPreferencesProvider;
import '../providers/usage_provider.dart';
import '../services/budget_rules_service.dart';
import '../services/export_service.dart';
import '../services/local_db_service.dart';
import '../theme/app_colors.dart';
import '../theme/neubrutalist_decorations.dart';

/// Shared UI orchestrator for Export v2.0.0 to Downloads & SAF Import Preview.
class ExportImportFlow {
  /// Opens Export options dialog (7d/30d/all, Compact vs Full, account info opt-in,
  /// estimated file size, personal-pattern notice), builds JSON in a background
  /// isolate (`compute`), saves via MediaStore / Downloads, and presents Open/Share.
  static Future<void> runExport(BuildContext context, WidgetRef ref) async {
    final profile = ref.read(currentProfileProvider);
    final accountInfo = profile != null
        ? AccountExportInfo(
            uid: profile.uid,
            email: profile.email,
            displayName: profile.name,
          )
        : null;

    final selectedOptions = await showDialog<ExportOptions>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _ExportOptionsDialog(accountInfo: accountInfo),
    );
    if (selectedOptions == null || !context.mounted) return;

    // Show non-blocking progress modal while `compute()` & Downloads write run.
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => _ProgressDialog(
        title: 'Building Local-AI Export',
        subtitle: selectedOptions.compactMode
            ? 'Aggregating insights in Compact mode...'
            : 'Compiling full hourly & behavioral export...',
      ),
    );

    try {
      final exportService = ref.read(exportServiceProvider);
      final db = ref.read(localDbServiceProvider);
      final prefs = ref.read(sharedPreferencesProvider);
      final notif = ref.read(notificationPrefsProvider);
      final accEnabled =
          ref.read(accessibilityEnabledProvider).valueOrNull ?? false;
      final uid = prefs.getString(BudgetRulesService.kActiveBudgetUid);

      final jsonStr = await exportService.generateExportJson(
        db: db,
        prefs: prefs,
        options: selectedOptions,
        notificationPreferences: notif,
        accessibilityEnabled: accEnabled,
        themeMode: prefs.getString('attention_lens_theme_mode') ?? 'light',
        activeUid: uid,
      );

      final saved = await exportService.saveToDownloads(
        jsonContent: jsonStr,
        fileName: ExportService.timestampFileName(),
      );

      if (context.mounted) {
        Navigator.of(context, rootNavigator: true).pop();
      }
      if (!context.mounted) return;

      _showSnack(
        context,
        'Saved ${saved.fileName} to ${saved.displayPath}',
        AppColors.success,
        action: SnackBarAction(
          label: 'Share',
          textColor: Colors.black,
          onPressed: () => exportService.shareExportedFile(saved),
        ),
      );

      await showDialog<void>(
        context: context,
        builder: (ctx) => _ExportSuccessDialog(
          savedFile: saved,
          exportService: exportService,
        ),
      );
    } on PlatformException catch (e) {
      if (context.mounted) {
        Navigator.of(context, rootNavigator: true).pop();
        _showSnack(
          context,
          e.message ?? 'Could not write export to Downloads (${e.code}).',
          AppColors.error,
        );
      }
    } catch (e) {
      if (context.mounted) {
        Navigator.of(context, rootNavigator: true).pop();
        _showSnack(context, 'Export failed: $e', AppColors.error);
      }
    }
  }

  /// Launches Android SAF file picker, validates JSON + schema, shows record
  /// count & date range preview, and applies only after explicit confirmation.
  static Future<void> runImport(BuildContext context, WidgetRef ref) async {
    final exportService = ref.read(exportServiceProvider);
    try {
      final selection = await exportService.pickJsonFile();
      if (selection == null || !context.mounted) return;

      final preview = ExportService.inspectImportJson(
        selection.content,
        fileName: selection.fileName,
      );
      if (!preview.isValid) {
        if (!context.mounted) return;
        _showSnack(
          context,
          preview.errorMessage ?? 'Selected JSON could not be validated.',
          AppColors.error,
        );
        return;
      }

      final confirmed = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => _ImportPreviewDialog(preview: preview),
      );
      if (confirmed != true || !context.mounted) return;

      final db = ref.read(localDbServiceProvider);
      final prefs = ref.read(sharedPreferencesProvider);
      final uid = prefs.getString(BudgetRulesService.kActiveBudgetUid);
      final result = await ExportService.applyImport(
        db: db,
        prefs: prefs,
        preview: preview,
        uid: uid,
      );

      if (result.success) {
        await ref.read(budgetActionsProvider).refreshForDate();
        if (preview.importedNotificationPrefs != null) {
          await ref
              .read(notificationPrefsProvider.notifier)
              .update(preview.importedNotificationPrefs!);
        }
        ref.invalidate(todayEntriesProvider);
        ref.invalidate(categoryMinutesTodayProvider);
      }

      if (context.mounted) {
        _showSnack(
          context,
          result.message,
          result.success ? AppColors.success : AppColors.error,
        );
      }
    } on PlatformException catch (e) {
      if (context.mounted) {
        _showSnack(
          context,
          e.message ?? 'Could not open selected file (${e.code}).',
          AppColors.error,
        );
      }
    } catch (e) {
      if (context.mounted) {
        _showSnack(context, 'Import failed: $e', AppColors.error);
      }
    }
  }

  static void _showSnack(
    BuildContext context,
    String msg,
    Color color, {
    SnackBarAction? action,
  }) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          msg,
          style: AppTypography.spaceGrotesk(
            fontWeight: FontWeight.w700,
            color: color == AppColors.success ? Colors.black : Colors.white,
          ),
        ),
        backgroundColor: color,
        behavior: SnackBarBehavior.floating,
        action: action,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
    );
  }
}

class _ExportOptionsDialog extends ConsumerStatefulWidget {
  final AccountExportInfo? accountInfo;

  const _ExportOptionsDialog({this.accountInfo});

  @override
  ConsumerState<_ExportOptionsDialog> createState() =>
      _ExportOptionsDialogState();
}

class _ExportOptionsDialogState extends ConsumerState<_ExportOptionsDialog> {
  ExportDateRange _dateRange = ExportDateRange.days30;
  bool _compactMode = true;
  bool _includeAccountInfo = false;
  bool _includeContentOverrides = false;
  ExportEstimate? _estimate;
  bool _estimating = true;

  @override
  void initState() {
    super.initState();
    _recomputeEstimate();
  }

  Future<void> _recomputeEstimate() async {
    setState(() => _estimating = true);
    try {
      final db = ref.read(localDbServiceProvider);
      final svc = ref.read(exportServiceProvider);
      final est = await svc.estimateExportSize(
        db: db,
        options: ExportOptions(
          dateRange: _dateRange,
          compactMode: _compactMode,
          includeAccountInfo: _includeAccountInfo,
          includeContentOverrides: _includeContentOverrides,
          accountInfo: widget.accountInfo,
        ),
      );
      if (mounted) {
        setState(() {
          _estimate = est;
          _estimating = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _estimating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final isLight = brightness == Brightness.light;
    final borderColor = isLight ? AppColors.lightBorder : AppColors.darkBorder;
    final fg = isLight ? AppColors.lightOnBackground : AppColors.darkOnBackground;
    final sub = isLight ? AppColors.lightSubtext : AppColors.darkSubtext;

    return AlertDialog(
      backgroundColor: isLight ? AppColors.lightSurface : AppColors.darkSurface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: borderColor, width: 2.5),
      ),
      title: Row(
        children: [
          Icon(
            Icons.upload_file_outlined,
            color: AppColors.accentText(brightness),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Export AI Backup (v2.0)',
              style: AppTypography.spaceGrotesk(
                fontWeight: FontWeight.w800,
                fontSize: 17,
                color: fg,
              ),
            ),
          ),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'DATE RANGE',
              style: AppTypography.spaceGrotesk(
                fontSize: 12,
                fontWeight: FontWeight.w800,
                letterSpacing: 1.0,
                color: sub,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: ExportDateRange.values.map((r) {
                final selected = r == _dateRange;
                return ChoiceChip(
                  label: Text(
                    r.label,
                    style: AppTypography.spaceGrotesk(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: selected ? Colors.black : fg,
                    ),
                  ),
                  selected: selected,
                  selectedColor: AppColors.primary,
                  side: BorderSide(color: borderColor, width: 1.5),
                  onSelected: (_) {
                    if (_dateRange != r) {
                      setState(() => _dateRange = r);
                      _recomputeEstimate();
                    }
                  },
                );
              }).toList(),
            ),
            const SizedBox(height: 16),

            // Compact vs Full toggle
            Container(
              padding: const EdgeInsets.all(12),
              decoration: NeubrutalistDecorations.standardCard(
                brightness: brightness,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          _compactMode
                              ? 'Compact (AI-optimised)'
                              : 'Full Export (All hourly logs)',
                          style: AppTypography.spaceGrotesk(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: fg,
                          ),
                        ),
                      ),
                      Switch(
                        value: _compactMode,
                        activeTrackColor: AppColors.primary,
                        onChanged: (v) {
                          setState(() => _compactMode = v);
                          _recomputeEstimate();
                        },
                      ),
                    ],
                  ),
                  Text(
                    _compactMode
                        ? 'Drops granular hourly_usage rows while keeping daily_summary, habit_windows & derived_insights for small LLM context windows.'
                        : 'Includes every hourly_usage bucket alongside daily_summary & derived_insights.',
                    style: AppTypography.spaceGrotesk(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                      color: sub,
                      height: 1.35,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),

            // Estimated size pill
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: AppColors.surfaceInfo(brightness),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: AppColors.borderInfo(brightness),
                  width: 1.5,
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.storage_outlined,
                    size: 16,
                    color: AppColors.onSurfaceInfo(brightness),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _estimating
                          ? 'Estimating export size...'
                          : 'Est. size: ${_estimate?.formattedSize ?? "—"} • ${_estimate?.dayCount ?? 0} days (${_estimate?.totalRecordCount ?? 0} records)',
                      style: AppTypography.spaceGrotesk(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: fg,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),

            // Account info opt-in (default OFF)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              value: _includeAccountInfo,
              activeColor: AppColors.primary,
              onChanged: widget.accountInfo == null
                  ? null
                  : (v) => setState(() => _includeAccountInfo = v ?? false),
              title: Text(
                'Include account info (name, email, UID)',
                style: AppTypography.spaceGrotesk(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: fg,
                ),
              ),
              subtitle: Text(
                _includeAccountInfo && widget.accountInfo != null
                    ? widget.accountInfo!.email
                    : 'Off by default for maximum privacy.',
                style: AppTypography.spaceGrotesk(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: sub,
                ),
              ),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              value: _includeContentOverrides,
              activeColor: AppColors.primary,
              onChanged: (v) {
                setState(() => _includeContentOverrides = v ?? false);
                _recomputeEstimate();
              },
              title: Text(
                'Include personal content overrides',
                style: AppTypography.spaceGrotesk(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: fg,
                ),
              ),
              subtitle: Text(
                'Off by default — excludes your custom domain & channel rules from exports.',
                style: AppTypography.spaceGrotesk(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: sub,
                ),
              ),
            ),
            const SizedBox(height: 6),

            // Personal-pattern notice
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.surfaceWarning(brightness),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: AppColors.borderWarning(brightness),
                  width: 1.5,
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    Icons.privacy_tip_outlined,
                    size: 16,
                    color: AppColors.onSurfaceWarning(brightness),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Heads up: this file contains your personal app usage patterns.',
                      style: AppTypography.spaceGrotesk(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppColors.onSurfaceWarning(brightness),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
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
          onPressed: () {
            Navigator.of(context).pop(
              ExportOptions(
                dateRange: _dateRange,
                compactMode: _compactMode,
                includeAccountInfo: _includeAccountInfo,
                accountInfo: widget.accountInfo,
              ),
            );
          },
          child: Text(
            'Export to Downloads',
            style: AppTypography.spaceGrotesk(fontWeight: FontWeight.w800),
          ),
        ),
      ],
    );
  }
}

class _ProgressDialog extends StatelessWidget {
  final String title;
  final String subtitle;

  const _ProgressDialog({
    required this.title,
    required this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    final isLight = Theme.of(context).brightness == Brightness.light;
    return AlertDialog(
      backgroundColor: isLight ? AppColors.lightSurface : AppColors.darkSurface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: isLight ? AppColors.lightBorder : AppColors.darkBorder,
          width: 2.5,
        ),
      ),
      content: Row(
        children: [
          SizedBox(
            width: 28,
            height: 28,
            child: CircularProgressIndicator(
              strokeWidth: 3,
              color: AppColors.accentText(
                isLight ? Brightness.light : Brightness.dark,
              ),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: AppTypography.spaceGrotesk(
                    fontWeight: FontWeight.w800,
                    fontSize: 15,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  style: AppTypography.spaceGrotesk(fontSize: 12),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ExportSuccessDialog extends StatelessWidget {
  final ExportSavedFile savedFile;
  final ExportService exportService;

  const _ExportSuccessDialog({
    required this.savedFile,
    required this.exportService,
  });

  @override
  Widget build(BuildContext context) {
    final isLight = Theme.of(context).brightness == Brightness.light;
    final borderColor = isLight ? AppColors.lightBorder : AppColors.darkBorder;
    final fg = isLight ? AppColors.lightOnBackground : AppColors.darkOnBackground;
    final sub = isLight ? AppColors.lightSubtext : AppColors.darkSubtext;
    final sizeKb = (savedFile.bytesWritten / 1024).toStringAsFixed(1);

    return AlertDialog(
      backgroundColor: isLight ? AppColors.lightSurface : AppColors.darkSurface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: borderColor, width: 2.5),
      ),
      title: Row(
        children: [
          Icon(
            Icons.check_circle_outline,
            color: AppColors.onSurfaceSuccess(
              isLight ? Brightness.light : Brightness.dark,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Export Saved!',
              style: AppTypography.spaceGrotesk(
                fontWeight: FontWeight.w800,
                fontSize: 18,
                color: fg,
              ),
            ),
          ),
        ],
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            savedFile.displayPath,
            style: AppTypography.spaceGrotesk(
              fontWeight: FontWeight.w800,
              fontSize: 14,
              color: fg,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '$sizeKb KB • UTF-8 JSON (Schema 2.0.0) saved in your public Downloads folder.',
            style: AppTypography.spaceGrotesk(fontSize: 12, color: sub),
          ),
        ],
      ),
      actions: [
        TextButton.icon(
          onPressed: () async {
            final opened = await exportService.openExportedFile(savedFile);
            if (!opened && context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    'No JSON viewer installed. Use Share or open from Files app.',
                    style: AppTypography.spaceGrotesk(),
                  ),
                ),
              );
            }
          },
          icon: const Icon(Icons.open_in_new, size: 18),
          label: Text(
            'Open',
            style: AppTypography.spaceGrotesk(fontWeight: FontWeight.w700),
          ),
        ),
        ElevatedButton.icon(
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.primary,
            foregroundColor: Colors.black,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
              side: const BorderSide(color: Colors.black, width: 2),
            ),
          ),
          onPressed: () => exportService.shareExportedFile(savedFile),
          icon: const Icon(Icons.share_outlined, size: 18),
          label: Text(
            'Share',
            style: AppTypography.spaceGrotesk(fontWeight: FontWeight.w800),
          ),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(
            'Done',
            style: AppTypography.spaceGrotesk(fontWeight: FontWeight.w700),
          ),
        ),
      ],
    );
  }
}

class _ImportPreviewDialog extends StatelessWidget {
  final ImportPreview preview;

  const _ImportPreviewDialog({required this.preview});

  @override
  Widget build(BuildContext context) {
    final isLight = Theme.of(context).brightness == Brightness.light;
    final borderColor = isLight ? AppColors.lightBorder : AppColors.darkBorder;
    final fg = isLight ? AppColors.lightOnBackground : AppColors.darkOnBackground;
    final sub = isLight ? AppColors.lightSubtext : AppColors.darkSubtext;

    final rangeLabel = (preview.dateRangeStart != null && preview.dateRangeEnd != null)
        ? '${preview.dateRangeStart} -> ${preview.dateRangeEnd}'
        : 'No dated usage rows';

    return AlertDialog(
      backgroundColor: isLight ? AppColors.lightSurface : AppColors.darkSurface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: borderColor, width: 2.5),
      ),
      title: Row(
        children: [
          Icon(
            Icons.download_done_outlined,
            color: AppColors.onSurfaceSuccess(
              isLight ? Brightness.light : Brightness.dark,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Confirm Backup Import',
              style: AppTypography.spaceGrotesk(
                fontWeight: FontWeight.w800,
                fontSize: 17,
                color: fg,
              ),
            ),
          ),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              preview.fileName,
              style: AppTypography.spaceGrotesk(
                fontWeight: FontWeight.w800,
                fontSize: 13,
                color: fg,
              ),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: NeubrutalistDecorations.pillBadge(
                    color: preview.isV1Migration
                        ? AppColors.nudgeYellow
                        : AppColors.primary,
                    borderColor: borderColor,
                  ),
                  child: Text(
                    preview.isV1Migration
                        ? 'Migrated ${preview.schemaVersion}'
                        : 'Schema v${preview.schemaVersion}',
                    style: AppTypography.spaceGrotesk(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: AppColors.lightOnPrimary,
                    ),
                  ),
                ),
                Text(
                  rangeLabel,
                  style: AppTypography.spaceGrotesk(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: sub,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            ...preview.recordCounts.entries.map((e) {
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      e.key.replaceAll('_', ' '),
                      style: AppTypography.spaceGrotesk(fontSize: 12, color: sub),
                    ),
                    Text(
                      '${e.value}',
                      style: AppTypography.spaceGrotesk(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: fg,
                      ),
                    ),
                  ],
                ),
              );
            }),
            if (preview.importedBudgets != null) ...[
              const SizedBox(height: 10),
              Text(
                'Includes budget allocations (restored as draft unless explicitly committed for today).',
                style: AppTypography.spaceGrotesk(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: AppColors.onSurfaceInfo(
                    isLight ? Brightness.light : Brightness.dark,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(
            'Cancel',
            style: AppTypography.spaceGrotesk(fontWeight: FontWeight.w700),
          ),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.success,
            foregroundColor: Colors.black,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
              side: const BorderSide(color: Colors.black, width: 2),
            ),
          ),
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(
            'Import Data',
            style: AppTypography.spaceGrotesk(fontWeight: FontWeight.w800),
          ),
        ),
      ],
    );
  }
}
