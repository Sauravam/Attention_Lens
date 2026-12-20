import 'package:shared_preferences/shared_preferences.dart';
import '../models/notification_preferences.dart';
import 'budget_rules_service.dart';
import 'enforcement_snapshot_service.dart';
import 'permission_guidance.dart';
import 'protection_mode_service.dart';

enum ProtectionFeature {
  protectionEnabled,
  budgetAlerts,
  habitPrevention,
  coachEnabled,
  contentDetection,
  liveTracking,
}

extension ProtectionFeatureMeta on ProtectionFeature {
  String get storageKey => switch (this) {
        ProtectionFeature.protectionEnabled => 'protection_enabled',
        ProtectionFeature.budgetAlerts => 'budget_alerts',
        ProtectionFeature.habitPrevention => 'habit_prevention',
        ProtectionFeature.coachEnabled => 'coach_enabled',
        ProtectionFeature.contentDetection => 'content_detection',
        ProtectionFeature.liveTracking => 'live_tracking',
      };

  String get label => switch (this) {
        ProtectionFeature.protectionEnabled => 'Master Protection',
        ProtectionFeature.budgetAlerts => 'Pre-exhaustion alerts',
        ProtectionFeature.habitPrevention => 'Prevention alerts',
        ProtectionFeature.coachEnabled => 'Coach reminders',
        ProtectionFeature.contentDetection => 'Content detection',
        ProtectionFeature.liveTracking => 'Live tracking service',
      };

  static ProtectionFeature? fromStorageKey(String? key) => switch (key) {
        'protection_enabled' => ProtectionFeature.protectionEnabled,
        'budget_alerts' => ProtectionFeature.budgetAlerts,
        'habit_prevention' => ProtectionFeature.habitPrevention,
        'coach_enabled' => ProtectionFeature.coachEnabled,
        'content_detection' => ProtectionFeature.contentDetection,
        'live_tracking' => ProtectionFeature.liveTracking,
        _ => null,
      };
}

enum ProtectionStatusLevel { full, partial, off }

class ProtectionCooldownState {
  final String? targetFeatureKey;
  final int untilMs;

  const ProtectionCooldownState({
    this.targetFeatureKey,
    this.untilMs = 0,
  });

  static const kTargetKey = 'protection_cooldown_target_feature';
  static const kUntilMsKey = 'protection_cooldown_until_ms';

  ProtectionFeature? get targetFeature =>
      ProtectionFeatureMeta.fromStorageKey(targetFeatureKey);

  bool isActiveAt(int nowMs) =>
      targetFeatureKey != null &&
      targetFeatureKey!.isNotEmpty &&
      untilMs > nowMs;

  bool isExpiredPendingAt(int nowMs) =>
      targetFeatureKey != null &&
      targetFeatureKey!.isNotEmpty &&
      untilMs > 0 &&
      nowMs >= untilMs;

  Duration remainingAt(int nowMs) {
    final diff = untilMs - nowMs;
    return diff <= 0 ? Duration.zero : Duration(milliseconds: diff);
  }

  String formattedRemaining(int nowMs) {
    final rem = remainingAt(nowMs);
    final totalSecs = rem.inSeconds;
    final mins = totalSecs ~/ 60;
    final secs = totalSecs % 60;
    return '${mins.toString().padLeft(2, '0')}:${secs.toString().padLeft(2, '0')}';
  }

  static ProtectionCooldownState fromPrefs(SharedPreferences prefs) {
    return ProtectionCooldownState(
      targetFeatureKey: prefs.getString(kTargetKey),
      untilMs: prefs.getInt(kUntilMsKey) ?? 0,
    );
  }

  static Future<void> saveToPrefs(
    SharedPreferences prefs, {
    required String featureKey,
    required int untilMs,
  }) async {
    await prefs.setString(kTargetKey, featureKey);
    await prefs.setInt(kUntilMsKey, untilMs);
  }

  static Future<void> clearPrefs(SharedPreferences prefs) async {
    await prefs.remove(kTargetKey);
    await prefs.remove(kUntilMsKey);
  }
}

class ProtectionHealthSummary {
  final ProtectionStatusLevel level;
  final String headline;
  final List<String> degradedReasons;

  const ProtectionHealthSummary({
    required this.level,
    required this.headline,
    required this.degradedReasons,
  });

