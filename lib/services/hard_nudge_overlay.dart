import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:system_alert_window/system_alert_window.dart';
import 'accessibility_bridge_service.dart';
import '../models/risk_prediction.dart';

/// Emergency Flutter-side overlay fallback.
///
/// Primary v1.3 enforcement renders natively via `BlockOverlayManager`
/// (`TYPE_ACCESSIBILITY_OVERLAY` when Accessibility is enabled, or
/// `TYPE_APPLICATION_OVERLAY` via `AttentionMonitorService`), so overlays do
/// not depend on a Flutter background engine or WorkManager 15-min cadence.
///
/// This helper removes the legacy 45-minute cooldown, HIGH-risk gate, and
/// 30-second auto-dismiss timer so explicit UI callers are never silently
/// suppressed or prematurely hidden.
class HardNudgeOverlayService {
  bool _initialized = false;

  Future<void> initialize() async {
    if (_initialized) return;
    try {
      final granted = await AccessibilityBridgeService().hasOverlayPermission();
      _initialized = granted;
    } catch (_) {}
  }

  /// Show a persistent overlay for an overdrawn category.
  Future<void> showForOverdrawn({
    required String categoryId,
    required String title,
    required String body,
  }) async {
    await initialize();
    if (!_initialized) return;
    try {
      await SystemAlertWindow.showSystemWindow(
        height: 220,
        gravity: SystemWindowGravity.CENTER,
        prefMode: SystemWindowPrefMode.OVERLAY,
        notificationTitle: title,
        notificationBody: body.length > 100 ? '${body.substring(0, 97)}…' : body,
      );
      await SystemAlertWindow.sendMessageToOverlay({
        'title': title,
        'body': body,
        'categoryId': categoryId,
      });
    } catch (_) {}
  }

  /// Show an overlay without artificial cooldown or auto-dismiss.
  Future<void> showForPrediction(RiskPrediction prediction) async {
    await showForOverdrawn(
      categoryId: prediction.categoryId,
      title: 'Budget Overdrawn — ${prediction.categoryId}',
      body: prediction.reasoning,
    );
  }

  /// Close the overlay programmatically.
  Future<void> closeOverlay() async {
    try {
      await SystemAlertWindow.closeSystemWindow(
        prefMode: SystemWindowPrefMode.OVERLAY,
      );
    } catch (_) {}
  }
}

/// Handles taps on overlay action buttons.
void onOverlayButtonTap(String tag) {
  if (tag == 'dismiss') {
    SystemAlertWindow.closeSystemWindow(
        prefMode: SystemWindowPrefMode.OVERLAY);
  } else if (tag == 'focus') {
    SystemAlertWindow.closeSystemWindow(
        prefMode: SystemWindowPrefMode.OVERLAY);
    const channel = MethodChannel('com.attentionlens/usage_stats');
    channel.invokeMethod('bringToForeground');
  }
}

final hardNudgeOverlayProvider = Provider<HardNudgeOverlayService>((ref) {
  final service = HardNudgeOverlayService();
  service.initialize();
  return service;
});
