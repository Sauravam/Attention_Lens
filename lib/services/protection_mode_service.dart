import 'package:shared_preferences/shared_preferences.dart';
import 'accessibility_bridge_service.dart';
import 'budget_rules_service.dart';

/// User-selectable operating mode controlling native Accessibility usage and
/// banking compatibility level.
enum OperatingMode {
  full(
    code: 'full',
    label: 'Full Protection',
    shortLabel: 'Full',
    description:
        'Live Accessibility shield + UsageStats + content-aware detection. Banking & UPI apps automatically trigger zero-inspection cool-down.',
  ),
  basic(
    code: 'basic',
    label: 'Basic Mode (No Accessibility)',
    shortLabel: 'Basic',
    description:
        'Uses UsageStats + fallback alerts and budget nudges without enabling the Accessibility service — maximum banking compatibility.',
  ),
  paymentSafe(
    code: 'payment_safe',
    label: 'Payment / Minimal Mode',
    shortLabel: 'Payment-safe',
    description:
        'Zero overlays and Accessibility paused so banking, UPI, and biometric flows never see active window observers. Usage tracking continues.',
  );

  final String code;
  final String label;
  final String shortLabel;
  final String description;

  const OperatingMode({
    required this.code,
    required this.label,
    required this.shortLabel,
    required this.description,
  });

  static OperatingMode fromCode(String? raw) {
    final norm = (raw ?? '').trim().toLowerCase();
    for (final m in values) {
      if (m.code == norm) return m;
    }
    return OperatingMode.full;
  }
}

class ProtectionAuditEntry {
  final int tsMs;
  final String date;
  final String feature;
  final String fromState;
  final String toState;
  final String source;
  final String? note;

  const ProtectionAuditEntry({
    required this.tsMs,
    required this.date,
    required this.feature,
    required this.fromState,
    required this.toState,
    required this.source,
    this.note,
  });
}

class ProtectionModeState {
  final OperatingMode mode;
  final OperatingMode previousBaseMode;
  final int paymentUntilMs;
  final int paymentUsedToday;
  final int maxPaymentPerDay;
  final String dateKey;
  final bool nativeAccessibilityActive;

  const ProtectionModeState({
    this.mode = OperatingMode.full,
    this.previousBaseMode = OperatingMode.full,
    this.paymentUntilMs = 0,
    this.paymentUsedToday = 0,
    this.maxPaymentPerDay = ProtectionModePolicy.maxPaymentUsesPerDay,
    this.dateKey = '',
    this.nativeAccessibilityActive = false,
  });

  bool get isPaymentModeActive => mode == OperatingMode.paymentSafe;

  bool get isTimedPaymentMode => isPaymentModeActive && paymentUntilMs > 0;

  int get paymentRemainingToday =>
      (maxPaymentPerDay - paymentUsedToday).clamp(0, maxPaymentPerDay);

  bool get isPaymentCapped => paymentUsedToday >= maxPaymentPerDay;

  bool isPaymentActiveAt(DateTime now) {
    if (mode != OperatingMode.paymentSafe) return false;
    return paymentUntilMs <= 0 || now.millisecondsSinceEpoch < paymentUntilMs;
  }

  Duration remainingPaymentDuration(DateTime now) {
    if (!isTimedPaymentMode) return Duration.zero;
    final diff = paymentUntilMs - now.millisecondsSinceEpoch;
    if (diff <= 0) return Duration.zero;
    return Duration(milliseconds: diff);
  }

  ProtectionModeState copyWith({
    OperatingMode? mode,
    OperatingMode? previousBaseMode,
    int? paymentUntilMs,
    int? paymentUsedToday,
    int? maxPaymentPerDay,
    String? dateKey,
    bool? nativeAccessibilityActive,
  }) =>
      ProtectionModeState(
        mode: mode ?? this.mode,
        previousBaseMode: previousBaseMode ?? this.previousBaseMode,
        paymentUntilMs: paymentUntilMs ?? this.paymentUntilMs,
        paymentUsedToday: paymentUsedToday ?? this.paymentUsedToday,
        maxPaymentPerDay: maxPaymentPerDay ?? this.maxPaymentPerDay,
        dateKey: dateKey ?? this.dateKey,
        nativeAccessibilityActive:
            nativeAccessibilityActive ?? this.nativeAccessibilityActive,
      );
}

