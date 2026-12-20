/// User notification & monitoring preferences — persisted in SharedPreferences
/// and wired to the Notifications settings screen.
class NotificationPreferences {
  final bool protectionEnabled;
  final bool masterNudgesEnabled;
  final bool budgetAlerts;
  final bool contextualNudges;
  final bool weeklySummaries;
  final bool criticalFocusOverrides;
  final bool habitPreventionEnabled;
  final bool coachEnabled;
  final bool foregroundMonitorEnabled;
  final bool contentDetectionPaused;
  final bool treatFocusMusicAsDeepWork;
  final String overlayBackgroundStyle; // 'light_dim' | 'no_dim' | 'dark'
  final bool pauseAudioOnOverlay;
  final int warningThresholdPercent;
  final bool quietHoursEnabled;
  final String? dndStartTime; // "HH:mm", e.g. "22:00"
  final String? dndEndTime;   // "HH:mm", e.g. "07:00"

  const NotificationPreferences({
    this.protectionEnabled = true,
    this.masterNudgesEnabled = true,
    this.budgetAlerts = true,
    this.contextualNudges = true,
    this.weeklySummaries = true,
    this.criticalFocusOverrides = false,
    this.habitPreventionEnabled = true,
    this.coachEnabled = true,
    this.foregroundMonitorEnabled = true,
    this.contentDetectionPaused = false,
    this.treatFocusMusicAsDeepWork = false,
    this.overlayBackgroundStyle = 'light_dim',
    this.pauseAudioOnOverlay = true,
    this.warningThresholdPercent = 80,
    this.quietHoursEnabled = false,
    this.dndStartTime = '22:00',
    this.dndEndTime = '07:00',
  });

  bool get contentDetectionEnabled => protectionEnabled && !contentDetectionPaused;

  /// Returns true if [dt] falls inside the configured quiet-hours window.
  bool isQuietTime(DateTime dt) {
    if (!quietHoursEnabled || dndStartTime == null || dndEndTime == null) {
      return false;
    }
    final startMin = _parseMinutes(dndStartTime!);
    final endMin = _parseMinutes(dndEndTime!);
    if (startMin == null || endMin == null) return false;

    final nowMin = dt.hour * 60 + dt.minute;
    if (startMin == endMin) return false;
    if (startMin < endMin) {
      return nowMin >= startMin && nowMin < endMin;
    }
    // Wraps midnight (e.g. 22:00 -> 07:00)
    return nowMin >= startMin || nowMin < endMin;
  }

  static int? _parseMinutes(String hhmm) {
    final parts = hhmm.split(':');
    if (parts.length != 2) return null;
    final h = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    if (h == null || m == null || h < 0 || h > 23 || m < 0 || m > 59) {
      return null;
    }
    return h * 60 + m;
  }

  factory NotificationPreferences.fromJson(Map<String, dynamic> json) =>
      NotificationPreferences(
        protectionEnabled: json['protectionEnabled'] as bool? ?? true,
        masterNudgesEnabled: json['masterNudgesEnabled'] as bool? ?? true,
        budgetAlerts: json['budgetAlerts'] as bool? ?? true,
        contextualNudges: json['contextualNudges'] as bool? ?? true,
        weeklySummaries: json['weeklySummaries'] as bool? ?? true,
        criticalFocusOverrides:
            json['criticalFocusOverrides'] as bool? ?? false,
        habitPreventionEnabled:
            json['habitPreventionEnabled'] as bool? ?? true,
        coachEnabled: json['coachEnabled'] as bool? ?? true,
        foregroundMonitorEnabled:
            json['foregroundMonitorEnabled'] as bool? ?? true,
        contentDetectionPaused:
            json['contentDetectionPaused'] as bool? ?? false,
        treatFocusMusicAsDeepWork:
            json['treatFocusMusicAsDeepWork'] as bool? ?? false,
        overlayBackgroundStyle:
            normalizeOverlayStyle(json['overlayBackgroundStyle'] as String?),
        pauseAudioOnOverlay:
            json['pauseAudioOnOverlay'] as bool? ?? true,
        warningThresholdPercent:
            (json['warningThresholdPercent'] as num?)?.toInt() ?? 80,
        quietHoursEnabled: json['quietHoursEnabled'] as bool? ?? false,
        dndStartTime: json['dndStartTime'] as String? ?? '22:00',
        dndEndTime: json['dndEndTime'] as String? ?? '07:00',
      );

