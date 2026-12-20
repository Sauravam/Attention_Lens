import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../services/accessibility_bridge_service.dart';
import '../services/budget_rules_service.dart';
import '../services/content_classifier.dart';
import '../services/local_db_service.dart';
import 'notification_prefs_provider.dart';
import 'nudge_provider.dart';

final accessibilityBridgeServiceProvider =
    Provider<AccessibilityBridgeService>((ref) => AccessibilityBridgeService());

final contentClassifierProvider = Provider<ContentClassifier>((ref) {
  return ContentClassifier();
});

class AccessibilityStatusNotifier extends AsyncNotifier<bool> {
  StreamSubscription<NativePermissionBundle>? _sub;

  @override
  Future<bool> build() {
    _sub?.cancel();
    try {
      _sub = ref
          .read(accessibilityBridgeServiceProvider)
          .permissionEventStream
          .listen((bundle) {
        if (state.valueOrNull != bundle.accessibilityEnabled) {
          state = AsyncData(bundle.accessibilityEnabled);
        }
      }, onError: (_) {});
      ref.onDispose(() => _sub?.cancel());
    } catch (_) {}
    return ref.read(accessibilityBridgeServiceProvider).isEnabled();
  }

  Future<void> recheck({bool showLoading = false}) async {
    if (showLoading || !state.hasValue) {
      state = const AsyncLoading();
    }
    state = await AsyncValue.guard(
      () => ref.read(accessibilityBridgeServiceProvider).isEnabled(),
    );
  }
}

final accessibilityEnabledProvider =
    AsyncNotifierProvider<AccessibilityStatusNotifier, bool>(
  AccessibilityStatusNotifier.new,
);

final nativeEnforcementHealthProvider =
    FutureProvider<NativeEnforcementHealth>((ref) {
  return ref.read(accessibilityBridgeServiceProvider).getNativeHealth();
});

/// Coordinates Phase 4 (#9) & v1.6 live content classification, 5s-debounced
/// `ContentSessionTracker` persistence, native rule syncing, and dual-scope
/// overrides (`this session only` vs `always`).
class ContentClassificationCoordinator {
  final Ref _ref;
  StreamSubscription<ContentSignalEvent>? _sub;
  Timer? _stabilityTimer;
  bool _initialized = false;

  final ContentSessionTracker _tracker = ContentSessionTracker(
    stabilityMs: ContentSessionTracker.defaultStabilityMs,
  );
  String _lastSig = '';

  /// Ephemeral "This session only" overrides held purely in RAM and cleared on
  /// app switch / screen off / disable.
  final Map<String, String> _sessionOnlyOverrides = {};

  /// Latest privacy-safe override key seen for each package (kept in memory
  /// only for the "Not right? Change" UI).
  final Map<String, String> latestOverrideKeyByPackage = {};

  /// Latest classification summary per package for live debugging/UI hints.
  final Map<String, ContentClassificationResult> latestResultByPackage = {};

  ContentClassificationCoordinator(this._ref);

  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;

    final classifier = _ref.read(contentClassifierProvider);
    try {
      await classifier.loadFromAsset();
    } catch (_) {
      // Asset unavailable in isolated unit tests
    }

    await syncNativeRules();

