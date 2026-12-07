import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/budget_rules_service.dart';
import '../services/local_db_service.dart';

const _kEndTimestamp = 'focus_timer_end_ts';
const _kCategory = 'focus_timer_category';
const _kPreset = 'focus_timer_preset_min';
const _kRunning = 'focus_timer_running';
const _kNotifChannel = 'com.attentionlens/timer';

class TimerState {
  final int selectedPresetMinutes;
  final int secondsLeft;
  final bool isRunning;
  final bool isFinished;
  final String activeCategory;

  const TimerState({
    this.selectedPresetMinutes = 25,
    this.secondsLeft = 25 * 60,
    this.isRunning = false,
    this.isFinished = false,
    this.activeCategory = 'Deep Work',
  });

  double get progress =>
      1.0 - (secondsLeft / (selectedPresetMinutes * 60));

  String get timeLabel {
    final m = secondsLeft ~/ 60;
    final s = secondsLeft % 60;
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  TimerState copyWith({
    int? selectedPresetMinutes,
    int? secondsLeft,
    bool? isRunning,
    bool? isFinished,
    String? activeCategory,
  }) =>
      TimerState(
        selectedPresetMinutes:
            selectedPresetMinutes ?? this.selectedPresetMinutes,
        secondsLeft: secondsLeft ?? this.secondsLeft,
        isRunning: isRunning ?? this.isRunning,
        isFinished: isFinished ?? this.isFinished,
        activeCategory: activeCategory ?? this.activeCategory,
      );
}

/// Background-safe focus timer notifier.
///
/// Completed sessions are recorded to SQLite `focus_sessions` (never overwriting
/// `daily_usage`) and credited toward the matching category's budget.
class TimerNotifier extends StateNotifier<TimerState> {
  final LocalDbService _db;
  final SharedPreferences _prefs;
  final void Function()? onSessionLogged;
  Timer? _ticker;

  TimerNotifier(
    this._db,
    this._prefs, {
    this.onSessionLogged,
  }) : super(const TimerState()) {
    _restoreFromPrefs();
  }

  void _restoreFromPrefs() {
    final endTs = _prefs.getInt(_kEndTimestamp);
    final rawCategory = _prefs.getString(_kCategory);
    final category = _normalizeDisplayCategory(rawCategory);
    if (rawCategory != null && rawCategory != category) {
      _prefs.setString(_kCategory, category);
    }
    final preset = _prefs.getInt(_kPreset) ?? 25;
    final running = _prefs.getBool(_kRunning) ?? false;

    if (endTs == null || !running) {
      state = TimerState(
        selectedPresetMinutes: preset,
        secondsLeft: preset * 60,
        activeCategory: category,
      );
      return;
    }

    final secondsLeft =
        ((endTs - DateTime.now().millisecondsSinceEpoch) / 1000)
            .ceil()
            .clamp(0, preset * 60);

    if (secondsLeft <= 0) {
      state = TimerState(
        selectedPresetMinutes: preset,
        secondsLeft: 0,
        isFinished: true,
        activeCategory: category,
      );
      _clearPrefs();
      _logSessionToDb();
    } else {
      state = TimerState(
        selectedPresetMinutes: preset,
        secondsLeft: secondsLeft,
        isRunning: true,
        activeCategory: category,
      );
      _startTicker();
    }
  }

  void setPreset(int minutes) {
    if (state.isRunning) return;
    _clearPrefs();
    _prefs.setInt(_kPreset, minutes);
    state = TimerState(
      selectedPresetMinutes: minutes,
      secondsLeft: minutes * 60,
      activeCategory: state.activeCategory,
    );
  }

  void setCategory(String category) {
    final normalized = _normalizeDisplayCategory(category);
    state = state.copyWith(activeCategory: normalized);
    _prefs.setString(_kCategory, normalized);
  }

  /// Configure category and duration when opened from a coaching/prevention
  /// notification action ("Start 25-min Deep Work", etc.).
  void configureFromDeepLink({String? category, int? minutes}) {
    if (state.isRunning) return;
    final normalizedCategory = _normalizeDisplayCategory(category);
    final preset = (minutes != null && minutes > 0) ? minutes : 25;
    _clearPrefs();
    _prefs.setString(_kCategory, normalizedCategory);
    _prefs.setInt(_kPreset, preset);
    state = TimerState(
      selectedPresetMinutes: preset,
      secondsLeft: preset * 60,
      activeCategory: normalizedCategory,
    );
  }

  void startStop() {
    if (state.isFinished) {
      reset();
      return;
    }
    if (state.isRunning) {
      _pause();
    } else {
      _start();
    }
  }

