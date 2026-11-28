/// Computed burn rate — not persisted, recalculated on each usage refresh.
class BurnRate {
  final double minutesPerHour;
  final DateTime computedAt;

  const BurnRate({
    required this.minutesPerHour,
    required this.computedAt,
  });

  factory BurnRate.fromJson(Map<String, dynamic> json) => BurnRate(
        minutesPerHour: (json['minutesPerHour'] as num).toDouble(),
        computedAt: DateTime.parse(json['computedAt'] as String),
      );

  Map<String, dynamic> toJson() => {
        'minutesPerHour': minutesPerHour,
        'computedAt': computedAt.toIso8601String(),
      };
}