    final bridge = _ref.read(accessibilityBridgeServiceProvider);
    _sub = bridge.contentSignalStream().listen(_handleSignal);
  }

  /// Syncs merged rules + focus-music option + persistent overrides to Kotlin.
  Future<void> syncNativeRules() async {
    final classifier = _ref.read(contentClassifierProvider);
    final db = _ref.read(localDbServiceProvider);
    final bridge = _ref.read(accessibilityBridgeServiceProvider);
    final notifPrefs = _ref.read(notificationPrefsProvider);

    classifier.setTreatFocusMusicAsDeepWork(
      notifPrefs.treatFocusMusicAsDeepWork,
    );

    final overrides = await db.getContentOverrides();
    await bridge.updateContentRules(
      keywordsJson: classifier.mergedNativeRulesJson ?? classifier.rawConfigJson,
      overrides: overrides,
    );
  }

  Future<void> _handleSignal(ContentSignalEvent signal) async {
    final notifPrefs = _ref.read(notificationPrefsProvider);
    final contentAllowed =
        notifPrefs.protectionEnabled && !notifPrefs.contentDetectionPaused;

    if (signal.isLifecycleFlush || !contentAllowed) {
      _stabilityTimer?.cancel();
      _lastSig = '';
      final closed = _tracker.closeActive(endTsMs: signal.timestampMs);
      await _persistCompletedSessions(closed);
      if (signal.signalType == 'app_switch' ||
          signal.signalType == 'screen_off' ||
          !contentAllowed) {
        _sessionOnlyOverrides.clear();
      }
      return;
    }

    final sig =
        '${signal.packageId}|${signal.source}|${signal.domain}|${signal.urlPath}|'
        '${signal.isShorts}|${signal.isLive}|${signal.title}|${signal.channel}|'
        '${signal.searchQuery}';
    if (sig == _lastSig) return;
    _lastSig = sig;

    final classifier = _ref.read(contentClassifierProvider);
    final db = _ref.read(localDbServiceProvider);
    final bridge = _ref.read(accessibilityBridgeServiceProvider);

    classifier.setTreatFocusMusicAsDeepWork(
      notifPrefs.treatFocusMusicAsDeepWork,
    );

    final persistentOverrides = await db.getContentOverrides();
    final combinedOverrides = <String, String>{
      ...persistentOverrides,
      ..._sessionOnlyOverrides,
    };

    final res = classifier.classify(
      packageId: signal.packageId,
      source: signal.source,
      title: signal.title,
      channel: signal.channel,
      urlOrDomain: signal.domain,
      urlPath: signal.urlPath,
      searchQuery: signal.searchQuery,
      categoryChip: signal.categoryChip,
      durationSeconds: signal.durationSeconds,
      isShorts: signal.isShorts,
      isLive: signal.isLive,
      hasPlaylist: signal.hasPlaylist,
      userOverrides: combinedOverrides,
    );

    if (res != null) {
      latestResultByPackage[signal.packageId] = res;
      if (res.overrideKey != null) {
        latestOverrideKeyByPackage[signal.packageId] = res.overrideKey!;
      }
    }

    await bridge.setActiveContentCategory(
      packageId: signal.packageId,
      categoryId: res?.category,
    );

    final closed = _tracker.ingest(
      packageId: signal.packageId,
      source: signal.source,
      tsMs: signal.timestampMs,
      classification: res,
    );
    await _persistCompletedSessions(closed);

    _scheduleStabilityPromotionTimer();
  }

  void _scheduleStabilityPromotionTimer() {
    _stabilityTimer?.cancel();
    if (!_tracker.hasPendingCandidate) return;
    _stabilityTimer = Timer(
      const Duration(milliseconds: ContentSessionTracker.defaultStabilityMs),
      () async {
        final completed = _tracker.checkStabilityTimeout(
          DateTime.now().millisecondsSinceEpoch,
        );
        await _persistCompletedSessions(completed);
      },
    );
  }

  /// Flushes any currently open stabilized segment on pause/shutdown/UI query.
  Future<void> flushNow([int? endTsMs]) async {
    _stabilityTimer?.cancel();
    final ts = endTsMs ?? DateTime.now().millisecondsSinceEpoch;
    final closed = _tracker.closeActive(endTsMs: ts);
    await _persistCompletedSessions(closed);
  }

  Future<void> _persistCompletedSessions(
    List<ContentSessionRecord> records,
  ) async {
    if (records.isEmpty) return;
    final db = _ref.read(localDbServiceProvider);
    for (final rec in records) {
      if (rec.durationMs < 1000) continue;
      final date = BudgetRulesService.dateKey(
        DateTime.fromMillisecondsSinceEpoch(rec.startTs),
      );
      await db.saveContentSession(
        date: date,
        packageId: rec.packageId,
        source: rec.source,
        domain: rec.domain,
        category: rec.category,
        contentType: rec.contentType,
        startTs: rec.startTs,
        endTs: rec.endTs,
        confidence: rec.confidence,
      );
    }
  }

  Future<void> saveOverride({
    required String overrideKey,
    required String categoryId,
    String? packageId,
    bool sessionOnly = false,
    int? sessionRowId,
  }) async {
    final db = _ref.read(localDbServiceProvider);
    final bridge = _ref.read(accessibilityBridgeServiceProvider);

    if (sessionOnly) {
      _sessionOnlyOverrides[overrideKey] = categoryId;
      if (sessionRowId != null) {
        await db.updateContentSessionCategory(sessionRowId, categoryId);
      }
      if (packageId != null) {
        await bridge.setActiveContentCategory(
          packageId: packageId,
          categoryId: categoryId,
        );
      }
      return;
    }

    await db.saveContentOverride(overrideKey, categoryId);
    if (sessionRowId != null) {
      await db.updateContentSessionCategory(sessionRowId, categoryId);
    }
    await syncNativeRules();
    if (packageId != null) {
      await bridge.setActiveContentCategory(
        packageId: packageId,
        categoryId: categoryId,
      );
    }
  }

  Future<void> deletePersistentOverride(String overrideKey) async {
    final db = _ref.read(localDbServiceProvider);
    await db.deleteContentOverride(overrideKey);
    await syncNativeRules();
  }

  void dispose() {
    _stabilityTimer?.cancel();
    _stabilityTimer = null;
    _sub?.cancel();
    _sub = null;
  }
}

final contentCoordinatorProvider = Provider<ContentClassificationCoordinator>(
  (ref) {
    final coordinator = ContentClassificationCoordinator(ref);
    ref.onDispose(coordinator.dispose);
    return coordinator;
  },
);

/// Syncs native 5-min pause escape hatch logs from `BlockOverlayManager`
/// into [NudgeNotifier] and SQLite `nudge_events`.
Future<void> syncNativePauseEvents(WidgetRef ref) async {
  final bridge = ref.read(accessibilityBridgeServiceProvider);
  final events = await bridge.consumePendingPauseEvents();
  if (events.isEmpty) return;
  final notifier = ref.read(nudgeProvider.notifier);
  for (final e in events) {
    await notifier.recordNudgeEvent(e);
  }
}
