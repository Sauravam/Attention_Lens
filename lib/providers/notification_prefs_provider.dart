import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/notification_preferences.dart';
import '../services/accessibility_bridge_service.dart';
import '../services/alarm_scheduler_service.dart';
import 'timer_provider.dart' show sharedPreferencesProvider;

const _kPrefsJsonKey = 'notification_preferences_v1';

// Individual native-mirrored keys (shared with ExactAlarmReceiver / AttentionMonitorService)
const _kMasterEnabled = 'notif_master_enabled';
const _kProtectionMasterEnabled = 'protection_master_enabled';
const _kBudgetAlerts = 'notif_budget_alerts';
const _kHabitPrevention = 'notif_habit_prevention';
const _kCoachEnabled = 'notif_coach_enabled';
const _kFgMonitorEnabled = 'notif_fg_monitor_enabled';
const _kContentDetectionPaused = 'content_detection_paused';
const _kTreatFocusMusicAsDeepWork = 'treat_focus_music_as_deep_work';
const _kOverlayBackgroundStyle = 'overlay_background_style';
const _kPauseAudioOnOverlay = 'overlay_pause_audio_enabled';
const _kQuietEnabled = 'notif_quiet_enabled';
const _kQuietStart = 'notif_quiet_start';
const _kQuietEnd = 'notif_quiet_end';

class NotificationPrefsNotifier extends StateNotifier<NotificationPreferences> {
  final SharedPreferences _prefs;
  final AlarmSchedulerService _alarms;

  NotificationPrefsNotifier(this._prefs, this._alarms)
      : super(_load(_prefs)) {
    _syncNativeFlags(state);
  }

  static NotificationPreferences _load(SharedPreferences prefs) {
    final raw = prefs.getString(_kPrefsJsonKey);
    var parsed = const NotificationPreferences();
    if (raw != null) {
      try {
        parsed = NotificationPreferences.fromJson(
          jsonDecode(raw) as Map<String, dynamic>,
        );
      } catch (_) {}
    }
    // Reconcile native boolean keys in case a native 10-minute cool-down
    // completed while the Flutter engine was terminated.
    final nativeProt = prefs.getBool(_kProtectionMasterEnabled);
    final nativePaused = prefs.getBool(_kContentDetectionPaused);
    final nativeFg = prefs.getBool(_kFgMonitorEnabled);
    final nativeFocusMusic = prefs.getBool(_kTreatFocusMusicAsDeepWork);
    final nativeBgStyle = prefs.getString(_kOverlayBackgroundStyle);
    final nativePauseAudio = prefs.getBool(_kPauseAudioOnOverlay);
    return parsed.copyWith(
      protectionEnabled: nativeProt ?? parsed.protectionEnabled,
      contentDetectionPaused: nativePaused ?? parsed.contentDetectionPaused,
      foregroundMonitorEnabled: nativeFg ?? parsed.foregroundMonitorEnabled,
      treatFocusMusicAsDeepWork:
          nativeFocusMusic ?? parsed.treatFocusMusicAsDeepWork,
      overlayBackgroundStyle: nativeBgStyle ?? parsed.overlayBackgroundStyle,
      pauseAudioOnOverlay: nativePauseAudio ?? parsed.pauseAudioOnOverlay,
    );
  }

  /// Re-reads SharedPreferences after native cooldown mutation / background wake.
  Future<void> reloadFromPrefs() async {
    await _prefs.reload();
    state = _load(_prefs);
    await _prefs.setString(_kPrefsJsonKey, jsonEncode(state.toJson()));
  }

  Future<void> update(NotificationPreferences next) async {
    state = next;
    await _prefs.setString(_kPrefsJsonKey, jsonEncode(next.toJson()));
    await _syncNativeFlags(next);
    await AccessibilityBridgeService().refreshOverlaySettings();

    if (next.foregroundMonitorEnabled && next.protectionEnabled) {
      await _alarms.startMonitorService();
    } else {
      await _alarms.stopMonitorService();
    }
  }

  Future<void> _syncNativeFlags(NotificationPreferences p) async {
    await _prefs.setBool(_kProtectionMasterEnabled, p.protectionEnabled);
    await _prefs.setBool(_kMasterEnabled, p.masterNudgesEnabled);
    await _prefs.setBool(_kBudgetAlerts, p.budgetAlerts);
    await _prefs.setBool(_kHabitPrevention, p.habitPreventionEnabled);
    await _prefs.setBool(_kCoachEnabled, p.coachEnabled);
    await _prefs.setBool(_kFgMonitorEnabled, p.foregroundMonitorEnabled);
    await _prefs.setBool(_kContentDetectionPaused, p.contentDetectionPaused);
    await _prefs.setBool(
      _kTreatFocusMusicAsDeepWork,
      p.treatFocusMusicAsDeepWork,
    );
    await _prefs.setString(
      _kOverlayBackgroundStyle,
      p.overlayBackgroundStyle,
    );
    await _prefs.setBool(
      _kPauseAudioOnOverlay,
      p.pauseAudioOnOverlay,
    );
    await _prefs.setBool(_kQuietEnabled, p.quietHoursEnabled);
    if (p.dndStartTime != null) {
      await _prefs.setString(_kQuietStart, p.dndStartTime!);
    }
    if (p.dndEndTime != null) {
      await _prefs.setString(_kQuietEnd, p.dndEndTime!);
    }
  }
}

final alarmSchedulerServiceProvider =
    Provider<AlarmSchedulerService>((ref) => AlarmSchedulerService());

final notificationPrefsProvider = StateNotifierProvider<
    NotificationPrefsNotifier, NotificationPreferences>((ref) {
  final prefs = ref.watch(sharedPreferencesProvider);
  final alarms = ref.watch(alarmSchedulerServiceProvider);
  return NotificationPrefsNotifier(prefs, alarms);
});
