import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../providers/accessibility_provider.dart';
import '../../providers/protection_mode_provider.dart';
import '../../router/app_router.dart';
import '../../services/compatibility_report_service.dart';
import '../../services/export_service.dart';
import '../../services/local_db_service.dart';
import '../../services/protection_mode_service.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_typography.dart';
import '../../theme/neubrutalist_decorations.dart';
import '../../widgets/sub_page_header.dart';

class CompatibilityTroubleshooterScreen extends ConsumerStatefulWidget {
  const CompatibilityTroubleshooterScreen({super.key});

  @override
  ConsumerState<CompatibilityTroubleshooterScreen> createState() =>
      _CompatibilityTroubleshooterScreenState();
}

class _CompatibilityTroubleshooterScreenState
    extends ConsumerState<CompatibilityTroubleshooterScreen> {
  Map<String, dynamic> _nativeDiag = const {};
  bool _loading = true;
  bool _exporting = false;
  ExportSavedFile? _lastExport;
  String? _exportError;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    setState(() => _loading = true);
    final diag =
        await ref.read(accessibilityBridgeServiceProvider).getCompatibilityDiagnostics();
    await ref.read(protectionModeProvider.notifier).refreshFromNative();
    if (!mounted) return;
    setState(() {
      _nativeDiag = diag;
      _loading = false;
    });
  }

  Future<void> _exportReport() async {
    if (_exporting) return;
    setState(() {
      _exporting = true;
      _exportError = null;
    });
    try {
      final saved = await CompatibilityReportService.exportToDownloads(
        bridge: ref.read(accessibilityBridgeServiceProvider),
        db: ref.read(localDbServiceProvider),
        exportService: ref.read(exportServiceProvider),
        modeState: ref.read(protectionModeProvider),
      );
      if (!mounted) return;
      setState(() {
        _lastExport = saved;
        _exporting = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _exportError = 'Could not save compatibility report: $e';
        _exporting = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final isLight = brightness == Brightness.light;
    final bg = isLight ? AppColors.lightBackground : AppColors.darkBackground;
    final fg = AppColors.primaryText(brightness);
    final sub = AppColors.secondaryText(brightness);
    final border = isLight ? AppColors.lightBorder : AppColors.darkBorder;

    final modeState = ref.watch(protectionModeProvider);
    final checklist = CompatibilityReportService.buildChecklist(
      nativeDiag: _nativeDiag,
      modeState: modeState,
    );

    return Scaffold(
      backgroundColor: bg,
      body: SafeArea(
        child: Column(
          children: [
            const SubPageHeader(pageTitle: 'BANKING & UPI DIAGNOSTICS'),
            Expanded(
              child: RefreshIndicator(
                onRefresh: _refresh,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(20, 6, 20, 32),
                  children: [
                    // ── Quick action card: Payment Mode / Operating Mode ───────
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: NeubrutalistDecorations.standardCard(
                        brightness: brightness,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Trouble opening banking or UPI apps?',
                            style: AppTypography.spaceGrotesk(
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                              color: fg,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Some Indian banking and government identity apps refuse to launch if any Accessibility service is enabled, even when Attention Lens never inspects them.',
                            style: AppTypography.spaceGrotesk(
                              fontSize: 13,
                              color: sub,
                              height: 1.4,
                            ),
                          ),
                          const SizedBox(height: 14),
                          Wrap(
                            spacing: 10,
                            runSpacing: 10,
                            children: [
                              FilledButton.icon(
                                onPressed: () async {
                                  final n = ref.read(protectionModeProvider.notifier);
                                  if (modeState.isPaymentModeActive) {
                                    await n.disablePaymentMode(source: 'troubleshooter');
                                  } else {
                                    final res = await n.enablePaymentMode(
                                      durationMinutes: 15,
                                      source: 'troubleshooter',
                                    );
                                    if (!res.allowed && context.mounted) {
                                      ScaffoldMessenger.of(context).showSnackBar(
                                        SnackBar(
                                          content: Text(
                                            res.denialReason ??
                                                'Daily Payment mode limit reached',
                                          ),
                                        ),
                                      );
                                    }
                                  }
                                  await _refresh();
                                },
                                icon: Icon(
                                  modeState.isPaymentModeActive
                                      ? Icons.shield_rounded
                                      : Icons.payments_outlined,
                                ),
                                label: Text(
                                  modeState.isPaymentModeActive
                                      ? 'Resume Protection'
                                      : 'Payment Mode 15m (${modeState.paymentRemainingToday}/6 left)',
                                ),
                              ),
                              OutlinedButton.icon(
                                onPressed: () async {
                                  final target =
                                      modeState.mode == OperatingMode.basic
                                          ? OperatingMode.full
                                          : OperatingMode.basic;
                                  await ref
                                      .read(protectionModeProvider.notifier)
                                      .setOperatingMode(
                                        target,
                                        source: 'troubleshooter',
                                      );
                                  await _refresh();
                                },
                                icon: const Icon(Icons.tune_rounded),
                                label: Text(
                                  modeState.mode == OperatingMode.basic
                                      ? 'Switch to Full Mode'
                                      : 'Use Basic Mode (No Accessibility)',
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 12,
                            children: [
                              TextButton.icon(
                                onPressed: () =>
                                    context.push(AppRoutes.allowedApps),
                                icon: const Icon(Icons.verified_user_outlined, size: 18),
                                label: const Text('View Financial Apps in Allowed Apps'),
                              ),
                              TextButton.icon(
                                onPressed: () => ref
                                    .read(accessibilityBridgeServiceProvider)
                                    .openSettings(),
                                icon: const Icon(Icons.accessibility_new_outlined, size: 18),
                                label: const Text('Android Accessibility Settings'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 18),
                    Text(
                      'LIVE DIAGNOSTIC CHECKLIST',
                      style: AppTypography.spaceGrotesk(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.2,
                        color: sub,
                      ),
                    ),
                    const SizedBox(height: 8),

                    if (_loading)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 20),
                        child: Center(child: CircularProgressIndicator()),
                      )
                    else
                      for (final item in checklist) ...[
                        Container(
                          margin: const EdgeInsets.only(bottom: 10),
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: item.isWarning
                                ? AppColors.surfaceWarning(brightness)
                                : (item.passed
                                    ? AppColors.surfaceSuccess(brightness)
                                    : AppColors.surfaceDanger(brightness)),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: border, width: 1.5),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(
                                item.isWarning
                                    ? Icons.info_outline_rounded
                                    : (item.passed
                                        ? Icons.check_circle_outline_rounded
                                        : Icons.error_outline_rounded),
                                size: 22,
                                color: item.isWarning
                                    ? AppColors.onSurfaceWarning(brightness)
                                    : (item.passed
                                        ? AppColors.onSurfaceSuccess(brightness)
                                        : AppColors.onSurfaceDanger(brightness)),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      item.title,
                                      style: AppTypography.spaceGrotesk(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w800,
                                        color: fg,
                                      ),
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      item.detail,
                                      style: AppTypography.spaceGrotesk(
                                        fontSize: 12,
                                        color: sub,
                                        height: 1.35,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],

                    const SizedBox(height: 14),
                    // ── Export Compatibility Report ────────────────────────────
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: NeubrutalistDecorations.standardCard(
                        brightness: brightness,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Redacted Compatibility Report',
                            style: AppTypography.spaceGrotesk(
                              fontSize: 15,
                              fontWeight: FontWeight.w800,
                              color: fg,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Exports device OEM, mode history, permission health, and gate diagnostics as JSON to Downloads — zero emails, UIDs, app names, or window titles.',
                            style: AppTypography.spaceGrotesk(
                              fontSize: 12,
                              color: sub,
                              height: 1.35,
                            ),
                          ),
                          const SizedBox(height: 12),
                          SizedBox(
                            width: double.infinity,
                            child: FilledButton.icon(
                              onPressed: _exporting ? null : _exportReport,
                              icon: const Icon(Icons.download_outlined),
                              label: Text(
                                _exporting
                                    ? 'Saving report...'
                                    : 'Export compatibility report',
                              ),
                            ),
                          ),
                          if (_exportError != null) ...[
                            const SizedBox(height: 8),
                            Text(
                              _exportError!,
                              style: AppTypography.spaceGrotesk(
                                fontSize: 12,
                                color: AppColors.error,
                              ),
                            ),
                          ],
                          if (_lastExport != null) ...[
                            const SizedBox(height: 10),
                            Text(
                              'Saved to ${_lastExport!.displayPath}',
                              style: AppTypography.spaceGrotesk(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: AppColors.onSurfaceSuccess(brightness),
                              ),
                            ),
                            const SizedBox(height: 6),
                            Row(
                              children: [
                                OutlinedButton(
                                  onPressed: () => ref
                                      .read(exportServiceProvider)
                                      .openExportedFile(_lastExport!),
                                  child: const Text('Open'),
                                ),
                                const SizedBox(width: 8),
                                OutlinedButton(
                                  onPressed: () => ref
                                      .read(exportServiceProvider)
                                      .shareExportedFile(_lastExport!),
                                  child: const Text('Share'),
                                ),
                              ],
                            ),
                          ],
                        ],
                      ),
                    ),

                    const SizedBox(height: 18),
                    Text(
                      'FREQUENTLY ASKED QUESTIONS',
                      style: AppTypography.spaceGrotesk(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.2,
                        color: sub,
                      ),
                    ),
                    const SizedBox(height: 8),
                    ..._faqItems.map(
                      (faq) => Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Material(
                          color: isLight
                              ? AppColors.lightSurface
                              : AppColors.darkSurface,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                            side: BorderSide(color: border, width: 1.5),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: ExpansionTile(
                            title: Text(
                              faq.$1,
                              style: AppTypography.spaceGrotesk(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: fg,
                              ),
                            ),
                            childrenPadding:
                                const EdgeInsets.fromLTRB(16, 0, 16, 14),
                            children: [
                              Text(
                                faq.$2,
                                style: AppTypography.spaceGrotesk(
                                  fontSize: 12,
                                  color: sub,
                                  height: 1.4,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

const List<(String, String)> _faqItems = [
  (
    'Why do some banking or UPI apps complain about Accessibility?',
    'Certain Indian banks, YONO SBI, and RBI-regulated apps query Android\'s list of enabled Accessibility services to block screen-scraping malware. Attention Lens skips password/PIN/OTP fields, never enables flagIncludeNotImportantViews, and enters a zero-reading cool-down for financial apps and upi://pay flows, but apps checking AccessibilityManager.getEnabledAccessibilityServiceList() require the service itself to be disabled while you pay.',
  ),
  (
    'What does one-tap Payment Mode (15m) do?',
    'Payment Mode calls Android\'s AccessibilityService.disableSelf() cleanly, dismisses all overlays, and suppresses heads-up notifications for 15 minutes (up to 6 times/day). When the timer ends, a "Back to full protection" notification lets you re-enable Accessibility in one tap.',
  ),
  (
    'What is Basic Mode (No Accessibility)?',
    'Basic Mode keeps daily app-budget tracking, UsageStats fallback alerts, and Focus Timer working without enabling the Android Accessibility service at all. Choose Basic Mode if your primary bank strictly forbids any enabled Accessibility service.',
  ),
  (
    'Do UPI & banking apps show up in Allowed Apps?',
    'Yes. Core UPI apps (BHIM, Google Pay, PhonePe, Paytm) are always protected, and detected banking, broker, wallet, and 2FA authenticator apps appear under "Financial, UPI & banking" where you can inspect or customize them.',
  ),
];
