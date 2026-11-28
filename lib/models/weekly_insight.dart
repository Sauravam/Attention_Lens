/// Weekly insight per category — computed from usage log aggregations.
class WeeklyInsight {
  final String categoryId;
  final double percentage;
  final int durationMinutes;
  final double weekOverWeekGrowthPercent;
  final DateTime weekStartDate;

  const WeeklyInsight({
    required this.categoryId,
    required this.percentage,
    required this.durationMinutes,
    required this.weekOverWeekGrowthPercent,
    required this.weekStartDate,
  });

  factory WeeklyInsight.fromJson(Map<String, dynamic> json) => WeeklyInsight(
        categoryId: json['categoryId'] as String,
        percentage: (json['percentage'] as num).toDouble(),
        durationMinutes: (json['durationMinutes'] as num).toInt(),
        weekOverWeekGrowthPercent:
            (json['weekOverWeekGrowthPercent'] as num).toDouble(),
        weekStartDate: DateTime.parse(json['weekStartDate'] as String),
      );

  Map<String, dynamic> toJson() => {
        'categoryId': categoryId,
        'percentage': percentage,
        'durationMinutes': durationMinutes,
        'weekOverWeekGrowthPercent': weekOverWeekGrowthPercent,
        'weekStartDate': weekStartDate.toIso8601String(),
      };
}
