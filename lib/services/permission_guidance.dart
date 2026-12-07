import 'dart:async';

/// Supported OEM vendor profiles for concise background & accessibility hints.
enum OemVendor {
  samsung,
  xiaomiHyperOs,
  oppoRealme,
  vivoIqoo,
  oneplus,
  googlePixel,
  generic,
}

class OemPermissionGuidance {
  final OemVendor vendor;
  final String vendorName;
  final String accessibilityHint;
  final String backgroundBatteryHint;

  const OemPermissionGuidance({
    required this.vendor,
    required this.vendorName,
    required this.accessibilityHint,
    required this.backgroundBatteryHint,
  });
}

/// Pure-Dart OEM detection and permission protection state helpers.
class PermissionGuidanceCatalog {
  static OemVendor detectOemVendor(String? manufacturer, String? brand) {
    final norm = '${manufacturer ?? ''} ${brand ?? ''}'.trim().toLowerCase();
    if (norm.contains('samsung')) return OemVendor.samsung;
    if (norm.contains('xiaomi') ||
        norm.contains('redmi') ||
        norm.contains('poco')) {
      return OemVendor.xiaomiHyperOs;
    }
    if (norm.contains('oppo') || norm.contains('realme')) {
      return OemVendor.oppoRealme;
    }
    if (norm.contains('vivo') || norm.contains('iqoo')) {
      return OemVendor.vivoIqoo;
    }
    if (norm.contains('oneplus')) return OemVendor.oneplus;
    if (norm.contains('google') || norm.contains('pixel')) {
      return OemVendor.googlePixel;
    }
    return OemVendor.generic;
  }

  static OemPermissionGuidance forVendor(OemVendor vendor) {
    switch (vendor) {
      case OemVendor.samsung:
        return const OemPermissionGuidance(
          vendor: OemVendor.samsung,
          vendorName: 'Samsung (One UI)',
          accessibilityHint:
              'Settings > Accessibility > Installed apps > Attention Lens > ON.\n'
              'If toggle is dimmed, open App Info > More (⋮) > Allow restricted settings.',
          backgroundBatteryHint:
              'App Info > Battery > Unrestricted, and add Attention Lens to\n'
              'Battery > Background usage limits > Never auto-sleeping apps.',
        );
      case OemVendor.xiaomiHyperOs:
        return const OemPermissionGuidance(
          vendor: OemVendor.xiaomiHyperOs,
          vendorName: 'Xiaomi / Redmi / POCO (HyperOS / MIUI)',
          accessibilityHint:
              'Settings > Additional settings > Accessibility > Downloaded apps > Attention Lens.\n'
              'On Android 13+, unlock Restricted Settings from App Info (⋮) first.',
          backgroundBatteryHint:
              'App Info > Autostart > ON, and Battery saver > No restrictions.\n'
              'Enable "Display pop-up windows while running in background" if listed.',
        );
      case OemVendor.oppoRealme:
        return const OemPermissionGuidance(
          vendor: OemVendor.oppoRealme,
          vendorName: 'OPPO / realme (ColorOS / realme UI)',
          accessibilityHint:
              'Settings > System settings > Accessibility > Downloaded apps > Attention Lens.\n'
              'If greyed out, open App Info > ⋮ > Allow restricted settings first.',
          backgroundBatteryHint:
              'App Info > Battery usage > Allow background activity & Allow auto-launch.',
        );
      case OemVendor.vivoIqoo:
        return const OemPermissionGuidance(
          vendor: OemVendor.vivoIqoo,
          vendorName: 'vivo / iQOO (Funtouch OS / OriginOS)',
          accessibilityHint:
              'Settings > Shortcuts & accessibility > Accessible > Downloaded apps > Attention Lens.\n'
              'Unlock Restricted Settings in App Info > ⋮ menu if toggle is locked.',
          backgroundBatteryHint:
              'App Info > Battery > High background power usage (Unrestricted)\n'
              'and enable Auto-start in iManager > App permissions.',
        );
      case OemVendor.oneplus:
        return const OemPermissionGuidance(
          vendor: OemVendor.oneplus,
          vendorName: 'OnePlus (OxygenOS)',
          accessibilityHint:
              'Settings > System settings > Accessibility > Downloaded apps > Attention Lens.\n'
              'Open App Info > ⋮ > Allow restricted settings if the toggle is disabled.',
          backgroundBatteryHint:
              'App Info > Battery usage > Allow foreground & background activity,\n'
              'plus Allow auto-launch so protection stays active.',
        );
      case OemVendor.googlePixel:
        return const OemPermissionGuidance(
          vendor: OemVendor.googlePixel,
          vendorName: 'Google Pixel (Android)',
          accessibilityHint:
              'Settings > Accessibility > Attention Lens > Use Attention Lens.\n'
              'Sideloaded installs require App Info > ⋮ > Allow restricted settings first.',
          backgroundBatteryHint:
              'App Info > App battery usage > Allow background usage > Unrestricted.',
        );
      case OemVendor.generic:
        return const OemPermissionGuidance(
          vendor: OemVendor.generic,
          vendorName: 'Android',
          accessibilityHint:
              'Settings > Accessibility > Attention Lens > Turn On.\n'
              'If dimmed on Android 13+, tap App Info > ⋮ > Allow restricted settings.',
          backgroundBatteryHint:
              'App Info > Battery > Unrestricted so protection continues reliably.',
        );
    }
  }
}

