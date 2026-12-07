import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'budget_coach_service.dart';
import 'budget_rules_service.dart';
import 'habit_detection_service.dart';
import 'pre_exhaustion_service.dart';

class NotificationDeepLink {
  final String route;
  final String? category;
  final int minutes;
  final String? eventId;
  final String? overdrawnCategory;
  final int overdrawnMinutes;

  const NotificationDeepLink({
    required this.route,
    this.category,
    this.minutes = 25,
    this.eventId,
    this.overdrawnCategory,
    this.overdrawnMinutes = 0,
  });

  factory NotificationDeepLink.fromMap(Map<dynamic, dynamic> map) {
    return NotificationDeepLink(
      route: map['route'] as String? ?? '/dashboard',
      category: map['category'] as String?,
      minutes: (map['minutes'] as num?)?.toInt() ?? 25,
      eventId: map['eventId'] as String?,
      overdrawnCategory: map['overdrawnCategory'] as String?,
      overdrawnMinutes: (map['overdrawnMinutes'] as num?)?.toInt() ?? 0,
    );
  }
}

/// Bridges Flutter coaching/alert plans to native Android AlarmManager
/// (`ExactAlarmReceiver` + `BootRescheduleReceiver`) and `AttentionMonitorService`.
class AlarmSchedulerService {
  static const _channel = MethodChannel('com.attentionlens/alarms');

  void listenForDeepLinks(void Function(NotificationDeepLink link) onLink) {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onDeepLink' && call.arguments is Map) {
        onLink(NotificationDeepLink.fromMap(call.arguments as Map));
      }
    });
  }

  Future<NotificationDeepLink?> consumeInitialDeepLink() async {
    try {
      final raw = await _channel.invokeMapMethod<dynamic, dynamic>(
        'consumeInitialDeepLink',
      );
      if (raw == null) return null;
      return NotificationDeepLink.fromMap(raw);
    } catch (_) {
      return null;
    }
  }

  Future<bool> canScheduleExactAlarms() async {
    try {
      return await _channel.invokeMethod<bool>('canScheduleExactAlarms') ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<void> openExactAlarmSettings() async {
    try {
      await _channel.invokeMethod('openExactAlarmSettings');
    } catch (_) {}
  }

  Future<bool> startMonitorService() async {
    try {
      return await _channel.invokeMethod<bool>('startMonitorService') ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> stopMonitorService() async {
    try {
      return await _channel.invokeMethod<bool>('stopMonitorService') ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> isMonitorServiceRunning() async {
    try {
      return await _channel.invokeMethod<bool>('isMonitorServiceRunning') ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> scheduleProtectionCooldown({
    required String feature,
    required String featureLabel,
    required int triggerAtMs,
  }) async {
    try {
      final res = await _channel.invokeMapMethod<dynamic, dynamic>(
        'scheduleProtectionCooldown',
        {
          'feature': feature,
          'featureLabel': featureLabel,
          'triggerAtMs': triggerAtMs,
        },
      );
      return res?['scheduled'] as bool? ?? true;
    } catch (_) {
      return false;
    }
  }

  Future<void> cancelProtectionCooldown() async {
    try {
      await _channel.invokeMethod('cancelProtectionCooldown');
    } catch (_) {}
  }

  static int preExhaustionAlarmId(String categoryId) => switch (categoryId) {
        'social' => 3101,
        'entertainment' => 3102,
        'utility' => 3103,
        _ => 3104,
      };

  Future<void> schedulePreExhaustion(
    PreExhaustionAlertPlan plan,
    SharedPreferences prefs, {
    DateTime? now,
  }) async {
    final current = now ?? DateTime.now();
    final alarmId = preExhaustionAlarmId(plan.categoryId);
    final dateKey = BudgetRulesService.dateKey(current);
    await PreExhaustionService.markScheduled(prefs, plan, now: current);

    try {
      await _channel.invokeMethod('scheduleAlarm', {
        'alarmId': alarmId,
        'triggerAtMs': plan.alertTime.millisecondsSinceEpoch,
        'alarmType': 'pre_exhaustion',
        'categoryId': plan.categoryId,
        'title': plan.title,
        'body': plan.body,
        'actionLabel': 'Start 25-min Learning',
        'actionCategory': 'Learning',
        'actionDurationMin': 25,
        'dateKey': dateKey,
      });
    } catch (_) {
      // Safe no-op in headless test environments.
    }
  }

  Future<void> scheduleHabitPrevention(
    HabitWindow window, {
    required String focusCategoryName,
    required DateTime now,
  }) async {
    final alarmId = 4100 + (window.windowKey.hashCode & 0x0FFF);
    final dateKey = BudgetRulesService.dateKey(now);
    try {
      await _channel.invokeMethod('scheduleAlarm', {
        'alarmId': alarmId,
        'triggerAtMs': window.alertTime.millisecondsSinceEpoch,
        'alarmType': 'habit_prevention',
        'categoryId': window.categoryId,
        'title': 'Habit Prevention Check-In',
        'body': window.buildAlertMessage(focusCategoryName: focusCategoryName),
        'actionLabel': 'Start 25-min focus',
        'actionCategory': focusCategoryName,
        'actionDurationMin': 25,
        'windowKey': window.windowKey,
        'dateKey': dateKey,
      });
    } catch (_) {}
  }

  Future<void> scheduleCoachAlert(
    CoachNotificationPlan plan, {
    required int slotIndex,
    required DateTime now,
  }) async {
    final alarmId = 5100 + slotIndex;
    final dateKey = BudgetRulesService.dateKey(now);
    try {
      await _channel.invokeMethod('scheduleAlarm', {
        'alarmId': alarmId,
        'triggerAtMs': plan.scheduledAt.millisecondsSinceEpoch,
        'alarmType': 'coach',
        'categoryId': plan.categoryId,
        'title': plan.title,
        'body': plan.body,
        'actionLabel': plan.actionLabel,
        'actionCategory': plan.categoryName,
        'actionDurationMin': 25,
        'dateKey': dateKey,
      });
    } catch (_) {}
  }

  Future<void> cancelAlarm(int alarmId) async {
    try {
      await _channel.invokeMethod('cancelAlarm', {'alarmId': alarmId});
    } catch (_) {}
  }
}
