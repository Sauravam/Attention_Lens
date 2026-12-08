import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/accessibility_bridge_service.dart';
import '../services/budget_rules_service.dart';
import '../services/enforcement_snapshot_service.dart';
import '../services/local_db_service.dart';
import '../services/protection_mode_service.dart';
import 'accessibility_provider.dart';
import 'timer_provider.dart' show sharedPreferencesProvider;

class ProtectionModeNotifier extends StateNotifier<ProtectionModeState> {
  final Ref _ref;
  final SharedPreferences _prefs;
  final LocalDbService _db;
  final AccessibilityBridgeService _bridge;

  ProtectionModeNotifier(
    this._ref,
    this._prefs,
    this._db,
    this._bridge,
  ) : super(ProtectionModePolicy.readFromPrefs(_prefs)) {
    Future.microtask(refreshFromNative);
  }

  Future<void> refreshFromNative({DateTime? now}) async {
    final current = (now ?? DateTime.now()).toLocal();
    final reconciled = ProtectionModePolicy.reconcileExpiry(state, now: current);
    if (reconciled.auditEntry != null) {
      await _recordAuditAndPersist(reconciled.state, reconciled.auditEntry!, current);
    }

    try {
      final nativeStatus = await _bridge.getPaymentModeStatus();
      final accActive = await _bridge.isEnabled();
      final merged = ProtectionModePolicy.mergeNativeStatus(
        reconciled.state,
        nativeStatus,
        nativeAccessibilityActive: accActive,
        now: current,
      );
      state = merged;
      await ProtectionModePolicy.writeToPrefs(_prefs, merged, now: current);
    } catch (_) {
      state = reconciled.state;
    }
  }

  Future<ProtectionModeTransitionResult> enablePaymentMode({
    int? durationMinutes = ProtectionModePolicy.defaultPaymentDurationMinutes,
    String source = 'dashboard_toggle',
    DateTime? now,
  }) async {
    final current = (now ?? DateTime.now()).toLocal();
    final result = ProtectionModePolicy.enablePaymentMode(
      state,
      durationMinutes: durationMinutes,
      now: current,
      source: source,
    );
    if (!result.allowed) {
      state = result.state;
      return result;
    }

    await ProtectionModePolicy.writeToPrefs(_prefs, result.state, now: current);
    try {
      final nativeStatus = await _bridge.enablePaymentMode(
        durationMinutes: durationMinutes,
        source: source,
      );
      final merged = ProtectionModePolicy.mergeNativeStatus(
        result.state,
        nativeStatus,
        nativeAccessibilityActive: false,
        now: current,
      );
      state = merged;
      await ProtectionModePolicy.writeToPrefs(_prefs, merged, now: current);
    } catch (_) {
      state = result.state;
    }

    if (result.auditEntry != null) {
      await _saveAudit(result.auditEntry!);
    }
    await _syncSnapshot(current);
    return ProtectionModeTransitionResult(
      allowed: true,
      state: state,
      auditEntry: result.auditEntry,
    );
  }

  Future<ProtectionModeTransitionResult> disablePaymentMode({
    String source = 'dashboard_toggle',
    DateTime? now,
  }) async {
    final current = (now ?? DateTime.now()).toLocal();
    final result = ProtectionModePolicy.disablePaymentMode(
      state,
      now: current,
      source: source,
    );

    await ProtectionModePolicy.writeToPrefs(_prefs, result.state, now: current);
    try {
      final nativeStatus = await _bridge.disablePaymentMode(source: source);
      final accEnabled = await _bridge.isEnabled();
      final merged = ProtectionModePolicy.mergeNativeStatus(
        result.state,
        nativeStatus,
        nativeAccessibilityActive: accEnabled,
        now: current,
      );
      state = merged;
      await ProtectionModePolicy.writeToPrefs(_prefs, merged, now: current);
    } catch (_) {
      state = result.state;
    }

    if (result.auditEntry != null) {
      await _saveAudit(result.auditEntry!);
    }
    await _syncSnapshot(current);
    return ProtectionModeTransitionResult(
      allowed: true,
      state: state,
      auditEntry: result.auditEntry,
    );
  }

  Future<ProtectionModeTransitionResult> setOperatingMode(
    OperatingMode target, {
    String source = 'mode_selector',
    DateTime? now,
  }) async {
    final current = (now ?? DateTime.now()).toLocal();
    final result = ProtectionModePolicy.setOperatingMode(
      state,
      target,
      now: current,
      source: source,
    );
    if (!result.allowed) {
      state = result.state;
      return result;
    }

    await ProtectionModePolicy.writeToPrefs(_prefs, result.state, now: current);
    try {
      final nativeStatus = await _bridge.setOperatingMode(
        target.code,
        source: source,
      );
      final accEnabled = await _bridge.isEnabled();
      final merged = ProtectionModePolicy.mergeNativeStatus(
        result.state,
        nativeStatus,
        nativeAccessibilityActive: accEnabled,
        now: current,
      );
      state = merged;
      await ProtectionModePolicy.writeToPrefs(_prefs, merged, now: current);
    } catch (_) {
      state = result.state;
    }

    if (result.auditEntry != null) {
      await _saveAudit(result.auditEntry!);
    }
    await _syncSnapshot(current);
    return ProtectionModeTransitionResult(
      allowed: true,
      state: state,
      auditEntry: result.auditEntry,
    );
  }

  Future<void> _recordAuditAndPersist(
    ProtectionModeState nextState,
    ProtectionAuditEntry entry,
    DateTime now,
  ) async {
    state = nextState;
    await ProtectionModePolicy.writeToPrefs(_prefs, nextState, now: now);
    await _saveAudit(entry);
  }

  Future<void> _saveAudit(ProtectionAuditEntry entry) async {
    try {
      await _db.saveProtectionEvent(
        tsMs: entry.tsMs,
        date: entry.date,
        feature: entry.feature,
        fromState: entry.fromState,
        toState: entry.toState,
        source: entry.source,
        note: entry.note,
      );
    } catch (_) {}
  }

  Future<void> _syncSnapshot(DateTime now) async {
    try {
      await EnforcementSnapshotService.buildAndSyncSnapshot(
        prefs: _prefs,
        db: _db,
        bridge: _bridge,
        now: now,
        uid: _prefs.getString(BudgetRulesService.kActiveBudgetUid),
      );
    } catch (_) {}
    _ref.invalidate(accessibilityEnabledProvider);
  }
}

final protectionModeProvider =
    StateNotifierProvider<ProtectionModeNotifier, ProtectionModeState>((ref) {
  return ProtectionModeNotifier(
    ref,
    ref.watch(sharedPreferencesProvider),
    ref.watch(localDbServiceProvider),
    ref.watch(accessibilityBridgeServiceProvider),
  );
});

final operatingModeProvider = Provider<OperatingMode>((ref) {
  return ref.watch(protectionModeProvider.select((s) => s.mode));
});
