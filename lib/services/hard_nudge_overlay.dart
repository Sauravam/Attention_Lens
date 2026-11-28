import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:system_alert_window/system_alert_window.dart';
import '../models/risk_prediction.dart';

/// Phase 4 — Hard nudge overlay service.
///
/// Uses Android's SYSTEM_ALERT_WINDOW permission to display a floating
/// overlay banner on top of any app when the user's budget is HIGH risk.
///
/// v2.x of system_alert_window uses a simplified API:
///   - showSystemWindow() draws the overlay with basic config
///   - closeSystemWindow() dismisses it
///
/// The overlay auto-dismisses after [_autoDismissSeconds].
///
/// Requires SYSTEM_ALERT_WINDOW permission (the "Draw Over Other Apps" card
/// in the Permission screen). Silently no-ops if not granted.
class HardNudgeOverlayService {
  static const int _autoDismissSeconds = 30;

  bool _initialized = false;
  DateTime? _lastShownAt;

  // Minimum gap between overlays — prevents repeated firing every 15 minutes.
  static const Duration _minInterval = Duration(minutes: 45);

  // ── Initialization ─────────────────────────────────────────────────────────

  Future<void> initialize() async {
    if (_initialized) return;
    try {
      // v2.x: check and request permission; there is no separate init call
      final granted = await SystemAlertWindow.checkPermissions(
            prefMode: SystemWindowPrefMode.OVERLAY) ??
          false;
      _initialized = granted;
    } catch (_) {
      // Permission not granted or device doesn't support overlay.
    }
  }

  // ── Show / dismiss ─────────────────────────────────────────────────────────

  /// Show a hard nudge for a HIGH risk [prediction].
  ///
  /// No-ops if:
  ///   - Risk level is not 'high'
  ///   - Not initialized (permission revoked)
  ///   - Shown within the last 45 minutes (anti-spam)
  Future<void> showForPrediction(RiskPrediction prediction) async {
    if (!_initialized) return;
    if (prediction.riskLevel != 'high') return;

    // Anti-spam: don't show again if recently shown
    if (_lastShownAt != null &&
        DateTime.now().difference(_lastShownAt!) < _minInterval) {
      return;
    }

    try {
      await SystemAlertWindow.showSystemWindow(
        height: 200,
        gravity: SystemWindowGravity.TOP,
        prefMode: SystemWindowPrefMode.OVERLAY,
        // v2.x uses notificationTitle / notificationBody for the content
        notificationTitle: '⚠️ Budget Overdrawn — ${prediction.categoryId}',
        notificationBody: prediction.reasoning.length > 100
            ? '${prediction.reasoning.substring(0, 97)}…'
            : prediction.reasoning,
      );

      _lastShownAt = DateTime.now();

      // Auto-dismiss after 30 seconds
      Future.delayed(
        const Duration(seconds: _autoDismissSeconds),
        closeOverlay,
      );
    } catch (_) {
      // Overlay may fail if permission was revoked since last check
    }
  }

  /// Close the overlay programmatically.
  Future<void> closeOverlay() async {
    try {
      await SystemAlertWindow.closeSystemWindow(
        prefMode: SystemWindowPrefMode.OVERLAY,
      );
    } catch (_) {
      // Ignore — window may already be closed
    }
  }
}

// ── Overlay button handler (for future native callback wiring) ────────────────

/// Handles taps on overlay action buttons.
/// 'dismiss' → close the overlay.
/// 'focus'   → close then bring Attention Lens to foreground.
void onOverlayButtonTap(String tag) {
  if (tag == 'dismiss') {
    SystemAlertWindow.closeSystemWindow(
        prefMode: SystemWindowPrefMode.OVERLAY);
  } else if (tag == 'focus') {
    SystemAlertWindow.closeSystemWindow(
        prefMode: SystemWindowPrefMode.OVERLAY);
    // Bring the app to foreground via native MethodChannel
    const channel = MethodChannel('com.attentionlens/usage_stats');
    channel.invokeMethod('bringToForeground');
  }
}

// ── Riverpod provider ─────────────────────────────────────────────────────────

final hardNudgeOverlayProvider = Provider<HardNudgeOverlayService>((ref) {
  final service = HardNudgeOverlayService();
  service.initialize();
  return service;
});
