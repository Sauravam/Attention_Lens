/// On-device risk prediction output — produced by [RiskPredictionService].
///
/// [riskLevel]        — 'low' | 'medium' | 'high'
/// [reasoning]        — personalised human-readable explanation based on
///                      the user's own 30-day history
/// [suggestion]       — short actionable tip tailored to the category
/// [projectedMinutes] — EMA-projected end-of-day total for the category
/// [baselineMinutes]  — EMA baseline (user's typical usage on this weekday)
/// [drivingFactor]    — debug string: baseline / projected / burn rate
class RiskPrediction {
  final String id;
  final String categoryId;
  final String timeWindow;
  final String riskLevel;
  final String reasoning;
  final String drivingFactor;
  final DateTime generatedAt;

  /// Short actionable tip shown below the reasoning card.
  final String? suggestion;

  /// Identifier of the [SuggestionTemplate] selected by [SuggestionEngine].
  final String? suggestionId;

  /// Projected end-of-day minutes for this category.
  final int? projectedMinutes;

  /// EMA baseline (what's normal for this category on this weekday).
  final int? baselineMinutes;

  const RiskPrediction({
    required this.id,
    required this.categoryId,
    required this.timeWindow,
    required this.riskLevel,
    required this.reasoning,
    required this.drivingFactor,
    required this.generatedAt,
    this.suggestion,
    this.suggestionId,
    this.projectedMinutes,
    this.baselineMinutes,
  });

  factory RiskPrediction.fromJson(Map<String, dynamic> json) => RiskPrediction(
        id: json['id'] as String,
        categoryId: json['categoryId'] as String,
        timeWindow: json['timeWindow'] as String,
        riskLevel: json['riskLevel'] as String,
        reasoning: json['reasoning'] as String,
        drivingFactor: json['drivingFactor'] as String,
        generatedAt: DateTime.parse(json['generatedAt'] as String),
        suggestion: json['suggestion'] as String?,
        suggestionId: json['suggestionId'] as String?,
        projectedMinutes: json['projectedMinutes'] as int?,
        baselineMinutes: json['baselineMinutes'] as int?,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'categoryId': categoryId,
        'timeWindow': timeWindow,
        'riskLevel': riskLevel,
        'reasoning': reasoning,
        'drivingFactor': drivingFactor,
        'generatedAt': generatedAt.toIso8601String(),
        if (suggestion != null) 'suggestion': suggestion,
        if (suggestionId != null) 'suggestionId': suggestionId,
        if (projectedMinutes != null) 'projectedMinutes': projectedMinutes,
        if (baselineMinutes != null) 'baselineMinutes': baselineMinutes,
      };
}