class ProtectionModeTransitionResult {
  final bool allowed;
  final ProtectionModeState state;
  final ProtectionAuditEntry? auditEntry;
  final String? denialReason;

  const ProtectionModeTransitionResult({
    required this.allowed,
    required this.state,
    this.auditEntry,
    this.denialReason,
  });
}

/// Pure, unit-tested state machine for Attention Lens's 3 operating modes and
/// one-tap Payment mode (`<= 6/day`, `<= 15 min` each) synchronized with
/// native `PaymentModeManager.kt`.
class ProtectionModePolicy {
  ProtectionModePolicy._();

  static const int maxPaymentUsesPerDay = 6;
  static const int maxPaymentDurationMinutes = 15;
  static const int defaultPaymentDurationMinutes = 15;

  static const String kProtectionMode = 'protection_mode';
  static const String kPrePaymentMode = 'pre_payment_protection_mode';
  static const String kPaymentModeUntilMs = 'payment_mode_until_ms';
  static const String kPaymentUsedPrefix = 'payment_mode_used_';

  static String usedTodayKey(String dateKey) => '$kPaymentUsedPrefix$dateKey';

  static int? clampPaymentMinutes(int? durationMinutes) {
    if (durationMinutes == null || durationMinutes <= 0) return null;
    return durationMinutes.clamp(1, maxPaymentDurationMinutes);
  }

  /// Resolves expired timed Payment mode cleanly back to `previousBaseMode`.
  static ProtectionModeTransitionResult reconcileExpiry(
    ProtectionModeState current, {
    DateTime? now,
  }) {
    final currentTime = (now ?? DateTime.now()).toLocal();
    final today = BudgetRulesService.dateKey(currentTime);
    final dayChanged = current.dateKey.isNotEmpty && current.dateKey != today;
    final usedToday = dayChanged ? 0 : current.paymentUsedToday;

    var base = current.copyWith(
      dateKey: today,
      paymentUsedToday: usedToday,
    );

    if (base.mode == OperatingMode.paymentSafe &&
        base.paymentUntilMs > 0 &&
        currentTime.millisecondsSinceEpoch >= base.paymentUntilMs) {
      final restored = base.previousBaseMode == OperatingMode.paymentSafe
          ? OperatingMode.basic
          : base.previousBaseMode;
      base = base.copyWith(
        mode: restored,
        paymentUntilMs: 0,
      );
      return ProtectionModeTransitionResult(
        allowed: true,
        state: base,
        auditEntry: ProtectionAuditEntry(
          tsMs: currentTime.millisecondsSinceEpoch,
          date: today,
          feature: 'protection_mode',
          fromState: OperatingMode.paymentSafe.code,
          toState: restored.code,
          source: 'payment_timer_expired',
          note: 'Timed Payment mode auto-resumed to ${restored.label}',
        ),
      );
    }

    return ProtectionModeTransitionResult(allowed: true, state: base);
  }

