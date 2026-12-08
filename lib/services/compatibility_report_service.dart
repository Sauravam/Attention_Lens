import 'dart:convert';
import 'accessibility_bridge_service.dart';
import 'budget_rules_service.dart';
import 'export_service.dart';
import 'local_db_service.dart';
import 'protection_mode_service.dart';

class CompatibilityCheckItem {
  final String id;
  final String title;
  final String detail;
  final bool passed;
  final bool isWarning;

  const CompatibilityCheckItem({
    required this.id,
    required this.title,
    required this.detail,
    required this.passed,
    this.isWarning = false,
  });
}

/// Builds a strictly redacted, privacy-safe banking & UPI compatibility
/// report (zero user UIDs, zero emails, zero package lists, zero window
/// titles/URLs) and exports it to Downloads via [ExportService].
class CompatibilityReportService {
  CompatibilityReportService._();

  static const String schemaVersion = 'attention_lens_compat_v1';

  /// Keys explicitly redacted / excluded if passed inside any diagnostic source.
  static const Set<String> redactedFields = {
    'uid',
    'email',
    'display_name',
    'displayName',
    'packages',
    'installed_packages',
    'window_title',
    'windowTitle',
    'url',
    'note',
  };

  /// Computes a user-facing 5-point live diagnostic checklist from native + mode state.
  static List<CompatibilityCheckItem> buildChecklist({
    required Map<String, dynamic> nativeDiag,
    required ProtectionModeState modeState,
  }) {
    final anyOverlay = nativeDiag['anyOverlayWindowAttached'] == true;
    final owner = nativeDiag['activeOverlayOwner']?.toString() ?? 'none';
    final cooldown = nativeDiag['financialCooldownActive'] == true;
    final accEnabled = nativeDiag['accessibilityEnabled'] == true;
    final accAlive = nativeDiag['accessibilityInstanceAlive'] == true;
    final finCount =
        (nativeDiag['discoveredFinancialAppsCount'] as num?)?.toInt() ?? 0;
    final upiCount =
        (nativeDiag['discoveredUpiHandlersCount'] as num?)?.toInt() ?? 0;
    final nfcCount =
        (nativeDiag['discoveredNfcPaymentCount'] as num?)?.toInt() ?? 0;
    final sidebarsPresent =
        nativeDiag['detectedOemSidebarsPresent'] == true;
    final lastReason = nativeDiag['lastSafetyGateReason']?.toString() ?? '';

    return [
      CompatibilityCheckItem(
        id: 'zero_idle_overlays',
        title: 'No lingering overlay windows',
        passed: !anyOverlay,
        isWarning: anyOverlay,
        detail: !anyOverlay
            ? 'Zero overlay windows are currently attached while using Attention Lens or banking apps.'
            : 'An overlay from $owner is currently attached ($lastReason). Switching to Payment Mode dismisses it immediately.',
      ),
      CompatibilityCheckItem(
        id: 'financial_auto_bypass',
        title: 'Financial & UPI auto-protection',
        passed: true,
        detail: modeState.isPaymentModeActive || cooldown
            ? 'Active pause engaged: Accessibility inspection and all overlays/alerts are paused (${modeState.isPaymentModeActive ? 'Payment mode' : '10s financial cool-down'}).'
            : 'Ready: $finCount financial apps, $upiCount upi://pay handlers, and $nfcCount NFC payment services auto-pause Accessibility and enforce a 10s post-exit cool-down.',
      ),
      const CompatibilityCheckItem(
        id: 'bounded_safe_insets',
        title: 'Safe system & gesture exclusions',
        passed: true,
        detail:
            'Overlays never cover status/navigation bars, keyboards, Google Sign-In/One Tap, Accessibility shortcuts, Settings, or Notification shade.',
      ),
      CompatibilityCheckItem(
        id: 'operating_mode',
        title: accEnabled
            ? 'Accessibility Guard (${accAlive ? "running" : "idle"})'
            : 'Basic / No-Accessibility Mode',
        passed: !accEnabled || !modeState.isPaymentModeActive,
        isWarning: accEnabled && modeState.mode == OperatingMode.full,
        detail: accEnabled
            ? 'Full mode active. Most banking/UPI apps work seamlessly via auto-bypass; if a strict bank still refuses Accessibility even when paused, switch to Basic Mode or tap 15m Payment Mode below.'
            : 'Accessibility service is OFF/disabled, so banking and UPI apps see zero active window observers while UsageStats limits still track normally.',
      ),
      CompatibilityCheckItem(
        id: 'oem_sidebars',
        title: 'OEM sidebars & floating panels',
        passed: true,
        isWarning: sidebarsPresent,
        detail: sidebarsPresent
            ? 'OEM sidebar/floating panel packages are present on this device and are explicitly excluded by SystemWindowSafetyGate.'
            : 'Standard Android window hierarchy detected; OEM edge panels and gesture bars remain excluded from enforcement.',
      ),
    ];
  }

