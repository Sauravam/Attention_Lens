/// Single app (or content-split) usage transaction — displayed on Statement screen.
class AppUsageEntry {
  final String id;
  final String appName;
  final String packageId;
  final String categoryId;
  final int minutesSpent;
  final bool isPositive;
  final DateTime timestamp;
  final bool isContentSplit;
  final String? splitSummary;
  final String? overrideKey;
  final String? contentType; // 'lecture' | 'tutorial' | 'shorts' | 'video' | 'website' | 'coding' | 'music' | 'podcast' | 'search' | 'news'
  final double? confidence;
  final String? domain;
  final int? sessionRowId;
  final List<AppUsageEntry> subEntries;

  const AppUsageEntry({
    required this.id,
    required this.appName,
    required this.packageId,
    required this.categoryId,
    required this.minutesSpent,
    required this.isPositive,
    required this.timestamp,
    this.isContentSplit = false,
    this.splitSummary,
    this.overrideKey,
    this.contentType,
    this.confidence,
    this.domain,
    this.sessionRowId,
    this.subEntries = const [],
  });

  bool get isLowConfidence =>
      confidence != null && confidence! < 0.70;

  factory AppUsageEntry.fromJson(Map<String, dynamic> json) => AppUsageEntry(
        id: json['id'] as String,
        appName: json['appName'] as String,
        packageId: json['packageId'] as String,
        categoryId: json['categoryId'] as String,
        minutesSpent: (json['minutesSpent'] as num).toInt(),
        isPositive: json['isPositive'] as bool? ?? false,
        timestamp: DateTime.parse(json['timestamp'] as String),
        isContentSplit: json['isContentSplit'] as bool? ?? false,
        splitSummary: json['splitSummary'] as String?,
        overrideKey: json['overrideKey'] as String?,
        contentType: json['contentType'] as String?,
        confidence: (json['confidence'] as num?)?.toDouble(),
        domain: json['domain'] as String?,
        sessionRowId: (json['sessionRowId'] as num?)?.toInt(),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'appName': appName,
        'packageId': packageId,
        'categoryId': categoryId,
        'minutesSpent': minutesSpent,
        'isPositive': isPositive,
        'timestamp': timestamp.toIso8601String(),
        'isContentSplit': isContentSplit,
        'splitSummary': ?splitSummary,
        'overrideKey': ?overrideKey,
        'contentType': ?contentType,
        'confidence': ?confidence,
        'domain': ?domain,
        'sessionRowId': ?sessionRowId,
      };
}
