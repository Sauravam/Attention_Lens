/// User notification preferences — maps to the Notifications settings screen.
class NotificationPreferences {
  final bool budgetAlerts;
  final bool contextualNudges;
  final bool weeklySummaries;
  final bool criticalFocusOverrides;
  final String? dndStartTime;
  final String? dndEndTime;

  const NotificationPreferences({
    this.budgetAlerts = true,
    this.contextualNudges = true,
    this.weeklySummaries = true,
    this.criticalFocusOverrides = false,
    this.dndStartTime,
    this.dndEndTime,
  });

  factory NotificationPreferences.fromJson(Map<String, dynamic> json) =>
      NotificationPreferences(
        budgetAlerts: json['budgetAlerts'] as bool? ?? true,
        contextualNudges: json['contextualNudges'] as bool? ?? true,
        weeklySummaries: json['weeklySummaries'] as bool? ?? true,
        criticalFocusOverrides: json['criticalFocusOverrides'] as bool? ?? false,
        dndStartTime: json['dndStartTime'] as String?,
        dndEndTime: json['dndEndTime'] as String?,
      );

  Map<String, dynamic> toJson() => {
        'budgetAlerts': budgetAlerts,
        'contextualNudges': contextualNudges,
        'weeklySummaries': weeklySummaries,
        'criticalFocusOverrides': criticalFocusOverrides,
        'dndStartTime': dndStartTime,
        'dndEndTime': dndEndTime,
      };

  NotificationPreferences copyWith({
    bool? budgetAlerts,
    bool? contextualNudges,
    bool? weeklySummaries,
    bool? criticalFocusOverrides,
    String? dndStartTime,
    String? dndEndTime,
  }) =>
      NotificationPreferences(
        budgetAlerts: budgetAlerts ?? this.budgetAlerts,
        contextualNudges: contextualNudges ?? this.contextualNudges,
        weeklySummaries: weeklySummaries ?? this.weeklySummaries,
        criticalFocusOverrides:
            criticalFocusOverrides ?? this.criticalFocusOverrides,
        dndStartTime: dndStartTime ?? this.dndStartTime,
        dndEndTime: dndEndTime ?? this.dndEndTime,
      );
}
