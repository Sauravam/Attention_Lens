/// Core user identity — stored in Firestore `/users/{uid}`.
class UserProfile {
  final String uid;
  final String name;
  final String email;
  final String? avatarUrl;
  final int level;
  final String subscriptionTier;

  const UserProfile({
    required this.uid,
    required this.name,
    required this.email,
    this.avatarUrl,
    this.level = 1,
    this.subscriptionTier = 'free',
  });

  factory UserProfile.fromJson(Map<String, dynamic> json) => UserProfile(
        uid: json['uid'] as String,
        name: json['name'] as String,
        email: json['email'] as String,
        avatarUrl: json['avatarUrl'] as String?,
        level: (json['level'] as num?)?.toInt() ?? 1,
        subscriptionTier: json['subscriptionTier'] as String? ?? 'free',
      );

  Map<String, dynamic> toJson() => {
        'uid': uid,
        'name': name,
        'email': email,
        'avatarUrl': avatarUrl,
        'level': level,
        'subscriptionTier': subscriptionTier,
      };

  UserProfile copyWith({
    String? uid,
    String? name,
    String? email,
    String? avatarUrl,
    int? level,
    String? subscriptionTier,
  }) =>
      UserProfile(
        uid: uid ?? this.uid,
        name: name ?? this.name,
        email: email ?? this.email,
        avatarUrl: avatarUrl ?? this.avatarUrl,
        level: level ?? this.level,
        subscriptionTier: subscriptionTier ?? this.subscriptionTier,
      );
}
