import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../providers/accessibility_provider.dart';
import '../../services/budget_rules_service.dart';
import '../../services/export_service.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_typography.dart';
import '../../theme/neubrutalist_decorations.dart';
import '../../widgets/sub_page_header.dart';

/// Injectable diagnostic report loader so Overlay Doctor renders cleanly in
/// both live runtime and widget tests without platform channels.
final overlayDoctorReportProvider =
    FutureProvider.autoDispose<Map<String, dynamic>>((ref) {
  return ref.read(accessibilityBridgeServiceProvider).getOverlayDoctorReport();
});

class OverlayDoctorScreen extends ConsumerStatefulWidget {
  const OverlayDoctorScreen({super.key});

  @override
  ConsumerState<OverlayDoctorScreen> createState() =>
      _OverlayDoctorScreenState();
}

class _OverlayDoctorScreenState extends ConsumerState<OverlayDoctorScreen> {
  bool _testingOverlay = false;
  bool _simulating = false;
  bool _exporting = false;
  String? _testStatusMsg;

  Future<void> _refresh() async {
    ref.invalidate(overlayDoctorReportProvider);
    ref.invalidate(nativeEnforcementHealthProvider);
    await ref.read(overlayDoctorReportProvider.future).catchError((_) => const <String, dynamic>{});
  }

  Future<void> _runTestOverlay() async {
    setState(() {
      _testingOverlay = true;
      _testStatusMsg = null;
    });
    final res = await ref.read(accessibilityBridgeServiceProvider).testOverlayNow();
    if (!mounted) return;
    final shown = res['shown'] == true;
    final mech = res['mechanism']?.toString() ?? 'unknown';
    final err = res['error']?.toString();
    setState(() {
      _testingOverlay = false;
      _testStatusMsg = shown
          ? 'Test overlay rendered cleanly via $mech (3s auto-dismiss).'
          : 'Test overlay failed via $mech: ${err ?? 'unknown error'}';
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(_testStatusMsg!)),
    );
  }

