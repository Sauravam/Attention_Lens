import 'dart:async';
import 'package:flutter/services.dart';
import '../models/nudge_event.dart';

class VisibleAppWindow {
  final String packageId;
  final int left;
  final int top;
  final int right;
  final int bottom;

  const VisibleAppWindow({
    required this.packageId,
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
  });

  factory VisibleAppWindow.fromMap(Map<dynamic, dynamic> map) =>
      VisibleAppWindow(
        packageId: map['packageId'] as String? ?? '',
        left: (map['left'] as num?)?.toInt() ?? 0,
        top: (map['top'] as num?)?.toInt() ?? 0,
        right: (map['right'] as num?)?.toInt() ?? 0,
        bottom: (map['bottom'] as num?)?.toInt() ?? 0,
      );
}

class ContentSignalEvent {
  final String signalType; // 'content_signal' | 'app_switch' | 'screen_off' | 'service_disabled' | 'protection_off'
  final String packageId;
  final String source; // 'youtube_app' | 'browser' | 'youtube_music' | 'podcast' | 'reddit' | 'lifecycle'
  final String? title;
  final String? channel;
  final String? domain;
  final String? urlPath;
  final String? searchQuery;
  final String? categoryChip;
  final int? durationSeconds;
  final bool isShorts;
  final bool isLive;
  final bool hasPlaylist;
  final int timestampMs;

  const ContentSignalEvent({
    this.signalType = 'content_signal',
    required this.packageId,
    required this.source,
    this.title,
    this.channel,
    this.domain,
    this.urlPath,
    this.searchQuery,
    this.categoryChip,
    this.durationSeconds,
    this.isShorts = false,
    this.isLive = false,
    this.hasPlaylist = false,
    required this.timestampMs,
  });

  bool get isLifecycleFlush => signalType != 'content_signal';

  factory ContentSignalEvent.fromMap(Map<dynamic, dynamic> map) =>
      ContentSignalEvent(
        signalType: map['signalType'] as String? ?? 'content_signal',
        packageId: map['packageId'] as String? ?? '',
        source: map['source'] as String? ?? 'browser',
        title: map['title'] as String?,
        channel: map['channel'] as String?,
        domain: map['domain'] as String?,
        urlPath: map['urlPath'] as String?,
        searchQuery: map['searchQuery'] as String?,
        categoryChip: map['categoryChip'] as String?,
        durationSeconds: (map['durationSeconds'] as num?)?.toInt(),
        isShorts: map['isShorts'] as bool? ?? false,
        isLive: map['isLive'] as bool? ?? false,
        hasPlaylist: map['hasPlaylist'] as bool? ?? false,
        timestampMs: (map['timestampMs'] as num?)?.toInt() ??
            DateTime.now().millisecondsSinceEpoch,
      );
}

class PauseProtectionState {
  final int usedCount;
  final int maxPerDay;
  final int pausedUntilMs;
  final bool isPausedNow;

  const PauseProtectionState({
    this.usedCount = 0,
    this.maxPerDay = 2,
    this.pausedUntilMs = 0,
    this.isPausedNow = false,
  });

  int get remainingToday => (maxPerDay - usedCount).clamp(0, maxPerDay);
}

class NativeEnforcementHealth {
  final int lastHeartbeatMs;
  final bool monitorRunning;
  final bool accessibilityActive;
  final bool accessibilityEnabled;
  final bool overlayGranted;
  final bool usageGranted;
  final String protectionMode;
  final bool isPaymentModeActive;
  final bool anyOverlayShowing;
  final String overlayOwner;
  final String lastSafetyGateReason;
  final bool snapshotResyncNeeded;
  final String? missedEnforcementReason;
  final int missedEnforcementTs;