/// Consolidated state across all 6 Attention Lens protections.
class PermissionProtectionState {
  final bool usageGranted;
  final bool notificationsGranted;
  final bool accessibilityEnabled;
  final bool overlayGranted;
  final bool exactAlarmsGranted;
  final bool batteryExempt;
  final bool restrictedSettingsLikely;
  final OemVendor oemVendor;
  final int sdkInt;
  final bool isLoading;
  final int notificationDenialCount;
  final String? cooldownTargetFeature;
  final int cooldownUntilMs;

  const PermissionProtectionState({
    this.usageGranted = false,
    this.notificationsGranted = false,
    this.accessibilityEnabled = false,
    this.overlayGranted = false,
    this.exactAlarmsGranted = false,
    this.batteryExempt = false,
    this.restrictedSettingsLikely = false,
    this.oemVendor = OemVendor.generic,
    this.sdkInt = 33,
    this.isLoading = true,
    this.notificationDenialCount = 0,
    this.cooldownTargetFeature,
    this.cooldownUntilMs = 0,
  });

  bool hasActiveCooldownAt(int nowMs) =>
      cooldownTargetFeature != null &&
      cooldownTargetFeature!.isNotEmpty &&
      cooldownUntilMs > nowMs;

  bool get isRequiredGranted => usageGranted && notificationsGranted;

  bool get isFullProtectionActive =>
      usageGranted &&
      notificationsGranted &&
      accessibilityEnabled &&
      overlayGranted;

  int get grantedCount => [
        usageGranted,
        notificationsGranted,
        accessibilityEnabled,
        overlayGranted,
        exactAlarmsGranted,
        batteryExempt,
      ].where((g) => g).length;

  /// Human-readable active / degraded mode description without hiding gaps.
  String get degradationSummary {
    if (!usageGranted) {
      return 'Usage Access is off — Attention Lens cannot track app time until enabled.';
    }
    if (accessibilityEnabled && overlayGranted) {
      return 'Full Protection active: real-time app blocking and YouTube/browser content detection are running.';
    }
    if (!accessibilityEnabled && overlayGranted) {
      return 'Overlay-only mode: overdrawn apps are still blocked, but YouTube/browser content detection and instant window events are paused until Accessibility Guard is turned on.';
    }
    if (accessibilityEnabled && !overlayGranted) {
      return 'Accessibility active (grant Draw Over Other Apps for full-screen lock overlays over any app).';
    }
    return 'Notification-fallback mode: neither Accessibility Guard nor Draw Over Other Apps is active, so overdrawn warnings appear as high-priority notifications instead of blocking screens.';
  }

  PermissionProtectionState copyWith({
    bool? usageGranted,
    bool? notificationsGranted,
    bool? accessibilityEnabled,
    bool? overlayGranted,
    bool? exactAlarmsGranted,
    bool? batteryExempt,
    bool? restrictedSettingsLikely,
    OemVendor? oemVendor,
    int? sdkInt,
    bool? isLoading,
    int? notificationDenialCount,
    String? cooldownTargetFeature,
    bool clearCooldownTarget = false,
    int? cooldownUntilMs,
  }) {
    return PermissionProtectionState(
      usageGranted: usageGranted ?? this.usageGranted,
      notificationsGranted: notificationsGranted ?? this.notificationsGranted,
      accessibilityEnabled: accessibilityEnabled ?? this.accessibilityEnabled,
      overlayGranted: overlayGranted ?? this.overlayGranted,
      exactAlarmsGranted: exactAlarmsGranted ?? this.exactAlarmsGranted,
      batteryExempt: batteryExempt ?? this.batteryExempt,
      restrictedSettingsLikely:
          restrictedSettingsLikely ?? this.restrictedSettingsLikely,
      oemVendor: oemVendor ?? this.oemVendor,
      sdkInt: sdkInt ?? this.sdkInt,
      isLoading: isLoading ?? this.isLoading,
      notificationDenialCount:
          notificationDenialCount ?? this.notificationDenialCount,
      cooldownTargetFeature: clearCooldownTarget
          ? null
          : (cooldownTargetFeature ?? this.cooldownTargetFeature),
      cooldownUntilMs:
          clearCooldownTarget ? 0 : (cooldownUntilMs ?? this.cooldownUntilMs),
    );
  }
}

/// Coalesces rapid `AppLifecycleState.resumed` transitions into a single
/// asynchronous refresh (180ms default) with zero periodic polling.
class DebouncedAction {
  final Duration delay;
  Timer? _timer;

  DebouncedAction({this.delay = const Duration(milliseconds: 180)});

  bool get isPending => _timer?.isActive ?? false;

  void schedule(void Function() action) {
    _timer?.cancel();
    _timer = Timer(delay, action);
  }

  void cancel() {
    _timer?.cancel();
    _timer = null;
  }
}