  Future<void> _simulateOverdrawn() async {
    setState(() => _simulating = true);
    final ok = await ref
        .read(accessibilityBridgeServiceProvider)
        .simulateOverdrawnDebug();
    if (!mounted) return;
    setState(() => _simulating = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? 'Simulated Social = 1m limit, 59s spent. Open any Social app now; overlay should fire within <= 5s.'
              : 'Simulate overdrawn is disabled on this build.',
        ),
      ),
    );
    await _refresh();
  }

  Future<void> _exportDiagnostic() async {
    setState(() => _exporting = true);
    try {
      final bridge = ref.read(accessibilityBridgeServiceProvider);
      final jsonStr = await bridge.exportDiagnosticJson();
      if (jsonStr == null || jsonStr.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Could not read native diagnostics.')),
          );
        }
        return;
      }
      final ts = BudgetRulesService.dateKey(DateTime.now());
      final fileName =
          'attention_lens_overlay_doctor_${ts}_${DateTime.now().millisecondsSinceEpoch}.json';
      final exportSvc = ExportService();
      final saved = await exportSvc.saveToDownloads(
        jsonContent: jsonStr,
        fileName: fileName,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Diagnostic saved to ${saved.displayPath}'),
          action: SnackBarAction(
            label: 'Open',
            onPressed: () => exportSvc.openExportedFile(saved),
          ),
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Export failed: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  String _formatAge(int? ageMs) {
    if (ageMs == null || ageMs < 0) return 'Never / Missing';
    if (ageMs < 1000) return '${ageMs}ms ago';
    final secs = ageMs ~/ 1000;
    if (secs < 60) return '${secs}s ago';
    final mins = secs ~/ 60;
    if (mins < 60) return '${mins}m ${secs % 60}s ago';
    return '${mins ~/ 60}h ${mins % 60}m ago';
  }

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final isLight = brightness == Brightness.light;
    final bg = isLight ? AppColors.lightBackground : AppColors.darkBackground;
    final reportAsync = ref.watch(overlayDoctorReportProvider);

    return Scaffold(
      backgroundColor: bg,
      body: SafeArea(
        child: Column(
          children: [
            const SubPageHeader(pageTitle: 'OVERLAY DOCTOR'),
            Expanded(
              child: reportAsync.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (e, _) => Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text('Failed to load Overlay Doctor: $e'),
                  ),
                ),
                data: (report) {
                  final hbAge = (report['heartbeatAgeMs'] as num?)?.toInt();
                  final snapAge = (report['snapshotAgeMs'] as num?)?.toInt();
                  final isDebuggable =
                      kDebugMode || (report['isDebuggable'] == true);
                  final catRows = (report['categoryProgress'] as List?)
                          ?.whereType<Map>()
                          .map((m) => m.map((k, v) => MapEntry(k.toString(), v)))
                          .toList() ??
                      const <Map<String, dynamic>>[];
                  final traceRows = (report['recentDecisions'] as List?)
                          ?.whereType<Map>()
                          .map((m) => m.map((k, v) => MapEntry(k.toString(), v)))
                          .toList() ??
                      const <Map<String, dynamic>>[];

                  final missedReason =
                      report['missedEnforcementReason']?.toString();

                  return RefreshIndicator(
                    onRefresh: _refresh,
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Text(
                                "Why isn't the overlay showing?",
                                style: AppTypography.spaceGrotesk(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w800,
                                  color: AppColors.primaryText(brightness),
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: 'Refresh diagnostics',
                              onPressed: _refresh,
                              icon: const Icon(Icons.refresh_rounded),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),

                        if (missedReason != null && missedReason.isNotEmpty) ...[
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: AppColors.surfaceDanger(brightness),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: AppColors.borderDanger(brightness),
                                width: 2,
                              ),
                            ),
                            child: Text(
                              'MISSED ENFORCEMENT DETECTED: $missedReason',
                              style: AppTypography.spaceGrotesk(
                                fontSize: 13,
                                fontWeight: FontWeight.w800,
                                color: AppColors.onSurfaceDanger(brightness),
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                        ],

                        // Actions row
                        Wrap(
                          spacing: 10,
                          runSpacing: 10,
                          children: [
                            ConstrainedBox(
                              constraints: const BoxConstraints(minHeight: 48),
                              child: FilledButton.icon(
                                onPressed: _testingOverlay ? null : _runTestOverlay,
                                icon: const Icon(Icons.layers_outlined, size: 18),
                                label: Text(
                                  _testingOverlay
                                      ? 'Testing...'
                                      : 'Test overlay now',
                                ),
                              ),
                            ),
                            if (isDebuggable)
                              ConstrainedBox(
                                constraints: const BoxConstraints(minHeight: 48),
                                child: OutlinedButton.icon(
                                  onPressed: _simulating
                                      ? null
                                      : _simulateOverdrawn,
                                  icon: const Icon(Icons.bug_report_outlined,
                                      size: 18),
                                  label: Text(
                                    _simulating
                                        ? 'Applying...'
                                        : 'Simulate overdrawn',
                                  ),
                                ),
                              ),
                            ConstrainedBox(
                              constraints: const BoxConstraints(minHeight: 48),
                              child: OutlinedButton.icon(
                                onPressed:
                                    _exporting ? null : _exportDiagnostic,
                                icon: const Icon(Icons.download_rounded,
                                    size: 18),
                                label: Text(
                                  _exporting
                                      ? 'Exporting...'
                                      : 'Export diagnostic',
                                ),
                              ),
                            ),
                          ],
                        ),

                        if (_testStatusMsg != null) ...[
                          const SizedBox(height: 10),
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: AppColors.surfaceInfo(brightness),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: AppColors.borderInfo(brightness),
                              ),
                            ),
                            child: Text(
                              _testStatusMsg!,
                              style: AppTypography.spaceGrotesk(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: AppColors.onSurfaceInfo(brightness),
                              ),
                            ),
                          ),
                        ],

                        const SizedBox(height: 14),
                        _DoctorSectionCard(
                          brightness: brightness,
                          title: 'LIVE SERVICE & PERMISSIONS',
                          rows: [
                            (
                              'Operating mode',
                              '${report['protectionMode'] ?? 'unknown'}'
                                  '${report['isPaymentModeActive'] == true ? ' (Payment-safe active)' : ''}'
                            ),
                            (
                              'Accessibility connected',
                              '${report['accessibilityActive'] == true} (enabled=${report['accessibilityEnabled'] == true})'
                            ),
                            (
                              'Foreground Monitor FGS',
                              '${report['monitorRunning'] == true} (heartbeat ${_formatAge(hbAge)})'
                            ),
                            (
                              'Draw Over Other Apps',
                              '${report['overlayGranted'] == true}'
                            ),
                            (
                              'Usage Access / Battery Exempt',
                              'usage=${report['usageGranted'] == true} · battery=${report['batteryExempt'] == true}'
                            ),
                            (
                              'Feature flags',
                              'master=${report['protectionEnabled'] == true} · content=${report['contentDetectionEnabled'] == true} · live=${report['liveTrackingEnabled'] == true}'
                            ),
                            (
                              'Paused / Overlay attached',
                              'paused=${report['pauseActive'] == true} · showing=${report['anyOverlayShowing'] == true} (${report['overlayOwner'] ?? 'NONE'})'
                            ),
                          ],
                        ),

                        const SizedBox(height: 12),
                        _DoctorSectionCard(
                          brightness: brightness,
                          title: 'SNAPSHOT & FOREGROUND EVALUATION',
                          rows: [
                            (
                              'Snapshot date / age',
                              '${report['snapshotDate'] ?? 'missing'} (${_formatAge(snapAge)}, source=${report['budgetSource'] ?? 'unknown'}, stale=${report['snapshotStale'] == true})'
                            ),
                            (
                              'Foreground package',
                              '${report['currentForegroundPackage'] ?? 'none'} (${report['currentForegroundSource'] ?? 'none'})'
                            ),
                            (
                              'Resolved category',
                              '${report['currentResolvedCategory'] ?? 'none'} (${report['currentCategorySource'] ?? 'none'})'
                            ),
                            (
                              'Gate outcome / reason',
                              '${report['currentGateResult'] ?? 'NONE'} · ${report['currentGateReasonCode'] ?? 'NONE'}'
                            ),
                            (
                              'Gate detail',
                              '${report['currentGateDetail'] ?? report['lastSafetyGateReason'] ?? ''}'
                            ),
                          ],
                        ),

                        const SizedBox(height: 12),
                        _CategoryProgressDoctorCard(
                          brightness: brightness,
                          rows: catRows,
                        ),

                        const SizedBox(height: 14),
                        Text(
                          'LAST ${traceRows.length} DECISIONS (AttentionLensGate)',
                          style: AppTypography.spaceGrotesk(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.7,
                            color: AppColors.secondaryText(brightness),
                          ),
                        ),
                        const SizedBox(height: 8),
                        if (traceRows.isEmpty)
                          Container(
                            padding: const EdgeInsets.all(14),
                            decoration: NeubrutalistDecorations.standardCard(
                              brightness: brightness,
                            ),
                            child: Text(
                              'No gate decisions recorded yet. Open another app or tap Test overlay now.',
                              style: AppTypography.spaceGrotesk(
                                fontSize: 13,
                                color: AppColors.secondaryText(brightness),
                              ),
                            ),
                          )
                        else
                          for (final entry in traceRows)
                            _TraceDecisionTile(
                              brightness: brightness,
                              entry: entry,
                            ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DoctorSectionCard extends StatelessWidget {
  final Brightness brightness;
  final String title;
  final List<(String, String)> rows;

  const _DoctorSectionCard({
    required this.brightness,
    required this.title,
    required this.rows,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: NeubrutalistDecorations.standardCard(brightness: brightness),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: AppTypography.spaceGrotesk(
              fontSize: 12,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.7,
              color: AppColors.secondaryText(brightness),
            ),
          ),
          const SizedBox(height: 8),
          for (final (k, v) in rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 140,
                    child: Text(
                      k,
                      style: AppTypography.spaceGrotesk(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: AppColors.secondaryText(brightness),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      v,
                      style: AppTypography.spaceGrotesk(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: AppColors.primaryText(brightness),
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _CategoryProgressDoctorCard extends StatelessWidget {
  final Brightness brightness;
  final List<Map<String, dynamic>> rows;

  const _CategoryProgressDoctorCard({
    required this.brightness,
    required this.rows,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: NeubrutalistDecorations.standardCard(brightness: brightness),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'SPENT VS COMMITTED BUDGET',
            style: AppTypography.spaceGrotesk(
              fontSize: 12,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.7,
              color: AppColors.secondaryText(brightness),
            ),
          ),
          const SizedBox(height: 8),
          for (final r in rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Flexible(
                    fit: FlexFit.tight,
                    child: Text(
                      '${r['categoryName'] ?? r['categoryId']}',
                      style: AppTypography.spaceGrotesk(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: AppColors.primaryText(brightness),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      '${r['spentMinutes'] ?? 0}m (${r['spentSeconds'] ?? 0}s) / '
                      '${r['budgetMinutes'] ?? 'unset'}m (${r['percentUsed'] ?? 0}%)',
                      textAlign: TextAlign.end,
                      style: AppTypography.spaceGrotesk(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppColors.primaryText(brightness),
                      ),
                    ),
                  ),
                  if (r['overdrawn'] == true) ...[
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: AppColors.surfaceDanger(brightness),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color: AppColors.borderDanger(brightness),
                        ),
                      ),
                      child: Text(
                        'OVER',
                        style: AppTypography.spaceGrotesk(
                          fontSize: 10,
                          fontWeight: FontWeight.w800,
                          color: AppColors.onSurfaceDanger(brightness),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _TraceDecisionTile extends StatelessWidget {
  final Brightness brightness;
  final Map<String, dynamic> entry;

  const _TraceDecisionTile({
    required this.brightness,
    required this.entry,
  });

  @override
  Widget build(BuildContext context) {
    final outcome = entry['outcome']?.toString() ?? 'NOT_SHOWN';
    final reason = entry['reasonCode']?.toString() ?? '';
    final fg = entry['foregroundPackage']?.toString() ?? 'none';
    final cat = entry['resolvedCategory']?.toString() ?? 'none';
    final time = entry['timestampLocal']?.toString() ?? '';
    final shortTime = time.length >= 19 ? time.substring(11) : time;
    final detail = entry['detail']?.toString() ?? '';
    final src = entry['source']?.toString() ?? '';
    final mech = entry['overlayMechanism']?.toString() ?? 'NONE';
    final wins = (entry['windowSummary'] as List?)?.join('\n') ?? '';

    final isShown = outcome == 'SHOWN';
    final isFail = outcome == 'ADDVIEW_FAILED' || reason == 'MISSED_ENFORCEMENT';

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      color: AppColors.surfaceFor(brightness),
      child: ExpansionTile(
        tilePadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: isShown
                    ? AppColors.surfaceSuccess(brightness)
                    : (isFail
                        ? AppColors.surfaceDanger(brightness)
                        : AppColors.surfaceWarning(brightness)),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                reason.isEmpty ? outcome : reason,
                style: AppTypography.spaceGrotesk(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  color: isShown
                      ? AppColors.onSurfaceSuccess(brightness)
                      : (isFail
                          ? AppColors.onSurfaceDanger(brightness)
                          : AppColors.onSurfaceWarning(brightness)),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                fg,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTypography.spaceGrotesk(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: AppColors.primaryText(brightness),
                ),
              ),
            ),
          ],
        ),
        subtitle: Text(
          '$shortTime · $src · cat=$cat · $mech',
          style: AppTypography.spaceGrotesk(
            fontSize: 11.5,
            color: AppColors.secondaryText(brightness),
          ),
        ),
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              'detail: $detail\nspentVsLimit: ${entry['spentVsLimit']}\nwindows:\n$wins',
              style: AppTypography.spaceGrotesk(
                fontSize: 11.5,
                color: AppColors.primaryText(brightness),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