  const NativeEnforcementHealth({
    this.lastHeartbeatMs = 0,
    this.monitorRunning = false,
    this.accessibilityActive = false,
    this.accessibilityEnabled = false,
    this.overlayGranted = false,
    this.usageGranted = false,
    this.protectionMode = 'full',
    this.isPaymentModeActive = false,
    this.anyOverlayShowing = false,
    this.overlayOwner = 'none',
    this.lastSafetyGateReason = '',
    this.snapshotResyncNeeded = false,
    this.missedEnforcementReason,
    this.missedEnforcementTs = 0,
  });
}

class PaymentModeStatus {
  final bool isPaymentModeActive;
  final String protectionMode;
  final String previousMode;
  final int untilMs;
  final int usedToday;
  final int remainingToday;
  final int maxPerDay;
  final bool capped;

  const PaymentModeStatus({
    this.isPaymentModeActive = false,
    this.protectionMode = 'full',
    this.previousMode = 'full',
    this.untilMs = 0,
    this.usedToday = 0,
    this.remainingToday = 6,
    this.maxPerDay = 6,
    this.capped = false,
  });

  factory PaymentModeStatus.fromMap(Map<dynamic, dynamic> map) {
    final maxPerDay = (map['maxPerDay'] as num?)?.toInt() ?? 6;
    final used = (map['usedToday'] as num?)?.toInt() ?? 0;
    return PaymentModeStatus(
      isPaymentModeActive: map['isPaymentModeActive'] as bool? ?? false,
      protectionMode: (map['protectionMode'] as String?) ?? 'full',
      previousMode: (map['previousMode'] as String?) ?? 'full',
      untilMs: (map['untilMs'] as num?)?.toInt() ?? 0,
      usedToday: used,
      remainingToday: (map['remainingToday'] as num?)?.toInt() ??
          (maxPerDay - used).clamp(0, maxPerDay),
      maxPerDay: maxPerDay,
      capped: map['capped'] as bool? ?? (used >= maxPerDay),
    );
  }
}

/// Consolidated native permission + device profile snapshot returned off the UI
/// thread (cached for 500ms natively unless `forceRefresh = true`).
class NativePermissionBundle {
  final bool usageGranted;
  final bool overlayGranted;
  final bool exactAlarmsGranted;
  final bool batteryExempt;
  final bool accessibilityEnabled;
  final bool restrictedSettingsLikely;
  final String manufacturer;
  final String brand;
  final int sdkInt;
  final String installerPackage;

  const NativePermissionBundle({
    this.usageGranted = false,
    this.overlayGranted = false,
    this.exactAlarmsGranted = false,
    this.batteryExempt = false,
    this.accessibilityEnabled = false,
    this.restrictedSettingsLikely = false,
    this.manufacturer = '',
    this.brand = '',
    this.sdkInt = 33,
    this.installerPackage = '',
  });

  factory NativePermissionBundle.fromMap(Map<dynamic, dynamic> map) {
    return NativePermissionBundle(
      usageGranted: map['usageGranted'] as bool? ?? false,
      overlayGranted: map['overlayGranted'] as bool? ?? false,
      exactAlarmsGranted: map['exactAlarmsGranted'] as bool? ?? false,
      batteryExempt: map['batteryExempt'] as bool? ?? false,
      accessibilityEnabled: map['accessibilityEnabled'] as bool? ?? false,
      restrictedSettingsLikely:
          map['restrictedSettingsLikely'] as bool? ?? false,
      manufacturer: (map['manufacturer'] as String?) ?? '',
      brand: (map['brand'] as String?) ?? '',
      sdkInt: (map['sdkInt'] as num?)?.toInt() ?? 33,
      installerPackage: (map['installerPackage'] as String?) ?? '',
    );
  }
}

/// Bridge to Android's `AttentionAccessibilityService` and native enforcement
/// store via MethodChannel + EventChannel.
class AccessibilityBridgeService {
  static const _channel = MethodChannel('com.attentionlens/accessibility');
  static const _usageChannel = MethodChannel('com.attentionlens/usage_stats');
  static const _events = EventChannel('com.attentionlens/accessibility_events');
  static const _permEvents = EventChannel('com.attentionlens/permission_events');

