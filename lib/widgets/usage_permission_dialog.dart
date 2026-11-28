import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import '../providers/permission_provider.dart';
import '../theme/app_colors.dart';

/// A Neubrutalist-styled bottom sheet that appears when Usage Access is
/// missing mid-session (e.g. user revoked it in Settings).
///
/// Auto-dismisses when [usagePermissionNotifierProvider] becomes true.
/// Usage:
/// ```dart
/// UsagePermissionDialog.show(context);
/// ```
class UsagePermissionDialog extends ConsumerStatefulWidget {
  const UsagePermissionDialog._();

  /// Show the dialog as a modal bottom sheet.
  static Future<void> show(BuildContext context) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      isDismissible: false,
      enableDrag: false,
      backgroundColor: Colors.transparent,
      builder: (_) => const UsagePermissionDialog._(),
    );
  }

  @override
  ConsumerState<UsagePermissionDialog> createState() =>
      _UsagePermissionDialogState();
}

class _UsagePermissionDialogState extends ConsumerState<UsagePermissionDialog>
    with WidgetsBindingObserver {
  static const _channel = MethodChannel('com.attentionlens/usage_stats');
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Re-check permission when user returns from Android settings.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _recheck();
    }
  }

  Future<void> _recheck() async {
    if (!mounted) return;
    setState(() => _checking = true);

    await ref
        .read(usagePermissionNotifierProvider.notifier)
        .recheck();

    if (!mounted) return;
    setState(() => _checking = false);

    final granted = ref.read(usagePermissionGrantedProvider) ?? false;
    if (granted && mounted) {
      Navigator.of(context).pop(); // auto-dismiss ✓
    }
  }

  Future<void> _openSettings() async {
    try {
      await _channel.invokeMethod('openUsageSettings');
    } catch (_) {
      // Fallback: let the lifecycle observer recheck on return
    }
  }

  @override
  Widget build(BuildContext context) {
    final isLight = Theme.of(context).brightness == Brightness.light;
    final bg = isLight ? Colors.white : const Color(0xFF1A1A2E);
    final onBg = isLight ? AppColors.lightOnBackground : Colors.white;
    final subtext = isLight ? AppColors.lightSubtext : AppColors.darkSubtext;
    final border = isLight ? AppColors.lightBorder : AppColors.darkBorder;

    return Container(
      margin: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: border, width: 2.5),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.35),
            offset: const Offset(6, 6),
            blurRadius: 0,
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 28, 24, 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // ── Header row ──────────────────────────────────────────────
              Row(
                children: [
                  Container(
                    width: 52,
                    height: 52,
                    decoration: BoxDecoration(
                      color: AppColors.warning.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppColors.warning, width: 2),
                    ),
                    child: const Icon(
                      Icons.bar_chart_rounded,
                      color: AppColors.warning,
                      size: 26,
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Usage Access Needed',
                          style: GoogleFonts.spaceGrotesk(
                            fontSize: 18,
                            fontWeight: FontWeight.w900,
                            color: onBg,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Permission missing or revoked',
                          style: GoogleFonts.spaceGrotesk(
                            fontSize: 12,
                            color: AppColors.warning,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 20),

              // ── Explanation ──────────────────────────────────────────────
              Text(
                'Attention Lens tracks your daily screen time to manage your '
                'attention budget. Without Usage Access, tracking stops and '
                'your wallets show no data.',
                style: GoogleFonts.spaceGrotesk(
                  fontSize: 14,
                  color: subtext,
                  height: 1.55,
                ),
              ),

              const SizedBox(height: 16),

              // ── How-to hint ──────────────────────────────────────────────
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.06),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: AppColors.primary.withValues(alpha: 0.25),
                    width: 1.5,
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.info_outline,
                        color: AppColors.primary, size: 16),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Settings → Apps → Special app access → '
                        'Usage access → Attention Lens → toggle ON',
                        style: GoogleFonts.spaceGrotesk(
                          fontSize: 12,
                          color: isLight
                              ? AppColors.lightOnBackground
                              : Colors.white70,
                          height: 1.4,
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 24),

              // ── Primary action ───────────────────────────────────────────
              SizedBox(
                width: double.infinity,
                child: _checking
                    ? const Center(child: CircularProgressIndicator())
                    : GestureDetector(
                        onTap: _openSettings,
                        child: Container(
                          padding:
                              const EdgeInsets.symmetric(vertical: 16),
                          decoration: BoxDecoration(
                            color: AppColors.primary,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: isLight
                                  ? AppColors.lightBorder
                                  : AppColors.darkBorder,
                              width: 2.5,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.25),
                                offset: const Offset(4, 4),
                                blurRadius: 0,
                              ),
                            ],
                          ),
                          child: Center(
                            child: Text(
                              'Grant Access →',
                              style: GoogleFonts.spaceGrotesk(
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ),
                      ),
              ),

              const SizedBox(height: 12),

              // ── Privacy note ─────────────────────────────────────────────
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.lock_outline, size: 13, color: subtext),
                  const SizedBox(width: 5),
                  Text(
                    'All data stays on your device — nothing is shared.',
                    style: GoogleFonts.spaceGrotesk(
                      fontSize: 11,
                      color: subtext,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
