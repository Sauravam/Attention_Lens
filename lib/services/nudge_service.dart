import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import '../models/nudge_event.dart';

/// Handles delivery of nudge notifications via flutter_local_notifications.
///
/// Hard nudges → high-importance channel with full-screen intent.
/// Soft nudges → default-importance channel, no interruption.
class NudgeService {
  final FlutterLocalNotificationsPlugin _notifications;

  static const _hardChannelId = 'attention_hard_nudge';
  static const _softChannelId = 'attention_soft_nudge';

  NudgeService({FlutterLocalNotificationsPlugin? plugin})
      : _notifications = plugin ?? FlutterLocalNotificationsPlugin();

  /// Initialize notification channels (call once at app start).
  Future<void> initialize() async {
    const android = AndroidInitializationSettings('@mipmap/ic_launcher');
    const settings = InitializationSettings(android: android);
    await _notifications.initialize(settings);

    // Create channels
    const hardChannel = AndroidNotificationChannel(
      _hardChannelId,
      'Budget Overdrawn',
      description: 'Critical nudges when attention budget is exceeded.',
      importance: Importance.high,
    );
    const softChannel = AndroidNotificationChannel(
      _softChannelId,
      'Approaching Limit',
      description: 'Gentle reminders when nearing your budget.',
      importance: Importance.defaultImportance,
    );

    final androidPlugin =
        _notifications.resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>();
    await androidPlugin?.createNotificationChannel(hardChannel);
    await androidPlugin?.createNotificationChannel(softChannel);
  }

  /// Deliver a nudge notification for a [NudgeEvent].
  Future<void> deliverNudge(NudgeEvent event) async {
    final isHard = event.severity == 'hard';
    final details = NotificationDetails(
      android: AndroidNotificationDetails(
        isHard ? _hardChannelId : _softChannelId,
        isHard ? 'Budget Overdrawn' : 'Approaching Limit',
        channelDescription: isHard
            ? 'You\'ve exceeded your budget for ${event.categoryId}.'
            : 'You\'re approaching your limit for ${event.categoryId}.',
        importance: isHard ? Importance.high : Importance.defaultImportance,
        priority: isHard ? Priority.high : Priority.defaultPriority,
        icon: '@mipmap/ic_launcher',
      ),
    );

    final title = isHard ? '⚠️ Budget Overdrawn' : '🔔 Approaching Limit';
    final body = isHard
        ? 'You\'ve overspent ${event.overspendMinutes}m. ${event.equivalentActivity ?? ""}'
        : 'You\'re close to your limit. Time to pivot?';

    await _notifications.show(
      event.id.hashCode,
      title,
      body,
      details,
    );
  }

  /// Cancel all pending nudge notifications.
  Future<void> cancelAll() async {
    await _notifications.cancelAll();
  }
}