  Stream<ContentSignalEvent>? _cachedStream;
  Stream<NativePermissionBundle>? _cachedPermStream;

  Future<bool> isEnabled() async {
    try {
      return await _channel.invokeMethod<bool>('isAccessibilityEnabled') ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// Fast off-UI-thread permission bundle (natively cached 500ms unless forced).
  Future<NativePermissionBundle?> getPermissionBundle({
    bool forceRefresh = false,
  }) async {
    try {
      final raw = await _channel.invokeMapMethod<dynamic, dynamic>(
        'getPermissionBundle',
        {'forceRefresh': forceRefresh},
      );
      if (raw == null) return null;
      return NativePermissionBundle.fromMap(raw);
    } catch (_) {
      return null;
    }
  }

  /// Reactive stream pushed by Android's `ContentObserver` on Accessibility
  /// settings changes or `Activity.onResume` — zero polling.
  Stream<NativePermissionBundle> get permissionEventStream {
    _cachedPermStream ??= _permEvents.receiveBroadcastStream().map((raw) {
      if (raw is Map) {
        return NativePermissionBundle.fromMap(raw);
      }
      return const NativePermissionBundle();
    }).asBroadcastStream();
    return _cachedPermStream!;
  }

  Future<bool> hasOverlayPermission() async {
    try {
      return await _channel.invokeMethod<bool>('hasOverlayPermission') ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> isBatteryOptimizationExempt() async {
    try {
      return await _channel.invokeMethod<bool>('isBatteryOptimizationExempt') ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<void> openUsageSettings() async {
    try {
      await _usageChannel.invokeMethod('openUsageSettings');
    } catch (_) {}
  }

  Future<void> openOverlaySettings() async {
    try {
      await _channel.invokeMethod('openOverlaySettings');
    } catch (_) {}
  }

  Future<void> openBatteryOptimizationSettings() async {
    try {
      await _channel.invokeMethod('openBatteryOptimizationSettings');
    } catch (_) {}
  }

  Future<void> openAppInfoSettings() async {
    try {
      await _channel.invokeMethod('openAppInfoSettings');
    } catch (_) {}
  }

  Future<void> openAppNotificationSettings() async {
    try {
      await _channel.invokeMethod('openAppNotificationSettings');
    } catch (_) {
      await openAppInfoSettings();
    }
  }

  Future<void> openSettings() async {
    try {
      await _channel.invokeMethod('openAccessibilitySettings');
    } catch (_) {}
  }

  Future<List<VisibleAppWindow>> getForegroundWindows() async {
    try {
      final raw = await _channel.invokeListMethod<Map>('getForegroundWindows');
      if (raw == null) return const [];
      return raw.map(VisibleAppWindow.fromMap).toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> updateEnforcementRules({
    required Map<String, String> packageCategories,
    required Map<String, int> categorySpent,
  }) async {
    try {
      await _channel.invokeMethod('updateEnforcementRules', {
        'packageCategories': packageCategories,
        'categorySpent': categorySpent,
      });
    } catch (_) {}
  }

  /// Push full v1.3 enforcement snapshot JSON atomically to native
  /// `NativeSnapshotStore` and trigger immediate accessibility re-evaluation.
  Future<void> updateEnforcementSnapshot(String snapshotJson) async {
    try {
      await _channel.invokeMethod('updateEnforcementSnapshot', {
        'snapshotJson': snapshotJson,
      });
    } catch (_) {}
  }

  /// Push user-managed allowlist package IDs to native `NativeSnapshotStore`.
  Future<void> updateAllowlist(List<String> packages) async {
    try {
      await _channel.invokeMethod('updateAllowlist', {
        'packages': packages,
      });
    } catch (_) {}
  }

  /// Read native enforcement health telemetry (heartbeat timestamp, FGS state,
  /// Accessibility connection state, overlay permission).
  Future<NativeEnforcementHealth> getNativeHealth() async {
    try {
      final map = await _channel.invokeMapMethod<dynamic, dynamic>(
        'getNativeHealth',
      );
      if (map == null) return const NativeEnforcementHealth();
      return NativeEnforcementHealth(
        lastHeartbeatMs: (map['lastHeartbeatMs'] as num?)?.toInt() ?? 0,
        monitorRunning: map['monitorRunning'] as bool? ?? false,
        accessibilityActive: map['accessibilityActive'] as bool? ?? false,
        accessibilityEnabled: map['accessibilityEnabled'] as bool? ?? false,
        overlayGranted: map['overlayGranted'] as bool? ?? false,
        usageGranted: map['usageGranted'] as bool? ?? false,
        protectionMode: (map['protectionMode'] as String?) ?? 'full',
        isPaymentModeActive: map['isPaymentModeActive'] as bool? ?? false,
        anyOverlayShowing: map['anyOverlayShowing'] as bool? ?? false,
        overlayOwner: (map['overlayOwner'] as String?) ?? 'none',
        lastSafetyGateReason: (map['lastSafetyGateReason'] as String?) ?? '',
        snapshotResyncNeeded: map['snapshotResyncNeeded'] as bool? ?? false,
        missedEnforcementReason: map['missedEnforcementReason'] as String?,
        missedEnforcementTs: (map['missedEnforcementTs'] as num?)?.toInt() ?? 0,
      );
    } catch (_) {
      return const NativeEnforcementHealth();
    }
  }

  Future<void> markOAuthGrace() async {
    try {
      await _channel.invokeMethod('markOAuthGrace');
    } catch (_) {}
  }

  Future<Map<String, dynamic>> getOverlayDoctorReport() async {
    try {
      final raw = await _channel.invokeMapMethod<dynamic, dynamic>(
        'getOverlayDoctorReport',
      );
      if (raw == null) return const {};
      return raw.map((k, v) => MapEntry(k.toString(), v));
    } catch (_) {
      return const {};
    }
  }

  Future<Map<String, dynamic>> testOverlayNow() async {
    try {
      final raw = await _channel.invokeMapMethod<dynamic, dynamic>(
        'testOverlayNow',
      );
      if (raw == null) return const {'shown': false, 'error': 'null_response'};
      return raw.map((k, v) => MapEntry(k.toString(), v));
    } catch (e) {
      return {'shown': false, 'error': e.toString()};
    }
  }

  Future<bool> simulateOverdrawnDebug() async {
    try {
      return await _channel.invokeMethod<bool>('simulateOverdrawnDebug') ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<String?> exportDiagnosticJson() async {
    try {
      return await _channel.invokeMethod<String>('exportDiagnosticJson');
    } catch (_) {
      return null;
    }
  }

  Future<PaymentModeStatus> getPaymentModeStatus() async {
    try {
      final raw = await _channel.invokeMapMethod<dynamic, dynamic>(
        'getPaymentModeStatus',
      );
      if (raw == null) return const PaymentModeStatus();
      return PaymentModeStatus.fromMap(raw);
    } catch (_) {
      return const PaymentModeStatus();
    }
  }

  Future<PaymentModeStatus> enablePaymentMode({
    int? durationMinutes = 15,
    String source = 'app',
  }) async {
    try {
      final raw = await _channel.invokeMapMethod<dynamic, dynamic>(
        'enablePaymentMode',
        {
          'durationMinutes': ?durationMinutes,
          'source': source,
        },
      );
      if (raw == null) return const PaymentModeStatus();
      return PaymentModeStatus.fromMap(raw);
    } catch (_) {
      return const PaymentModeStatus();
    }
  }

  Future<PaymentModeStatus> disablePaymentMode({
    String source = 'app',
  }) async {
    try {
      final raw = await _channel.invokeMapMethod<dynamic, dynamic>(
        'disablePaymentMode',
        {'source': source},
      );
      if (raw == null) return const PaymentModeStatus();
      return PaymentModeStatus.fromMap(raw);
    } catch (_) {
      return const PaymentModeStatus();
    }
  }

  Future<PaymentModeStatus> setOperatingMode(
    String mode, {
    String source = 'app',
  }) async {
    try {
      final raw = await _channel.invokeMapMethod<dynamic, dynamic>(
        'setOperatingMode',
        {'mode': mode, 'source': source},
      );
      if (raw == null) return const PaymentModeStatus();
      return PaymentModeStatus.fromMap(raw);
    } catch (_) {
      return const PaymentModeStatus();
    }
  }

  Future<Map<String, dynamic>> getCompatibilityDiagnostics() async {
    try {
      final raw = await _channel.invokeMapMethod<dynamic, dynamic>(
        'getCompatibilityDiagnostics',
      );
      if (raw == null) return const {};
      return raw.map((k, v) => MapEntry(k.toString(), v));
    } catch (_) {
      return const {};
    }
  }

  Future<void> updateContentRules({
    String? keywordsJson,
    Map<String, String>? overrides,
  }) async {
    try {
      await _channel.invokeMethod('updateContentRules', {
        'keywordsJson': ?keywordsJson,
        'overrides': ?overrides,
      });
    } catch (_) {}
  }

  Future<void> setActiveContentCategory({
    required String packageId,
    String? categoryId,
  }) async {
    try {
      await _channel.invokeMethod('setActiveContentCategory', {
        'packageId': packageId,
        'categoryId': categoryId,
      });
    } catch (_) {}
  }

  Future<PauseProtectionState> getPauseState() async {
    try {
      final map = await _channel.invokeMapMethod<dynamic, dynamic>(
        'getPauseState',
      );
      if (map == null) return const PauseProtectionState();
      return PauseProtectionState(
        usedCount: (map['usedCount'] as num?)?.toInt() ?? 0,
        maxPerDay: (map['maxPerDay'] as num?)?.toInt() ?? 2,
        pausedUntilMs: (map['pausedUntilMs'] as num?)?.toInt() ?? 0,
        isPausedNow: map['isPausedNow'] as bool? ?? false,
      );
    } catch (_) {
      return const PauseProtectionState();
    }
  }

  Future<bool> pauseProtectionFor5Min({
    required String categoryId,
    int overspendMinutes = 0,
  }) async {
    try {
      return await _channel.invokeMethod<bool>('pauseProtectionFor5Min', {
            'categoryId': categoryId,
            'overspendMinutes': overspendMinutes,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<List<NudgeEvent>> consumePendingPauseEvents() async {
    try {
      final raw = await _channel.invokeListMethod<Map>(
        'consumePendingPauseEvents',
      );
      if (raw == null) return const [];
      return raw.map((m) {
        return NudgeEvent(
          id: m['id'] as String? ??
              DateTime.now().millisecondsSinceEpoch.toString(),
          trigger: m['trigger'] as String? ?? 'block_overlay_escape',
          categoryId: m['categoryId'] as String? ?? 'social',
          overspendMinutes: (m['overspendMinutes'] as num?)?.toInt() ?? 0,
          severity: m['severity'] as String? ?? 'hard',
          deliveredAt: DateTime.tryParse(m['deliveredAt'] as String? ?? '') ??
              DateTime.now(),
          userAction: m['userAction'] as String? ?? 'paused_5m',
          packageId: m['packageId'] as String?,
          durationSeconds: (m['durationSeconds'] as num?)?.toInt(),
          reasoningText: m['reasoningText'] as String?,
        );
      }).toList();
    } catch (_) {
      return const [];
    }
  }

  Future<bool> refreshOverlaySettings() async {
    try {
      return await _channel.invokeMethod<bool>('refreshOverlaySettings') ??
          false;
    } catch (_) {
      return false;
    }
  }

  Stream<ContentSignalEvent> contentSignalStream() {
    _cachedStream ??= _events.receiveBroadcastStream().where((e) {
      return e is Map && e['type'] == 'content_signal';
    }).map((e) => ContentSignalEvent.fromMap(e as Map));
    return _cachedStream!;
  }
}
