/// Lockdown window — parent-set time range when the child's device is restricted.
class LockdownWindow {
  final String id;
  final String linkedProfileId;
  final String startTime; // HH:mm format
  final String endTime;   // HH:mm format
  final bool enabled;

  const LockdownWindow({
    required this.id,
    required this.linkedProfileId,
    required this.startTime,
    required this.endTime,
    this.enabled = true,
  });

  factory LockdownWindow.fromJson(Map<String, dynamic> json) => LockdownWindow(
        id: json['id'] as String,
        linkedProfileId: json['linkedProfileId'] as String,
        startTime: json['startTime'] as String,
        endTime: json['endTime'] as String,
        enabled: json['enabled'] as bool? ?? true,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'linkedProfileId': linkedProfileId,
        'startTime': startTime,
        'endTime': endTime,
        'enabled': enabled,
      };

  LockdownWindow copyWith({bool? enabled}) => LockdownWindow(
        id: id,
        linkedProfileId: linkedProfileId,
        startTime: startTime,
        endTime: endTime,
        enabled: enabled ?? this.enabled,
      );
}
