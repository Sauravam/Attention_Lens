/// Linked child profile for Parental Controls.
class LinkedProfile {
  final String id;
  final String childName;
  final String? avatarUrl;
  final bool deviceLinked;
  final String status; // 'active' | 'inactive'

  const LinkedProfile({
    required this.id,
    required this.childName,
    this.avatarUrl,
    this.deviceLinked = false,
    this.status = 'active',
  });

  factory LinkedProfile.fromJson(Map<String, dynamic> json) => LinkedProfile(
        id: json['id'] as String,
        childName: json['childName'] as String,
        avatarUrl: json['avatarUrl'] as String?,
        deviceLinked: json['deviceLinked'] as bool? ?? false,
        status: json['status'] as String? ?? 'active',
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'childName': childName,
        'avatarUrl': avatarUrl,
        'deviceLinked': deviceLinked,
        'status': status,
      };

  LinkedProfile copyWith({
    String? id,
    String? childName,
    String? avatarUrl,
    bool? deviceLinked,
    String? status,
  }) =>
      LinkedProfile(
        id: id ?? this.id,
        childName: childName ?? this.childName,
        avatarUrl: avatarUrl ?? this.avatarUrl,
        deviceLinked: deviceLinked ?? this.deviceLinked,
        status: status ?? this.status,
      );
}
