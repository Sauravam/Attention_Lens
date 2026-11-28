/// Nudge event — logged when a soft or hard nudge is delivered to the user.
class NudgeEvent {
  final String id;
  final String trigger;
  final String categoryId;
  final int overspendMinutes;
  final String severity; // 'hard' | 'soft'
  final String? equivalentActivity;
  final DateTime deliveredAt;
  final String? userAction; // 'dismissed' | 'pivoted' | 'closed'

  const NudgeEvent({
    required this.id,
    required this.trigger,
    required this.categoryId,
    required this.overspendMinutes,
    required this.severity,
    this.equivalentActivity,
    required this.deliveredAt,
    this.userAction,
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
      };

  NudgeEvent copyWith({String? userAction}) => NudgeEvent(
        id: id,
        trigger: trigger,
        categoryId: categoryId,
        overspendMinutes: overspendMinutes,
        severity: severity,
        equivalentActivity: equivalentActivity,
        deliveredAt: deliveredAt,
        userAction: userAction ?? this.userAction,
      );
}
