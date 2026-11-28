/// Daily attention budget — stored in Firestore `/users/{uid}/budgets/{date}`.
class UserBudget {
  final String id;
  final String userId;
  final int dailyTotalMinutes;
  final DateTime effectiveDate;
  final bool isWeekendMode;

  const UserBudget({
    required this.id,
    required this.userId,
    required this.dailyTotalMinutes,
    required this.effectiveDate,
    this.isWeekendMode = false,
  });

  factory UserBudget.fromJson(Map<String, dynamic> json) => UserBudget(
        id: json['id'] as String,
        userId: json['userId'] as String,
        dailyTotalMinutes: (json['dailyTotalMinutes'] as num).toInt(),
        effectiveDate: DateTime.parse(json['effectiveDate'] as String),
        isWeekendMode: json['isWeekendMode'] as bool? ?? false,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'userId': userId,
        'dailyTotalMinutes': dailyTotalMinutes,
        'effectiveDate': effectiveDate.toIso8601String(),
        'isWeekendMode': isWeekendMode,
      };

  UserBudget copyWith({
    String? id,
    String? userId,
    int? dailyTotalMinutes,
    DateTime? effectiveDate,
    bool? isWeekendMode,
  }) =>
      UserBudget(
        id: id ?? this.id,
        userId: userId ?? this.userId,
        dailyTotalMinutes: dailyTotalMinutes ?? this.dailyTotalMinutes,
        effectiveDate: effectiveDate ?? this.effectiveDate,
        isWeekendMode: isWeekendMode ?? this.isWeekendMode,
      );
}