  void reset() {
    _ticker?.cancel();
    _clearPrefs();
    _notifyNativeTimerState();
    state = TimerState(
      selectedPresetMinutes: state.selectedPresetMinutes,
      secondsLeft: state.selectedPresetMinutes * 60,
      activeCategory: state.activeCategory,
    );
  }

  void _start() {
    final endTs = DateTime.now().millisecondsSinceEpoch +
        state.secondsLeft * 1000;
    _prefs.setInt(_kEndTimestamp, endTs);
    _prefs.setBool(_kRunning, true);
    _prefs.setString(_kCategory, state.activeCategory);
    _prefs.setInt(_kPreset, state.selectedPresetMinutes);

    state = state.copyWith(isRunning: true);
    _startTicker();
    _notifyNativeTimerState();
  }

  void _pause() {
    _ticker?.cancel();
    _prefs.setBool(_kRunning, false);
    state = state.copyWith(isRunning: false);
    _notifyNativeTimerState();
  }

  void _notifyNativeTimerState() {
    try {
      const channel = MethodChannel(_kNotifChannel);
      channel.invokeMethod('syncTimerState');
    } catch (_) {}
  }

  void syncClockFromTimestamp() {
    if (!state.isRunning) return;
    final endTs = _prefs.getInt(_kEndTimestamp);
    if (endTs == null) return;
    final secondsLeft =
        ((endTs - DateTime.now().millisecondsSinceEpoch) / 1000)
            .ceil()
            .clamp(0, state.selectedPresetMinutes * 60);
    if (secondsLeft <= 0) {
      _ticker?.cancel();
      _onFinished();
    } else if (secondsLeft != state.secondsLeft) {
      state = state.copyWith(secondsLeft: secondsLeft);
    }
  }

  void _startTicker() {
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!state.isRunning) {
        _ticker?.cancel();
        return;
      }
      final next = state.secondsLeft - 1;
      if (next <= 0) {
        _ticker?.cancel();
        _onFinished();
      } else {
        state = state.copyWith(secondsLeft: next);
      }
    });
  }

  void _onFinished() {
    state = state.copyWith(
      isRunning: false,
      isFinished: true,
      secondsLeft: 0,
    );
    _clearPrefs();
    _logSessionToDb();
    _sendCompletionNotification();
  }

  /// Log completed focus session additively in `focus_sessions` so it counts
  /// toward the matching category budget without erasing UsageStats data.
  Future<void> _logSessionToDb() async {
    final now = DateTime.now();
    final dateStr = BudgetRulesService.dateKey(now);
    final category = categoryToId(state.activeCategory);
    final minutes = state.selectedPresetMinutes;

    final start = now.subtract(Duration(minutes: minutes));
    await _db.addFocusSession(
      date: dateStr,
      category: category,
      minutes: minutes,
      completedAt: now,
      startTime: start,
      endTime: now,
      plannedMinutes: minutes,
      completed: true,
    );
    onSessionLogged?.call();
  }

  void _sendCompletionNotification() {
    try {
      const channel = MethodChannel(_kNotifChannel);
      channel.invokeMethod('showTimerDone', {
        'category': state.activeCategory,
        'minutes': state.selectedPresetMinutes,
      });
    } catch (_) {}
  }

  void _clearPrefs() {
    _prefs.remove(_kEndTimestamp);
    _prefs.remove(_kRunning);
  }

  static String categoryToId(String category) {
    return switch (category.toLowerCase().replaceAll(' ', '_')) {
      'deep_work' => 'deep_work',
      'learning' => 'learning',
      _ => 'utility',
    };
  }

  static String _normalizeDisplayCategory(String? raw) {
    if (raw == null) return 'Deep Work';
    switch (raw.toLowerCase().replaceAll(' ', '_')) {
      case 'learning':
        return 'Learning';
      case 'utility':
        return 'Utility';
      default:
        return 'Deep Work';
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }
}

/// Emits increments whenever a Focus Timer session completes so dependent
/// usage/budget providers refresh immediately.
final focusSessionRevisionProvider = StateProvider<int>((ref) => 0);

final timerProvider = StateNotifierProvider<TimerNotifier, TimerState>((ref) {
  final prefs = ref.watch(_sharedPrefsProvider);
  final db = ref.watch(localDbServiceProvider);
  return TimerNotifier(
    db,
    prefs,
    onSessionLogged: () {
      ref.read(focusSessionRevisionProvider.notifier).state++;
    },
  );
});

final _sharedPrefsProvider = Provider<SharedPreferences>((ref) {
  throw UnimplementedError(
      'SharedPreferences must be overridden in ProviderScope.');
});

final sharedPreferencesProvider = _sharedPrefsProvider;
