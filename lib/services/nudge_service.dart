import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/notification_preferences.dart';
import '../models/nudge_event.dart';
import 'protection_mode_service.dart';

/// Handles delivery of nudge notifications via flutter_local_notifications.
///
/// Honors [NotificationPreferences] (master toggle, budgetAlerts, quiet hours).
class NudgeService {
  final FlutterLocalNotificationsPlugin _notifications;

  static const _hardChannelId = 'attention_hard_nudge';
  static const _softChannelId = 'attention_soft_nudge';
  static const _timerChannelId = 'nudge_channel';

  NudgeService({FlutterLocalNotificationsPlugin? plugin})
      : _notifications = plugin ?? FlutterLocalNotificationsPlugin();

  Future<void> initialize({
    void Function(NotificationResponse)? onNotificationTap,
  }) async {
    const android = AndroidInitializationSettings('@mipmap/ic_launcher');
    const settings = InitializationSettings(android: android);
    await _notifications.initialize(
      settings,
      onDidReceiveNotificationResponse: onNotificationTap,
    );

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
    const timerChannel = AndroidNotificationChannel(
      _timerChannelId,
      'Focus & Nudge Alerts',
      description: 'Focus timer completion and attention nudges.',
      importance: Importance.high,
    );

    final androidPlugin =
        _notifications.resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>();
    await androidPlugin?.createNotificationChannel(hardChannel);
    await androidPlugin?.createNotificationChannel(softChannel);
    await androidPlugin?.createNotificationChannel(timerChannel);
  }

  /// Deliver a nudge notification for [event], respecting [prefs].
  Future<void> deliverNudge(
    NudgeEvent event, {
    NotificationPreferences prefs = const NotificationPreferences(),
    SharedPreferences? sharedPrefs,
    String? suggestion,
    DateTime? now,
  }) async {
    if (!prefs.masterNudgesEnabled) return;
    if (prefs.isQuietTime(now ?? DateTime.now())) return;
    final isHard = event.severity == 'hard';
    if (isHard && !prefs.budgetAlerts) return;
    if (!isHard && !prefs.contextualNudges) return;

    SharedPreferences? sp = sharedPrefs;
    if (sp == null) {
      try {
        sp = await SharedPreferences.getInstance();
      } catch (_) {}
    }
    if (await ProtectionModePolicy.shouldSuppressHeadsUp(
      prefs: sp,
      now: now,
    )) {
      return;
    }

    final body = isHard
        ? 'You\'ve overspent ${event.overspendMinutes}m. ${suggestion ?? event.equivalentActivity ?? ""}'
        : (suggestion ?? 'You\'re close to your limit. Time to pivot?');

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
        styleInformation: BigTextStyleInformation(body),
      ),
    );

    final title = isHard ? '⚠️ Budget Overdrawn' : '🔔 Approaching Limit';
    await _notifications.show(
      event.id.hashCode,
      title,
      body,
      details,
    );
  }

  Future<void> cancelAll() async {
    await _notifications.cancelAll();
  }
}
