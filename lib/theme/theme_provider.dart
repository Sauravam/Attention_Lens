import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../providers/timer_provider.dart' show sharedPreferencesProvider;

/// Persisted dark mode toggle provider.
///
/// Reads saved preference synchronously from [sharedPreferencesProvider] when
/// available (eliminating Frame 0 theme flash), and falls back safely in isolated tests.
final themeProvider = StateNotifierProvider<ThemeNotifier, ThemeMode>((ref) {
  try {
    final prefs = ref.watch(sharedPreferencesProvider);
    return ThemeNotifier(prefs);
  } catch (_) {
    return ThemeNotifier();
  }
});

class ThemeNotifier extends StateNotifier<ThemeMode> {
  static const _key = 'attention_lens_theme_mode';
  SharedPreferences? _prefs;

  ThemeNotifier([SharedPreferences? prefs])
      : _prefs = prefs,
        super(prefs != null ? _parseTheme(prefs.getString(_key)) : ThemeMode.light) {
    if (_prefs == null) {
      _loadSavedTheme();
    }
  }

  static ThemeMode _parseTheme(String? saved) {
    if (saved == 'dark') return ThemeMode.dark;
    if (saved == 'system') return ThemeMode.system;
    return ThemeMode.light;
  }

  Future<void> _loadSavedTheme() async {
    final prefs = _prefs ?? await SharedPreferences.getInstance();
    _prefs = prefs;
    if (!mounted) return;
    state = _parseTheme(prefs.getString(_key));
  }

  Future<void> toggleTheme() async {
    final prefs = _prefs ?? await SharedPreferences.getInstance();
    _prefs = prefs;
    if (state == ThemeMode.light) {
      state = ThemeMode.dark;
      await prefs.setString(_key, 'dark');
    } else {
      state = ThemeMode.light;
      await prefs.setString(_key, 'light');
    }
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    state = mode;
    final prefs = _prefs ?? await SharedPreferences.getInstance();
    _prefs = prefs;
    await prefs.setString(_key, mode.name);
  }

  /// Whether the current theme is dark (for icon display).
  bool get isDark => state == ThemeMode.dark;
}
