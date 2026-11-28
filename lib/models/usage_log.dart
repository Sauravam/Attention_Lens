/// Raw usage event from Android UsageStatsManager.
class UsageLog {
  final String id;
  final String packageId;
  final DateTime startTime;
  final DateTime endTime;
  final int durationMinutes;
  /// The real last-used timestamp for this package (from stat.lastTimeUsed).
  /// Used to show accurate "2:34 PM" times on the Statement screen.
  final DateTime? lastTimeUsed;

  const UsageLog({
    required this.id,
    required this.packageId,
    required this.startTime,
    required this.endTime,
    required this.durationMinutes,
    this.lastTimeUsed,
  });

  factory UsageLog.fromJson(Map<String, dynamic> json) => UsageLog(
        id: json['id'] as String,
        packageId: json['packageId'] as String,
        startTime: DateTime.parse(json['startTime'] as String),
        endTime: DateTime.parse(json['endTime'] as String),
        durationMinutes: (json['durationMinutes'] as num).toInt(),
        lastTimeUsed: json['lastTimeUsed'] != null
            ? DateTime.fromMillisecondsSinceEpoch(
                (json['lastTimeUsed'] as num).toInt())
            : null,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'packageId': packageId,
        'startTime': startTime.toIso8601String(),
        'endTime': endTime.toIso8601String(),
        'durationMinutes': durationMinutes,
        if (lastTimeUsed != null)
          'lastTimeUsed': lastTimeUsed!.millisecondsSinceEpoch,
      };
}
