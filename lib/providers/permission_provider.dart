import 'dart:async';
import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';
import '../models/notification_preferences.dart';
import '../services/accessibility_bridge_service.dart';
import '../services/budget_rules_service.dart';
import '../services/enforcement_snapshot_service.dart';
import '../services/local_db_service.dart';
import '../services/permission_guidance.dart';
import '../services/protection_policy.dart';
import 'accessibility_provider.dart';
import 'notification_prefs_provider.dart';
import 'timer_provider.dart' show sharedPreferencesProvider;

/// Tracks whether Android's UsageStatsManager permission is granted.
class UsagePermissionNotifier extends AsyncNotifier<bool> {
  static const _channel = MethodChannel('com.attentionlens/usage_stats');

  @override
  Future<bool> build() => _query();

  Future<void> recheck({bool showLoading = false}) async {
    if (showLoading || !state.hasValue) {
      state = const AsyncLoading();
    }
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

final usagePermissionNotifierProvider =
    AsyncNotifierProvider<UsagePermissionNotifier, bool>(
  UsagePermissionNotifier.new,
);

final usagePermissionGrantedProvider = Provider<bool?>((ref) {
  return ref.watch(usagePermissionNotifierProvider).valueOrNull;
});

typedef NotificationPermCheck = Future<bool> Function();

/// Overridable notification permission checker (cleanly mockable in widget tests).
final notificationPermissionCheckerProvider =
    Provider<NotificationPermCheck>((ref) {
  return () async {
    try {
      return await Permission.notification.isGranted;
    } catch (_) {
      return false;
    }
  };
});

/// Overridable notification request hook (mockable in tests without platform UI).
typedef NotificationPermRequester = Future<PermissionStatus> Function();

final notificationPermissionRequesterProvider =
    Provider<NotificationPermRequester>((ref) {
  return () => Permission.notification.request();
});

/// Reactive, zero-polling controller aggregating all 6 OS permissions,
/// cool-down state, `system_revoked` transition auditing, and in-app feature
/// switches.
class PermissionProtectionNotifier
    extends StateNotifier<PermissionProtectionState> {
  final Ref _ref;
  StreamSubscription<NativePermissionBundle>? _permSub;
  bool _refreshInFlight = false;
  bool _hasBaseline = false;

  PermissionProtectionNotifier(this._ref)
      : super(const PermissionProtectionState()) {
    _subscribeEvents();
    unawaited(recheck(forceRefresh: false));
  }

  ProtectionCooldownState get cooldownState => ProtectionCooldownState(
        targetFeatureKey: state.cooldownTargetFeature,
        untilMs: state.cooldownUntilMs,
      );

  void _subscribeEvents() {
    try {
      _permSub = _ref
          .read(accessibilityBridgeServiceProvider)
          .permissionEventStream
          .listen((bundle) {
        _applyBundleWithRevocationCheck(bundle, notifGranted: null);
      }, onError: (_) {});
    } catch (_) {}
  }

  void _applyBundleWithRevocationCheck(
    NativePermissionBundle bundle, {
    required bool? notifGranted,
  }) {
    if (!mounted) return;
    final prev = state;
    final wasBaseline = _hasBaseline;

    final vendor = PermissionGuidanceCatalog.detectOemVendor(
      bundle.manufacturer,
      bundle.brand,
    );
    final nextNotif = notifGranted ?? prev.notificationsGranted;

    state = prev.copyWith(
      usageGranted: bundle.usageGranted,
      notificationsGranted: nextNotif,
      accessibilityEnabled: bundle.accessibilityEnabled,
      overlayGranted: bundle.overlayGranted,
      exactAlarmsGranted: bundle.exactAlarmsGranted,
      batteryExempt: bundle.batteryExempt,
      restrictedSettingsLikely: bundle.restrictedSettingsLikely,
      oemVendor: vendor,
      sdkInt: bundle.sdkInt,
      isLoading: false,
    );
    _hasBaseline = true;

    if (wasBaseline) {
      unawaited(_logRevocationsIfAny(prev, state));
    }
  }

  Future<void> _logRevocationsIfAny(
    PermissionProtectionState prev,
    PermissionProtectionState next,
  ) async {
    final pairs = <(String, bool, bool)>[
      ('os_usage_access', prev.usageGranted, next.usageGranted),
      ('os_notifications', prev.notificationsGranted, next.notificationsGranted),
      ('os_accessibility', prev.accessibilityEnabled, next.accessibilityEnabled),
      ('os_overlay', prev.overlayGranted, next.overlayGranted),
      ('os_exact_alarms', prev.exactAlarmsGranted, next.exactAlarmsGranted),
      ('os_battery_exempt', prev.batteryExempt, next.batteryExempt),
    ];
    final today = BudgetRulesService.dateKey(DateTime.now());
    final db = _ref.read(localDbServiceProvider);
    for (final (feature, before, after) in pairs) {
      if (before && !after) {
        try {
          await db.saveProtectionEvent(
            date: today,
            feature: feature,
            fromState: 'on',
            toState: 'off',
            source: 'system_revoked',
            note: 'Permission revoked in Android Settings',
          );
        } catch (_) {}
      }
    }
  }

  Future<void> recheck({bool forceRefresh = true}) async {
    if (_refreshInFlight && !forceRefresh) return;
    _refreshInFlight = true;
    try {
      await _reconcileCooldownAndNativeEvents();

      final bridge = _ref.read(accessibilityBridgeServiceProvider);
      final notifCheck = _ref.read(notificationPermissionCheckerProvider);
      final bundleFuture = bridge.getPermissionBundle(forceRefresh: forceRefresh);
      final notifFuture = notifCheck();

      final bundle = await bundleFuture;
      if (!mounted) return;
      final notifGranted = await notifFuture;
      if (!mounted) return;

      if (bundle != null) {
        _applyBundleWithRevocationCheck(bundle, notifGranted: notifGranted);
      } else {
        final prev = state;
        final wasBaseline = _hasBaseline;
        final usage = await _readUsageFallback();
        if (!mounted) return;
        final acc = await bridge.isEnabled();
        if (!mounted) return;
        final overlay = await bridge.hasOverlayPermission();
        if (!mounted) return;
        final exact = await _ref
            .read(alarmSchedulerServiceProvider)
            .canScheduleExactAlarms();
        if (!mounted) return;
        final battery = await bridge.isBatteryOptimizationExempt();
        if (!mounted) return;

        state = state.copyWith(
          usageGranted: usage,
          notificationsGranted: notifGranted,
          accessibilityEnabled: acc,
          overlayGranted: overlay,
          exactAlarmsGranted: exact,
          batteryExempt: battery,
          isLoading: false,
        );
        _hasBaseline = true;
        if (wasBaseline) {
          unawaited(_logRevocationsIfAny(prev, state));
        }
      }
    } finally {
      _refreshInFlight = false;
    }
  }

  Future<void> _reconcileCooldownAndNativeEvents() async {
    try {
      final prefs = _ref.read(sharedPreferencesProvider);
      try {
        await prefs.reload();
      } catch (_) {}

      final db = _ref.read(localDbServiceProvider);
      final today = BudgetRulesService.dateKey(DateTime.now());

      // Drain any pending native protection events written while UI was closed.
      final rawNative = prefs.getString('native_pending_protection_events_json');
      if (rawNative != null && rawNative.isNotEmpty) {
        try {
          final decoded = jsonDecode(rawNative);
          if (decoded is List) {
            for (final item in decoded.whereType<Map>()) {
              await db.saveProtectionEvent(
                id: item['id']?.toString(),
                tsMs: (item['tsMs'] as num?)?.toInt(),
                date: item['date']?.toString() ?? today,
                feature: item['feature']?.toString() ?? 'protection_enabled',
                fromState: item['fromState']?.toString() ?? 'on',
                toState: item['toState']?.toString() ?? 'off',
                source: item['source']?.toString() ?? 'cooldown_applied',
                note: item['note']?.toString(),
              );
            }
          }
          await prefs.remove('native_pending_protection_events_json');
        } catch (_) {}
      }

      // Check if an expired cooldown finished in Flutter state
      final cd = ProtectionCooldownState.fromPrefs(prefs);
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      if (cd.isExpiredPendingAt(nowMs)) {
        final feature = cd.targetFeature;
        await ProtectionCooldownState.clearPrefs(prefs);
        if (feature != null) {
          await applyFeatureState(
            feature: feature,
            enabled: false,
            source: 'cooldown_applied',
            note: '10m cool-down elapsed',
          );
        }
      } else {
        await _ref.read(notificationPrefsProvider.notifier).reloadFromPrefs();
      }

      final freshCd = ProtectionCooldownState.fromPrefs(prefs);
      final denials = prefs.getInt(ProtectionPolicy.kNotifDenialCount) ?? 0;
      if (!mounted) return;
      state = state.copyWith(
        cooldownTargetFeature: freshCd.targetFeatureKey,
        cooldownUntilMs: freshCd.untilMs,
        clearCooldownTarget: freshCd.targetFeatureKey == null,
        notificationDenialCount: denials,
      );
    } catch (_) {}
  }

  /// Requests Android notification permission, tracking denials so after
  /// 2 denials or permanent denial we route straight to App Notification Settings.
  Future<bool> requestNotificationsOrOpenSettings() async {
    final prefs = _ref.read(sharedPreferencesProvider);
    final denials = prefs.getInt(ProtectionPolicy.kNotifDenialCount) ?? 0;
    final bridge = _ref.read(accessibilityBridgeServiceProvider);

    if (denials >= 2) {
      await bridge.openAppNotificationSettings();
      return false;
    }

    final req = _ref.read(notificationPermissionRequesterProvider);
    final status = await req();
    if (status.isGranted) {
      await prefs.setInt(ProtectionPolicy.kNotifDenialCount, 0);
      await recheck(forceRefresh: true);
      return true;
    }

    final nextDenials = denials + 1;
    await prefs.setInt(ProtectionPolicy.kNotifDenialCount, nextDenials);
    if (!mounted) return false;
    state = state.copyWith(notificationDenialCount: nextDenials);
    if (status.isPermanentlyDenied || nextDenials >= 2) {
      await bridge.openAppNotificationSettings();
    }
    return false;
  }

  /// Starts a cancellable 10-minute cool-down before turning OFF [feature].
  Future<void> startFeatureCooldown(
    ProtectionFeature feature, {
    DateTime? now,
  }) async {
    final current = now ?? DateTime.now();
    final untilMs =
        current.millisecondsSinceEpoch + ProtectionPolicy.cooldownDuration.inMilliseconds;
    final prefs = _ref.read(sharedPreferencesProvider);
    await ProtectionCooldownState.saveToPrefs(
      prefs,
      featureKey: feature.storageKey,
      untilMs: untilMs,
    );

    final db = _ref.read(localDbServiceProvider);
    await db.saveProtectionEvent(
      tsMs: current.millisecondsSinceEpoch,
      date: BudgetRulesService.dateKey(current),
      feature: feature.storageKey,
      fromState: 'on',
      toState: 'pending_off',
      source: 'cooldown_started',
      note: '10m anti-bypass cool-down started',
    );

    await _ref.read(alarmSchedulerServiceProvider).scheduleProtectionCooldown(
          feature: feature.storageKey,
          featureLabel: feature.label,
          triggerAtMs: untilMs,
        );

    if (!mounted) return;
    state = state.copyWith(
      cooldownTargetFeature: feature.storageKey,
      cooldownUntilMs: untilMs,
    );
  }

  Future<void> cancelFeatureCooldown({DateTime? now}) async {
    final current = now ?? DateTime.now();
    final prefs = _ref.read(sharedPreferencesProvider);
    final prevTarget = state.cooldownTargetFeature ?? 'protection_enabled';
    if (mounted) {
      state = state.copyWith(clearCooldownTarget: true);
    }
    await ProtectionCooldownState.clearPrefs(prefs);
    try {
      await _ref.read(alarmSchedulerServiceProvider).cancelProtectionCooldown();
    } catch (_) {}

    try {
      final db = _ref.read(localDbServiceProvider);
      await db.saveProtectionEvent(
        tsMs: current.millisecondsSinceEpoch,
        date: BudgetRulesService.dateKey(current),
        feature: prevTarget,
        fromState: 'pending_off',
        toState: 'on',
        source: 'cooldown_cancelled',
        note: 'User cancelled cool-down',
      );
    } catch (_) {}
  }

  /// Immediately updates an in-app protection/notification feature, persists
  /// an audit event to `protection_events`, and syncs native EnforcementSnapshot.
  Future<void> applyFeatureState({
    required ProtectionFeature feature,
    required bool enabled,
    String source = 'user_toggle',
    String? note,
    DateTime? now,
  }) async {
    final current = now ?? DateTime.now();
    final prefsNotifier = _ref.read(notificationPrefsProvider.notifier);
    final prev = _ref.read(notificationPrefsProvider);
    final NotificationPreferences next;
    final bool prevVal;

    switch (feature) {
      case ProtectionFeature.protectionEnabled:
        prevVal = prev.protectionEnabled;
        next = prev.copyWith(protectionEnabled: enabled);
      case ProtectionFeature.budgetAlerts:
        prevVal = prev.budgetAlerts;
        next = prev.copyWith(budgetAlerts: enabled);
      case ProtectionFeature.habitPrevention:
        prevVal = prev.habitPreventionEnabled;
        next = prev.copyWith(habitPreventionEnabled: enabled);
      case ProtectionFeature.coachEnabled:
        prevVal = prev.coachEnabled;
        next = prev.copyWith(coachEnabled: enabled);
      case ProtectionFeature.contentDetection:
        prevVal = !prev.contentDetectionPaused;
        next = prev.copyWith(contentDetectionPaused: !enabled);
      case ProtectionFeature.liveTracking:
        prevVal = prev.foregroundMonitorEnabled;
        next = prev.copyWith(foregroundMonitorEnabled: enabled);
    }

    await prefsNotifier.update(next);

    // Turning protection/content back ON supersedes any running cooldown.
    if (enabled && state.cooldownTargetFeature == feature.storageKey) {
      await cancelFeatureCooldown(now: current);
    }

    final db = _ref.read(localDbServiceProvider);
    await db.saveProtectionEvent(
      tsMs: current.millisecondsSinceEpoch,
      date: BudgetRulesService.dateKey(current),
      feature: feature.storageKey,
      fromState: prevVal ? 'on' : 'off',
      toState: enabled ? 'on' : 'off',
      source: source,
      note: note,
    );

    try {
      await _ref.read(contentCoordinatorProvider).syncNativeRules();
    } catch (_) {}

    try {
      await EnforcementSnapshotService.buildAndSyncSnapshot(
        prefs: _ref.read(sharedPreferencesProvider),
        db: db,
        bridge: _ref.read(accessibilityBridgeServiceProvider),
        now: current,
      );
    } catch (_) {}
  }

  Future<bool> _readUsageFallback() async {
    try {
      return await _ref.read(usagePermissionNotifierProvider.future);
    } catch (_) {
      return false;
    }
  }

  @override
  void dispose() {
    _permSub?.cancel();
    super.dispose();
  }
}

final permissionProtectionProvider = StateNotifierProvider<
    PermissionProtectionNotifier, PermissionProtectionState>(
  (ref) => PermissionProtectionNotifier(ref),
);
