/// Nudge event — logged when a soft or hard nudge or native overdrawn
/// enforcement overlay is delivered to the user.
class NudgeEvent {
  final String id;
  final String trigger;
  final String categoryId;
  final int overspendMinutes;
  final String severity; // 'hard' | 'soft'
  final String? equivalentActivity;
  final DateTime deliveredAt;
  final String? userAction; // 'dismissed' | 'pivoted' | 'closed' | 'went_home' | 'started_focus' | 'paused_5m' | 'left_app'
  final String? riskLevel;
  final String? reasoningText;
  final String? suggestionId;
  final String? packageId;
  final int? durationSeconds;

  const NudgeEvent({
    required this.id,
    required this.trigger,
    required this.categoryId,
    required this.overspendMinutes,
    required this.severity,
    this.equivalentActivity,
    required this.deliveredAt,
    this.userAction,
    this.riskLevel,
    this.reasoningText,
    this.suggestionId,
    this.packageId,
    this.durationSeconds,
  });

  factory NudgeEvent.fromJson(Map<String, dynamic> json) => NudgeEvent(
        id: json['id'] as String,
        trigger: json['trigger'] as String,
        categoryId: json['categoryId'] as String,
        overspendMinutes: (json['overspendMinutes'] as num).toInt(),
        severity: json['severity'] as String,
        equivalentActivity: json['equivalentActivity'] as String?,
        deliveredAt: DateTime.parse(json['deliveredAt'] as String),
        userAction: json['userAction'] as String?,
        riskLevel: json['riskLevel'] as String?,
        reasoningText: json['reasoningText'] as String?,
        suggestionId: json['suggestionId'] as String?,
        packageId: json['packageId'] as String?,
        durationSeconds: (json['durationSeconds'] as num?)?.toInt(),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'trigger': trigger,
        'categoryId': categoryId,
        'overspendMinutes': overspendMinutes,
        'severity': severity,
        'equivalentActivity': equivalentActivity,
        'deliveredAt': deliveredAt.toIso8601String(),
        'userAction': userAction,
        if (riskLevel != null) 'riskLevel': riskLevel,
        if (reasoningText != null) 'reasoningText': reasoningText,
        if (suggestionId != null) 'suggestionId': suggestionId,
        if (packageId != null) 'packageId': packageId,
        if (durationSeconds != null) 'durationSeconds': durationSeconds,
      };

  NudgeEvent copyWith({
    String? userAction,
    String? riskLevel,
    String? reasoningText,
    String? suggestionId,
    String? packageId,
    int? durationSeconds,
  }) =>
      NudgeEvent(
        id: id,
        trigger: trigger,
        categoryId: categoryId,
        overspendMinutes: overspendMinutes,
        severity: severity,
        equivalentActivity: equivalentActivity,
        deliveredAt: deliveredAt,
        userAction: userAction ?? this.userAction,
        riskLevel: riskLevel ?? this.riskLevel,
        reasoningText: reasoningText ?? this.reasoningText,
        suggestionId: suggestionId ?? this.suggestionId,
        packageId: packageId ?? this.packageId,
        durationSeconds: durationSeconds ?? this.durationSeconds,
      );
}