  /// Activates one-tap Payment mode (`max 6/day`, `<= 15m` when timed).
  static ProtectionModeTransitionResult enablePaymentMode(
    ProtectionModeState current, {
    int? durationMinutes = defaultPaymentDurationMinutes,
    required DateTime now,
    String source = 'dashboard_toggle',
  }) {
    final currentTime = now.toLocal();
    final today = BudgetRulesService.dateKey(currentTime);
    final reconciled = reconcileExpiry(current, now: currentTime).state;

    if (!reconciled.isPaymentModeActive &&
        reconciled.paymentUsedToday >= maxPaymentUsesPerDay) {
      return ProtectionModeTransitionResult(
        allowed: false,
        state: reconciled,
        denialReason:
            'Daily Payment mode limit ($maxPaymentUsesPerDay/$maxPaymentUsesPerDay) reached today to prevent bypass.',
      );
    }

    final clampedMins = clampPaymentMinutes(durationMinutes);
    final untilMs = clampedMins != null
        ? currentTime.millisecondsSinceEpoch + clampedMins * 60000
        : 0;
    final nextUsed = reconciled.isPaymentModeActive
        ? reconciled.paymentUsedToday
        : reconciled.paymentUsedToday + 1;
    final prevBase = reconciled.mode != OperatingMode.paymentSafe
        ? reconciled.mode
        : reconciled.previousBaseMode;

    final nextState = reconciled.copyWith(
      mode: OperatingMode.paymentSafe,
      previousBaseMode: prevBase,
      paymentUntilMs: untilMs,
      paymentUsedToday: nextUsed,
      dateKey: today,
    );

    final audit = reconciled.isPaymentModeActive
        ? null
        : ProtectionAuditEntry(
            tsMs: currentTime.millisecondsSinceEpoch,
            date: today,
            feature: 'protection_mode',
            fromState: prevBase.code,
            toState: OperatingMode.paymentSafe.code,
            source: source,
            note: clampedMins != null
                ? 'Payment mode ON for ${clampedMins}m ($nextUsed/$maxPaymentUsesPerDay today)'
                : 'Payment mode ON ($nextUsed/$maxPaymentUsesPerDay today)',
          );

    return ProtectionModeTransitionResult(
      allowed: true,
      state: nextState,
      auditEntry: audit,
    );
  }

  static ProtectionModeTransitionResult disablePaymentMode(
    ProtectionModeState current, {
    required DateTime now,
    String source = 'dashboard_toggle',
  }) {
    final currentTime = now.toLocal();
    final today = BudgetRulesService.dateKey(currentTime);
    final reconciled = reconcileExpiry(current, now: currentTime).state;
    final target = reconciled.previousBaseMode == OperatingMode.paymentSafe
        ? OperatingMode.basic
        : reconciled.previousBaseMode;
    final wasPayment = reconciled.mode == OperatingMode.paymentSafe;

    final nextState = reconciled.copyWith(
      mode: target,
      paymentUntilMs: 0,
      dateKey: today,
    );

    return ProtectionModeTransitionResult(
      allowed: true,
      state: nextState,
      auditEntry: wasPayment
          ? ProtectionAuditEntry(
              tsMs: currentTime.millisecondsSinceEpoch,
              date: today,
              feature: 'protection_mode',
              fromState: OperatingMode.paymentSafe.code,
              toState: target.code,
              source: source,
              note: 'Exited Payment mode back to ${target.label}',
            )
          : null,
    );
  }

  static ProtectionModeTransitionResult setOperatingMode(
    ProtectionModeState current,
    OperatingMode target, {
    required DateTime now,
    String source = 'mode_selector',
  }) {
    if (target == OperatingMode.paymentSafe) {
      return enablePaymentMode(
        current,
        durationMinutes: null,
        now: now,
        source: source,
      );
    }

    final currentTime = now.toLocal();
    final today = BudgetRulesService.dateKey(currentTime);
    final reconciled = reconcileExpiry(current, now: currentTime).state;
    final prev = reconciled.mode;
    final nextState = reconciled.copyWith(
      mode: target,
      previousBaseMode: target,
      paymentUntilMs: 0,
      dateKey: today,
    );

    return ProtectionModeTransitionResult(
      allowed: true,
      state: nextState,
      auditEntry: prev != target
          ? ProtectionAuditEntry(
              tsMs: currentTime.millisecondsSinceEpoch,
              date: today,
              feature: 'protection_mode',
              fromState: prev.code,
              toState: target.code,
              source: source,
              note: 'Operating mode changed to ${target.label}',
            )
          : null,
    );
  }