  static ProtectionHealthSummary evaluate({
    required PermissionProtectionState os,
    required NotificationPreferences prefs,
    ProtectionCooldownState? cooldown,
    OperatingMode mode = OperatingMode.full,
    String? missedEnforcementReason,
    int? nowMs,
  }) {
    final ts = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final reasons = <String>[];

    if (!prefs.protectionEnabled) {
      reasons.add('Master Protection is turned off.');
    }
    if (!os.usageGranted) {
      reasons.add('Usage Access permission is off.');
    }

    if (!prefs.protectionEnabled || !os.usageGranted) {
      return ProtectionHealthSummary(
        level: ProtectionStatusLevel.off,
        headline: 'Protection: Off',
        degradedReasons: reasons,
      );
    }

    if (mode == OperatingMode.paymentSafe) {
      return const ProtectionHealthSummary(
        level: ProtectionStatusLevel.partial,
        headline: 'Payment-safe Mode Active',
        degradedReasons: [
          'Overlay is off in Payment-safe mode so banking and UPI apps stay uninterrupted.',
        ],
      );
    }

    if (missedEnforcementReason != null && missedEnforcementReason.trim().isNotEmpty) {
      reasons.add(missedEnforcementReason.trim());
    }

    if (mode == OperatingMode.full) {
      if (!os.accessibilityEnabled) {
        reasons.add(
          'Accessibility Guard is off — instant app lock & YouTube/browser content detection are paused.',
        );
      } else if (prefs.contentDetectionPaused) {
        reasons.add('Content detection is paused in settings.');
      }
      if (!os.overlayGranted) {
        reasons.add(
          'Draw Over Other Apps is off — fallback protection uses Accessibility overlay or notifications.',
        );
      }
    } else {
      // Basic Mode intentionally disables Accessibility Service for banking compatibility.
      if (!os.overlayGranted) {
        reasons.add(
          'Draw Over Other Apps is off — Basic Mode needs overlay permission to cover overdrawn apps.',
        );
      }
    }

    if (!os.notificationsGranted) {
      reasons.add('Notifications are off — reminders and alerts cannot appear.');
    }
    if (!prefs.foregroundMonitorEnabled) {
      reasons.add('Live tracking service is turned off.');
    }
    if (!os.exactAlarmsGranted) {
      reasons.add('Exact Alarms not granted — scheduled coach reminders may slip.');
    }
    if (!os.batteryExempt) {
      reasons.add('Battery optimization active — OEM may suspend background service.');
    }
    if (cooldown != null && cooldown.isActiveAt(ts)) {
      final fLabel = cooldown.targetFeature?.label ?? 'Protection';
      reasons.add(
        '10m cool-down running to turn off $fLabel (${cooldown.formattedRemaining(ts)} left).',
      );
    }

    if (reasons.isEmpty) {
      return ProtectionHealthSummary(
        level: ProtectionStatusLevel.full,
        headline: mode == OperatingMode.basic
            ? 'Protection: Basic Mode Active'
            : 'Protection: Full',
        degradedReasons: const [],
      );
    }

    return ProtectionHealthSummary(
      level: ProtectionStatusLevel.partial,
      headline: mode == OperatingMode.basic
          ? 'Protection: Basic Mode (Needs Setup)'
          : 'Protection: Partial',
      degradedReasons: reasons,
    );
  }
}

class ProtectionPolicy {
  const ProtectionPolicy._();

  static const Duration cooldownDuration = Duration(minutes: 10);
  static const Duration holdConfirmDuration = Duration(seconds: 3);
  static const int maxQuickPausesPerDay = 2;
  static const String kNotifDenialCount = 'notif_denial_count';

  static bool isEnforcementFeature(ProtectionFeature feature) =>
      feature == ProtectionFeature.protectionEnabled ||
      feature == ProtectionFeature.contentDetection ||
      feature == ProtectionFeature.liveTracking;

  /// Enforces anti-bypass friction only when turning OFF core enforcement
  /// while Today's budget is committed; notification toggles or uncommitted
  /// budgets take effect immediately.
  static bool requiresCooldownToDisable({
    required ProtectionFeature feature,
    required bool turningOff,
    required bool isBudgetCommittedToday,
  }) {
    if (!turningOff) return false;
    if (!isBudgetCommittedToday) return false;
    return isEnforcementFeature(feature);
  }

  /// Returns a missing prerequisite tag (`Needs ...`) when a feature switch
  /// cannot function because its required OS permission or parent toggle is off.
  static String? dependencyBlocker(
    ProtectionFeature feature,
    PermissionProtectionState os,
    NotificationPreferences prefs,
  ) {
    switch (feature) {
      case ProtectionFeature.protectionEnabled:
        if (!os.usageGranted) return 'Needs Usage Access';
        return null;
      case ProtectionFeature.budgetAlerts:
      case ProtectionFeature.habitPrevention:
      case ProtectionFeature.coachEnabled:
        if (!os.notificationsGranted) return 'Needs Notifications';
        return null;
      case ProtectionFeature.contentDetection:
        if (!prefs.protectionEnabled) return 'Needs Master Protection';
        if (!os.accessibilityEnabled) return 'Needs Accessibility';
        return null;
      case ProtectionFeature.liveTracking:
        if (!prefs.protectionEnabled) return 'Needs Master Protection';
        if (!os.usageGranted) return 'Needs Usage Access';
        return null;
    }
  }

  static Future<({bool applied, String message, int remaining})> applyQuickPause(
    SharedPreferences prefs, {
    required Duration duration,
    DateTime? now,
  }) async {
    final current = now ?? DateTime.now();
    final today = BudgetRulesService.dateKey(current);
    final countKey = '${EnforcementSnapshotService.kPauseCountPrefix}$today';
    final used = prefs.getInt(countKey) ?? 0;
    if (used >= maxQuickPausesPerDay) {
      return (
        applied: false,
        message:
            'Daily pause limit reached ($used/$maxQuickPausesPerDay pauses used today).',
        remaining: 0,
      );
    }

    final untilMs =
        current.millisecondsSinceEpoch + duration.inMilliseconds;
    await prefs.setInt(countKey, used + 1);
    await prefs.setInt(EnforcementSnapshotService.kPauseUntilTs, untilMs);

    final label = duration.inMinutes >= 60
        ? '${duration.inHours}h pause'
        : '${duration.inMinutes}m pause';
    final nextRem = (maxQuickPausesPerDay - (used + 1)).clamp(0, maxQuickPausesPerDay);
    return (
      applied: true,
      message:
          'Active $label enabled ($nextRem/$maxQuickPausesPerDay daily pauses left).',
      remaining: nextRem,
    );
  }
}