  Map<String, dynamic> toJson() => {
        'protectionEnabled': protectionEnabled,
        'masterNudgesEnabled': masterNudgesEnabled,
        'budgetAlerts': budgetAlerts,
        'contextualNudges': contextualNudges,
        'weeklySummaries': weeklySummaries,
        'criticalFocusOverrides': criticalFocusOverrides,
        'habitPreventionEnabled': habitPreventionEnabled,
        'coachEnabled': coachEnabled,
        'foregroundMonitorEnabled': foregroundMonitorEnabled,
        'contentDetectionPaused': contentDetectionPaused,
        'treatFocusMusicAsDeepWork': treatFocusMusicAsDeepWork,
        'overlayBackgroundStyle': overlayBackgroundStyle,
        'pauseAudioOnOverlay': pauseAudioOnOverlay,
        'warningThresholdPercent': warningThresholdPercent,
        'quietHoursEnabled': quietHoursEnabled,
        'dndStartTime': dndStartTime,
        'dndEndTime': dndEndTime,
      };

  NotificationPreferences copyWith({
    bool? protectionEnabled,
    bool? masterNudgesEnabled,
    bool? budgetAlerts,
    bool? contextualNudges,
    bool? weeklySummaries,
    bool? criticalFocusOverrides,
    bool? habitPreventionEnabled,
    bool? coachEnabled,
    bool? foregroundMonitorEnabled,
    bool? contentDetectionPaused,
    bool? treatFocusMusicAsDeepWork,
    String? overlayBackgroundStyle,
    bool? pauseAudioOnOverlay,
    int? warningThresholdPercent,
    bool? quietHoursEnabled,
    String? dndStartTime,
    String? dndEndTime,
  }) =>
      NotificationPreferences(
        protectionEnabled: protectionEnabled ?? this.protectionEnabled,
        masterNudgesEnabled: masterNudgesEnabled ?? this.masterNudgesEnabled,
        budgetAlerts: budgetAlerts ?? this.budgetAlerts,
        contextualNudges: contextualNudges ?? this.contextualNudges,
        weeklySummaries: weeklySummaries ?? this.weeklySummaries,
        criticalFocusOverrides:
            criticalFocusOverrides ?? this.criticalFocusOverrides,
        habitPreventionEnabled:
            habitPreventionEnabled ?? this.habitPreventionEnabled,
        coachEnabled: coachEnabled ?? this.coachEnabled,
        foregroundMonitorEnabled:
            foregroundMonitorEnabled ?? this.foregroundMonitorEnabled,
        contentDetectionPaused:
            contentDetectionPaused ?? this.contentDetectionPaused,
        treatFocusMusicAsDeepWork:
            treatFocusMusicAsDeepWork ?? this.treatFocusMusicAsDeepWork,
        overlayBackgroundStyle: overlayBackgroundStyle != null
            ? normalizeOverlayStyle(overlayBackgroundStyle)
            : this.overlayBackgroundStyle,
        pauseAudioOnOverlay: pauseAudioOnOverlay ?? this.pauseAudioOnOverlay,
        warningThresholdPercent:
            warningThresholdPercent ?? this.warningThresholdPercent,
        quietHoursEnabled: quietHoursEnabled ?? this.quietHoursEnabled,
        dndStartTime: dndStartTime ?? this.dndStartTime,
        dndEndTime: dndEndTime ?? this.dndEndTime,
      );

  static String normalizeOverlayStyle(String? raw) {
    switch (raw?.trim()) {
      case 'no_dim':
        return 'no_dim';
      case 'dark':
        return 'dark';
      default:
        return 'light_dim';
    }
  }
}
