/// Attention budget category (Deep Work, Social, Learning, etc.).
class Category {
  final String id;
  final String name;
  final int colorValue;
  final String iconName;
  final int allocatedMinutes;
  final int spentMinutes;
  final int? weekendModeOverrideMinutes;

  const Category({
    required this.id,
    required this.name,
    required this.colorValue,
    required this.iconName,
    required this.allocatedMinutes,
    this.spentMinutes = 0,
    this.weekendModeOverrideMinutes,
  });

  factory Category.fromJson(Map<String, dynamic> json) => Category(
        id: json['id'] as String,
        name: json['name'] as String,
        colorValue: (json['colorValue'] as num).toInt(),
        iconName: json['iconName'] as String,
        allocatedMinutes: (json['allocatedMinutes'] as num).toInt(),
        spentMinutes: (json['spentMinutes'] as num?)?.toInt() ?? 0,
        weekendModeOverrideMinutes:
            (json['weekendModeOverrideMinutes'] as num?)?.toInt(),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'colorValue': colorValue,
        'iconName': iconName,
        'allocatedMinutes': allocatedMinutes,
        'spentMinutes': spentMinutes,
        'weekendModeOverrideMinutes': weekendModeOverrideMinutes,
      };

  Category copyWith({
    String? id,
    String? name,
    int? colorValue,
    String? iconName,
    int? allocatedMinutes,
    int? spentMinutes,
    int? weekendModeOverrideMinutes,
  }) =>
      Category(
        id: id ?? this.id,
        name: name ?? this.name,
        colorValue: colorValue ?? this.colorValue,
        iconName: iconName ?? this.iconName,
        allocatedMinutes: allocatedMinutes ?? this.allocatedMinutes,
        spentMinutes: spentMinutes ?? this.spentMinutes,
        weekendModeOverrideMinutes:
            weekendModeOverrideMinutes ?? this.weekendModeOverrideMinutes,
      );

  /// Remaining minutes in this wallet
  int get remainingMinutes => allocatedMinutes - spentMinutes;

  /// Usage percentage (0.0 to 1.0)
  double get usagePct =>
      allocatedMinutes > 0 ? (spentMinutes / allocatedMinutes).clamp(0.0, 1.0) : 0.0;
}
