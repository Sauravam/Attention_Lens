/// AI Model 2 output — auto-categorization suggestion for uncategorized apps.
class CategorySuggestion {
  final String appName;
  final String packageId;
  final String suggestedCategory;
  final double confidenceScore;
  final String source; // 'clustering' | 'heuristic'
  final DateTime generatedAt;

  const CategorySuggestion({
    required this.appName,
    required this.packageId,
    required this.suggestedCategory,
    required this.confidenceScore,
    required this.source,
    required this.generatedAt,
  });

  factory CategorySuggestion.fromJson(Map<String, dynamic> json) =>
      CategorySuggestion(
        appName: json['appName'] as String,
        packageId: json['packageId'] as String,
        suggestedCategory: json['suggestedCategory'] as String,
        confidenceScore: (json['confidenceScore'] as num).toDouble(),
        source: json['source'] as String,
        generatedAt: DateTime.parse(json['generatedAt'] as String),
      );

  Map<String, dynamic> toJson() => {
        'appName': appName,
        'packageId': packageId,
        'suggestedCategory': suggestedCategory,
        'confidenceScore': confidenceScore,
        'source': source,
        'generatedAt': generatedAt.toIso8601String(),
      };
}
