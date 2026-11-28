import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Tracks whether Android's UsageStatsManager permission is granted.
///
/// Lifecycle:
///  - Checked once at startup (seeded from [main.dart] before [runApp]).
///  - Re-checked every time the app resumes from background via [recheck].
///  - The router guard and [UsagePermissionDialog] watch this provider.
class UsagePermissionNotifier extends AsyncNotifier<bool> {
  static const _channel = MethodChannel('com.attentionlens/usage_stats');

  @override
  Future<bool> build() => _query();

  /// Re-query the native permission state.
  /// Call this from [AppLifecycleState.resumed] observers.
  Future<void> recheck() async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(_query);
  }

  static Future<bool> _query() async {
    try {
      return await _channel.invokeMethod<bool>('hasUsagePermission') ?? false;
    } catch (_) {
      return false;
    }
  }
}

/// Provider for [UsagePermissionNotifier].
/// Watch this in the router redirect and in screens that need usage data.
final usagePermissionNotifierProvider =
    AsyncNotifierProvider<UsagePermissionNotifier, bool>(
  UsagePermissionNotifier.new,
);

/// Convenience synchronous provider — returns the last resolved value
/// (true/false/null-while-loading). Use for quick guards; prefer watching
/// [usagePermissionNotifierProvider] for reactive UI.
final usagePermissionGrantedProvider = Provider<bool?>((ref) {
  return ref.watch(usagePermissionNotifierProvider).valueOrNull;
});