  static ProtectionModeState readFromPrefs(
    SharedPreferences prefs, {
    DateTime? now,
    bool nativeAccessibilityActive = false,
  }) {
    final currentTime = (now ?? DateTime.now()).toLocal();
    final today = BudgetRulesService.dateKey(currentTime);
    final mode = OperatingMode.fromCode(prefs.getString(kProtectionMode));
    final prevRaw = prefs.getString(kPrePaymentMode);
    final prevBase = prevRaw != null
        ? OperatingMode.fromCode(prevRaw)
        : OperatingMode.full;
    final safePrev = prevBase == OperatingMode.paymentSafe
        ? OperatingMode.basic
        : prevBase;
    final untilMs = prefs.getInt(kPaymentModeUntilMs) ?? 0;
    final used = prefs.getInt(usedTodayKey(today)) ?? 0;

    final rawState = ProtectionModeState(
      mode: mode,
      previousBaseMode: safePrev,
      paymentUntilMs: untilMs,
      paymentUsedToday: used < 0 ? 0 : used,
      dateKey: today,
      nativeAccessibilityActive: nativeAccessibilityActive,
    );
    return reconcileExpiry(rawState, now: currentTime).state;
  }

  static Future<void> writeToPrefs(
    SharedPreferences prefs,
    ProtectionModeState state, {
    DateTime? now,
  }) async {
    final today = state.dateKey.isNotEmpty
        ? state.dateKey
        : BudgetRulesService.dateKey((now ?? DateTime.now()).toLocal());
    await prefs.setString(kProtectionMode, state.mode.code);
    await prefs.setString(kPrePaymentMode, state.previousBaseMode.code);
    await prefs.setInt(kPaymentModeUntilMs, state.paymentUntilMs);
    await prefs.setInt(usedTodayKey(today), state.paymentUsedToday);
  }

  /// Synchronizes Dart prefs cleanly with Kotlin [PaymentModeStatus].
  static ProtectionModeState mergeNativeStatus(
    ProtectionModeState local,
    PaymentModeStatus nativeStatus, {
    bool? nativeAccessibilityActive,
    DateTime? now,
  }) {
    final today = BudgetRulesService.dateKey((now ?? DateTime.now()).toLocal());
    final mode = OperatingMode.fromCode(nativeStatus.protectionMode);
    final prev = OperatingMode.fromCode(nativeStatus.previousMode);
    return local.copyWith(
      mode: mode,
      previousBaseMode:
          prev == OperatingMode.paymentSafe ? OperatingMode.basic : prev,
      paymentUntilMs: nativeStatus.untilMs,
      paymentUsedToday: nativeStatus.usedToday,
      maxPaymentPerDay: nativeStatus.maxPerDay,
      dateKey: today,
      nativeAccessibilityActive:
          nativeAccessibilityActive ?? local.nativeAccessibilityActive,
    );
  }

  /// Pure suppression check used by WorkManager & NudgeService to guarantee
  /// heads-up notifications / fullScreenIntents stay quiet during Payment mode
  /// or active native financial app cool-down.
  static bool shouldSuppressHeadsUpInPrefs(
    SharedPreferences? prefs, {
    DateTime? now,
  }) {
    if (prefs == null) return false;
    final state = readFromPrefs(prefs, now: now);
    return state.isPaymentActiveAt((now ?? DateTime.now()).toLocal());
  }

  static Future<bool> shouldSuppressHeadsUp({
    SharedPreferences? prefs,
    AccessibilityBridgeService? bridge,
    DateTime? now,
  }) async {
    if (shouldSuppressHeadsUpInPrefs(prefs, now: now)) return true;
    final b = bridge ?? AccessibilityBridgeService();
    try {
      final diag = await b.getCompatibilityDiagnostics();
      if (diag['isPaymentModeActive'] == true) return true;
      if (diag['financialCooldownActive'] == true) return true;
    } catch (_) {}
    return false;
  }
}
