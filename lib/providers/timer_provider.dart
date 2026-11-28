import 'dart:async';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/local_db_service.dart';

// ── Keys stored in SharedPreferences ──────────────────────────────────────────

const _kEndTimestamp = 'focus_timer_end_ts';
const _kCategory = 'focus_timer_category';
const _kPreset = 'focus_timer_preset_min';
const _kRunning = 'focus_timer_running';
const _kNotifChannel = 'com.attentionlens/timer';

/// Focus session state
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

/// Background-safe timer notifier.
///
/// Uses a wall-clock end timestamp stored in SharedPreferences so the
/// countdown survives navigation, app minimisation, and even app restarts.
///
/// Flow:
///  1. On start: record `endTimestamp = now + seconds` in SharedPreferences.
///  2. Every 1 second: recalculate `secondsLeft = endTimestamp - now`.
///  3. On re-open: read endTimestamp from prefs → restore state.
///  4. On finish: log the completed session to LocalDbService + fire notification.
class TimerNotifier extends StateNotifier<TimerState> {
  final LocalDbService _db;
  final SharedPreferences _prefs;
  Timer? _ticker;

  TimerNotifier(this._db, this._prefs) : super(const TimerState()) {
    _restoreFromPrefs();
  }

  // ── Restore persisted state ────────────────────────────────────────────────

  void _restoreFromPrefs() {
    final endTs = _prefs.getInt(_kEndTimestamp);
    final category = _prefs.getString(_kCategory) ?? 'Deep Work';
    final preset = _prefs.getInt(_kPreset) ?? 25;
    final running = _prefs.getBool(_kRunning) ?? false;

    if (endTs == null || !running) {
      // Not running — restore preset and category only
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
      // Timer already finished while app was closed
      state = TimerState(
        selectedPresetMinutes: preset,
        secondsLeft: 0,
        isFinished: true,
        activeCategory: category,
      );
      _clearPrefs();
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

  // ── Public API ─────────────────────────────────────────────────────────────

  void setPreset(int minutes) {
    if (state.isRunning) return;
    _clearPrefs();
    state = TimerState(
      selectedPresetMinutes: minutes,
      secondsLeft: minutes * 60,
      activeCategory: state.activeCategory,
    );
  }

  void setCategory(String category) {
    state = state.copyWith(activeCategory: category);
    _prefs.setString(_kCategory, category);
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
    state = TimerState(
      selectedPresetMinutes: state.selectedPresetMinutes,
      secondsLeft: state.selectedPresetMinutes * 60,
      activeCategory: state.activeCategory,
    );
  }

  // ── Internal ───────────────────────────────────────────────────────────────

  void _start() {
    // Persist end timestamp
    final endTs = DateTime.now().millisecondsSinceEpoch +
        state.secondsLeft * 1000;
    _prefs.setInt(_kEndTimestamp, endTs);
    _prefs.setBool(_kRunning, true);
    _prefs.setString(_kCategory, state.activeCategory);
    _prefs.setInt(_kPreset, state.selectedPresetMinutes);

    state = state.copyWith(isRunning: true);
    _startTicker();
  }

  void _pause() {
    _ticker?.cancel();
    _prefs.setBool(_kRunning, false);
    state = state.copyWith(isRunning: false);
  }

  void _startTicker() {
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      final endTs = _prefs.getInt(_kEndTimestamp);
      if (endTs == null) {
        _ticker?.cancel();
        return;
      }
      final secondsLeft =
          ((endTs - DateTime.now().millisecondsSinceEpoch) / 1000)
              .ceil()
              .clamp(0, state.selectedPresetMinutes * 60);

      if (secondsLeft <= 0) {
        _ticker?.cancel();
        _onFinished();
      } else {
        state = state.copyWith(secondsLeft: secondsLeft);
      }
    });
  }

  /// Called when the countdown reaches zero.
  void _onFinished() {
    state = state.copyWith(
        isRunning: false, isFinished: true, secondsLeft: 0);
    _clearPrefs();
    _logSessionToDb();
    _sendCompletionNotification();
  }

  /// Write completed session into SQLite so the budget wallets and EMA
  /// risk engine can account for productive time.
  Future<void> _logSessionToDb() async {
    final now = DateTime.now();
    final dateStr =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    final category = _categoryToId(state.activeCategory);
    final minutes = state.selectedPresetMinutes;

    // saveDailyUsage takes (String date, Map<category, minutes>)
    await _db.saveDailyUsage(
      dateStr,
      {category: minutes},
    );
  }

  /// Fire a local notification via MethodChannel (reuses existing
  /// nudge notification channel already set up in BackgroundWorker).
  void _sendCompletionNotification() {
    try {
      const channel = MethodChannel(_kNotifChannel);
      channel.invokeMethod('showTimerDone', {
        'category': state.activeCategory,
        'minutes': state.selectedPresetMinutes,
      });
    } catch (_) {
      // Ignore — notification is best-effort
    }
  }

  void _clearPrefs() {
    _prefs.remove(_kEndTimestamp);
    _prefs.remove(_kRunning);
  }

  static String _categoryToId(String category) {
    return switch (category) {
      'Deep Work' => 'deep_work',
      'Learning' => 'learning',
      _ => 'utility',
    };
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }
}

// ── Provider ──────────────────────────────────────────────────────────────────

/// Async provider that initialises SharedPreferences before creating the notifier.
/// This ensures the timer state is restored immediately on app open.
final timerProvider =
    StateNotifierProvider<TimerNotifier, TimerState>((ref) {
  // SharedPreferences must be initialised by main() before the provider tree is built.
  // We use a synchronous sentinel value here; main.dart calls
  // SharedPreferences.getInstance() and passes it via a Provider.
  final prefs = ref.watch(_sharedPrefsProvider);
  final db = ref.watch(localDbServiceProvider);
  return TimerNotifier(db, prefs);
});

/// Injected SharedPreferences instance — initialised in main.dart.
final _sharedPrefsProvider = Provider<SharedPreferences>((ref) {
  throw UnimplementedError(
      'SharedPreferences must be overridden in ProviderScope.');
});

/// Expose for override in ProviderScope (main.dart)
final sharedPreferencesProvider = _sharedPrefsProvider;
