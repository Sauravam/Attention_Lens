/// Time extension request from a managed (child) profile.
class TimeExtensionRequest {
  final String id;
  final String requesterId;
  final String categoryId;
  final int minutesRequested;
  final String status; // 'pending' | 'approved' | 'denied'
  final DateTime requestedAt;
  final DateTime? resolvedAt;

  const TimeExtensionRequest({
    required this.id,
    required this.requesterId,
    required this.categoryId,
    required this.minutesRequested,
    this.status = 'pending',
    required this.requestedAt,
    this.resolvedAt,
  });

  factory TimeExtensionRequest.fromJson(Map<String, dynamic> json) =>
      TimeExtensionRequest(
        id: json['id'] as String,
        requesterId: json['requesterId'] as String,
        categoryId: json['categoryId'] as String,
        minutesRequested: (json['minutesRequested'] as num).toInt(),
        status: json['status'] as String? ?? 'pending',
        requestedAt: DateTime.parse(json['requestedAt'] as String),
        resolvedAt: json['resolvedAt'] != null
            ? DateTime.parse(json['resolvedAt'] as String)
            : null,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'requesterId': requesterId,
        'categoryId': categoryId,
        'minutesRequested': minutesRequested,
        'status': status,
        'requestedAt': requestedAt.toIso8601String(),
        'resolvedAt': resolvedAt?.toIso8601String(),
      };

  TimeExtensionRequest copyWith({String? status, DateTime? resolvedAt}) =>
      TimeExtensionRequest(
        id: id,
        requesterId: requesterId,
        categoryId: categoryId,
        minutesRequested: minutesRequested,
        status: status ?? this.status,
        requestedAt: requestedAt,
        resolvedAt: resolvedAt ?? this.resolvedAt,
      );
}