  /// Pure redacted report builder suitable for unit tests and export.
  static Map<String, dynamic> buildRedactedReportMap({
    required Map<String, dynamic> nativeDiag,
    required ProtectionModeState modeState,
    List<Map<String, dynamic>> recentProtectionEvents = const [],
    DateTime? now,
  }) {
    final current = (now ?? DateTime.now()).toLocal();
    final safeEvents = <Map<String, dynamic>>[];
    for (final raw in recentProtectionEvents.take(15)) {
      safeEvents.add({
        'date': raw['date']?.toString() ?? '',
        'feature': raw['feature']?.toString() ?? '',
        'from_state': raw['from_state']?.toString() ?? '',
        'to_state': raw['to_state']?.toString() ?? '',
        'source': raw['source']?.toString() ?? '',
      });
    }

    return {
      'report_schema': schemaVersion,
      'generated_at_iso': ExportService.formatIso8601WithOffset(current),
      'generated_date': BudgetRulesService.dateKey(current),
      'redacted': true,
      'privacy_note':
          'Redacted diagnostic report: contains no account emails, user IDs, installed package names, window titles, or URLs.',
      'device': {
        'manufacturer': nativeDiag['deviceManufacturer']?.toString() ?? 'unknown',
        'brand': nativeDiag['deviceBrand']?.toString() ?? 'unknown',
        'model': nativeDiag['deviceModel']?.toString() ?? 'unknown',
        'android_release': nativeDiag['androidRelease']?.toString() ?? 'unknown',
        'sdk_int': (nativeDiag['sdkInt'] as num?)?.toInt() ?? 0,
      },
      'operating_mode': {
        'mode': modeState.mode.code,
        'previous_base_mode': modeState.previousBaseMode.code,
        'is_payment_mode_active': modeState.isPaymentModeActive,
        'payment_mode_until_ms': modeState.paymentUntilMs,
        'payment_mode_used_today': modeState.paymentUsedToday,
        'payment_mode_max_per_day': modeState.maxPaymentPerDay,
      },
      'permissions_health': {
        'accessibility_enabled': nativeDiag['accessibilityEnabled'] == true,
        'accessibility_instance_alive':
            nativeDiag['accessibilityInstanceAlive'] == true,
        'overlay_permission_granted':
            nativeDiag['overlayPermissionGranted'] == true,
        'usage_access_granted': nativeDiag['usageAccessGranted'] == true,
        'exact_alarms_granted': nativeDiag['exactAlarmsGranted'] == true,
        'battery_optimization_exempt':
            nativeDiag['batteryOptimizationExempt'] == true,
        'monitor_service_running': nativeDiag['monitorServiceRunning'] == true,
      },
      'overlay_and_safety_gate': {
        'any_overlay_window_attached':
            nativeDiag['anyOverlayWindowAttached'] == true,
        'active_overlay_owner':
            nativeDiag['activeOverlayOwner']?.toString() ?? 'none',
        'last_safety_gate_reason':
            nativeDiag['lastSafetyGateReason']?.toString() ?? '',
        'financial_cooldown_active':
            nativeDiag['financialCooldownActive'] == true,
        'detected_oem_sidebars_present':
            nativeDiag['detectedOemSidebarsPresent'] == true,
      },
      'discovered_financial_summary': {
        'financial_apps_count':
            (nativeDiag['discoveredFinancialAppsCount'] as num?)?.toInt() ?? 0,
        'upi_handlers_count':
            (nativeDiag['discoveredUpiHandlersCount'] as num?)?.toInt() ?? 0,
        'nfc_payment_services_count':
            (nativeDiag['discoveredNfcPaymentCount'] as num?)?.toInt() ?? 0,
        'enabled_accessibility_services_count':
            (nativeDiag['discoveredAccessibilityServicesCount'] as num?)
                    ?.toInt() ??
                0,
      },
      'recent_protection_mode_events': safeEvents,
    };
  }

  static Future<ExportSavedFile> exportToDownloads({
    required AccessibilityBridgeService bridge,
    required LocalDbService db,
    required ExportService exportService,
    required ProtectionModeState modeState,
    DateTime? now,
  }) async {
    final current = (now ?? DateTime.now()).toLocal();
    final diag = await bridge.getCompatibilityDiagnostics();
    final events = await db.getProtectionEvents(
      startDate: BudgetRulesService.dateKey(
        current.subtract(const Duration(days: 7)),
      ),
    );
    final doc = buildRedactedReportMap(
      nativeDiag: diag,
      modeState: modeState,
      recentProtectionEvents: events,
      now: current,
    );
    final pretty = const JsonEncoder.withIndent('  ').convert(doc);
    final stamp =
        '${current.year.toString().padLeft(4, '0')}-${current.month.toString().padLeft(2, '0')}-${current.day.toString().padLeft(2, '0')}_${current.hour.toString().padLeft(2, '0')}${current.minute.toString().padLeft(2, '0')}';
    return exportService.saveToDownloads(
      jsonContent: pretty,
      fileName: 'attention_lens_compat_$stamp.json',
    );
  }
}
