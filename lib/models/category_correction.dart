/// User correction to an AI category suggestion — for retraining feedback loop.
class CategoryCorrection {
  final String packageId;
  final String suggestedCategory;
  final String userAssignedCategory;
  final DateTime correctedAt;

  const CategoryCorrection({
    required this.packageId,
    required this.suggestedCategory,
    required this.userAssignedCategory,
    required this.correctedAt,
  });

  factory CategoryCorrection.fromJson(Map<String, dynamic> json) =>
      CategoryCorrection(
        packageId: json['packageId'] as String,
        suggestedCategory: json['suggestedCategory'] as String,
        userAssignedCategory: json['userAssignedCategory'] as String,
        correctedAt: DateTime.parse(json['correctedAt'] as String),
      );

  Map<String, dynamic> toJson() => {
        'packageId': packageId,
        'suggestedCategory': suggestedCategory,
        'userAssignedCategory': userAssignedCategory,
        'correctedAt': correctedAt.toIso8601String(),
      };
}
