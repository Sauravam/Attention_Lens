/// Single app usage transaction — displayed on Statement screen.
class AppUsageEntry {
  final String id;
  final String appName;
  final String packageId;
  final String categoryId;
  final int minutesSpent;
  final bool isPositive;
  final DateTime timestamp;

  const AppUsageEntry({
    required this.id,
    required this.appName,
    required this.packageId,
    required this.categoryId,
    required this.minutesSpent,
    required this.isPositive,
    required this.timestamp,
  });

  factory AppUsageEntry.fromJson(Map<String, dynamic> json) => AppUsageEntry(
        id: json['id'] as String,
        appName: json['appName'] as String,
        packageId: json['packageId'] as String,
        categoryId: json['categoryId'] as String,
        minutesSpent: (json['minutesSpent'] as num).toInt(),
        isPositive: json['isPositive'] as bool? ?? false,
        timestamp: DateTime.parse(json['timestamp'] as String),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'appName': appName,
        'packageId': packageId,
        'categoryId': categoryId,
        'minutesSpent': minutesSpent,
        'isPositive': isPositive,
        'timestamp': timestamp.toIso8601String(),
      };
}
