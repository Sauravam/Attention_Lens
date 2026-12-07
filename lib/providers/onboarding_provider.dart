import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'accessibility_provider.dart';
import 'auth_provider.dart';
import 'timer_provider.dart' show sharedPreferencesProvider;

/// Pure-Dart storage and state resolver for per-UID onboarding progression.
///
/// Tracks:
/// - Permission onboarding step (`onboarding_perm_done_<uid>`)
/// - Accessibility Guard two-step flow (`onboarding_accessibility_step_<uid>`,
///   `onboarding_accessibility_done_<uid>`, `onboarding_accessibility_skipped_<uid>`)
/// - App categorization step (`onboarding_complete_<uid>`)
/// - Single-claim migration from legacy global `onboarding_complete`
class OnboardingService {
  const OnboardingService._();

  static const String kLegacyOnboardingComplete = 'onboarding_complete';
  static const String kLegacyOwnerUid = 'onboarding_legacy_owner_uid';
  static const String kLegacyConsent = 'accessibility_consent_given';

  static String permDoneKey(String uid) => 'onboarding_perm_done_$uid';
  static String accStepKey(String uid) => 'onboarding_accessibility_step_$uid';
  static String accDoneKey(String uid) => 'onboarding_accessibility_done_$uid';
  static String accSkippedKey(String uid) =>
      'onboarding_accessibility_skipped_$uid';
  static String consentKey(String uid) => 'accessibility_consent_given_$uid';
  static String completeKey(String uid) => 'onboarding_complete_$uid';
  static String allowedDoneKey(String uid) => 'onboarding_allowed_done_$uid';

  /// Resolve onboarding state for [uid], migrating at most one returning
  /// pre-v1.2 account cleanly while isolating any new/second UIDs.
  static Future<OnboardingState> resolveForUser({
    required SharedPreferences prefs,
    required String? uid,
    required bool accessibilityEnabled,
  }) async {
    if (uid == null || uid.isEmpty) {
      return const OnboardingState.unauthenticated();
    }

    // Migrate legacy single-user install at most once for the first signed-in UID.
    final legacyDone = prefs.getBool(kLegacyOnboardingComplete) ?? false;
    final legacyOwner = prefs.getString(kLegacyOwnerUid);
    if (legacyDone && legacyOwner == null && prefs.getBool(completeKey(uid)) == null) {
      await prefs.setString(kLegacyOwnerUid, uid);
      await prefs.setBool(permDoneKey(uid), true);
      await prefs.setBool(completeKey(uid), true);
      await prefs.setBool(allowedDoneKey(uid), true);
      if (accessibilityEnabled) {
        await prefs.setBool(accDoneKey(uid), true);
        await prefs.setInt(accStepKey(uid), 2);
      } else {
        // Show Accessibility Guard once for returning v1.0/v1.1 users who
        // never completed or skipped the guard flow.
        await prefs.setBool(accDoneKey(uid), false);
        await prefs.setInt(accStepKey(uid), 1);
      }
    }

    final permDone = prefs.getBool(permDoneKey(uid)) ?? false;
    final accStep = (prefs.getInt(accStepKey(uid)) ?? 1).clamp(1, 2);
    final accDone = prefs.getBool(accDoneKey(uid)) ?? false;
    final accSkipped = prefs.getBool(accSkippedKey(uid)) ?? false;
    final consentGiven =
        prefs.getBool(consentKey(uid)) ?? (prefs.getBool(kLegacyConsent) ?? accessibilityEnabled);
    final categorizeDone = prefs.getBool(completeKey(uid)) ?? false;
    final storedAllowedDone = prefs.getBool(allowedDoneKey(uid));
    final allowedAppsDone = storedAllowedDone ??
        (categorizeDone
            ? () {
                prefs.setBool(allowedDoneKey(uid), true);
                return true;
              }()
            : false);

    return OnboardingState(
      isLoading: false,
      uid: uid,
      permDone: permDone,
      accessibilityStep: accStep,
      accessibilityDone: accDone,
      accessibilitySkipped: accSkipped,
      consentGiven: consentGiven,
      categorizeDone: categorizeDone,
      allowedAppsDone: allowedAppsDone,
    );
  }
}

class OnboardingState {
  final bool isLoading;
  final String? uid;
  final bool permDone;
  final int accessibilityStep; // 1 or 2
  final bool accessibilityDone;
  final bool accessibilitySkipped;
  final bool consentGiven;
  final bool categorizeDone;
  final bool allowedAppsDone;

  const OnboardingState({
    required this.isLoading,
    this.uid,
    this.permDone = false,
    this.accessibilityStep = 1,
    this.accessibilityDone = false,
    this.accessibilitySkipped = false,
    this.consentGiven = false,
    this.categorizeDone = false,
    this.allowedAppsDone = false,
  });

  const OnboardingState.loading()
      : isLoading = true,
        uid = null,
        permDone = false,
        accessibilityStep = 1,
        accessibilityDone = false,
        accessibilitySkipped = false,
        consentGiven = false,
        categorizeDone = false,
        allowedAppsDone = false;

  const OnboardingState.unauthenticated()
      : isLoading = false,
        uid = null,
        permDone = false,
        accessibilityStep = 1,
        accessibilityDone = false,
        accessibilitySkipped = false,
        consentGiven = false,
        categorizeDone = false,
        allowedAppsDone = false;

  bool get isFullyOnboarded =>
      permDone && accessibilityDone && categorizeDone && allowedAppsDone;

  OnboardingState copyWith({
    bool? isLoading,
    String? uid,
    bool? permDone,
    int? accessibilityStep,
    bool? accessibilityDone,
    bool? accessibilitySkipped,
    bool? consentGiven,
    bool? categorizeDone,
    bool? allowedAppsDone,
  }) {
    return OnboardingState(
      isLoading: isLoading ?? this.isLoading,
      uid: uid ?? this.uid,
      permDone: permDone ?? this.permDone,
      accessibilityStep: accessibilityStep ?? this.accessibilityStep,
      accessibilityDone: accessibilityDone ?? this.accessibilityDone,
      accessibilitySkipped: accessibilitySkipped ?? this.accessibilitySkipped,
      consentGiven: consentGiven ?? this.consentGiven,
      categorizeDone: categorizeDone ?? this.categorizeDone,
      allowedAppsDone: allowedAppsDone ?? this.allowedAppsDone,
    );
  }
}

class OnboardingNotifier extends StateNotifier<OnboardingState> {
  final SharedPreferences _prefs;
  final Future<bool> Function() _checkAccessibility;
  String? _activeUid;

  OnboardingNotifier(
    this._prefs, {
    required this._checkAccessibility,
    String? initialUid,
  })  : _activeUid = initialUid,
        super(const OnboardingState.loading()) {
    _hydrate(initialUid);
  }

  Future<void> syncUser(String? uid) async {
    if (uid == _activeUid && !state.isLoading) return;
    _activeUid = uid;
    await _hydrate(uid);
  }

  Future<void> refresh() => _hydrate(_activeUid);

  Future<void> _hydrate(String? uid) async {
    if (uid == null || uid.isEmpty) {
      state = const OnboardingState.unauthenticated();
      return;
    }
    state = state.copyWith(isLoading: true, uid: uid);
    bool accEnabled = false;
    try {
      accEnabled = await _checkAccessibility();
    } catch (_) {
      accEnabled = false;
    }
    final resolved = await OnboardingService.resolveForUser(
      prefs: _prefs,
      uid: uid,
      accessibilityEnabled: accEnabled,
    );
    if (_activeUid == uid) {
      state = resolved;
    }
  }

  Future<void> completePermissions() async {
    final uid = _activeUid;
    if (uid == null) return;
    await _prefs.setBool(OnboardingService.permDoneKey(uid), true);
    state = state.copyWith(permDone: true);
  }

  Future<void> setConsent(bool value) async {
    final uid = _activeUid;
    await _prefs.setBool(OnboardingService.kLegacyConsent, value);
    if (uid != null) {
      await _prefs.setBool(OnboardingService.consentKey(uid), value);
    }
    state = state.copyWith(consentGiven: value);
  }

  Future<void> setAccessibilityStep(int step) async {
    final uid = _activeUid;
    final clamped = step.clamp(1, 2);
    if (uid != null) {
      await _prefs.setInt(OnboardingService.accStepKey(uid), clamped);
    }
    state = state.copyWith(accessibilityStep: clamped);
  }

  Future<void> completeAccessibility({required bool skipped}) async {
    final uid = _activeUid;
    if (uid == null) return;
    await _prefs.setInt(OnboardingService.accStepKey(uid), 2);
    await _prefs.setBool(OnboardingService.accDoneKey(uid), true);
    await _prefs.setBool(OnboardingService.accSkippedKey(uid), skipped);
    state = state.copyWith(
      accessibilityStep: 2,
      accessibilityDone: true,
      accessibilitySkipped: skipped,
    );
  }

  Future<void> completeCategorize() async {
    final uid = _activeUid;
    if (uid == null) return;
    final nextAllowedDone = _prefs.getBool(OnboardingService.allowedDoneKey(uid)) ?? false;
    await _prefs.setBool(OnboardingService.allowedDoneKey(uid), nextAllowedDone);
    await _prefs.setBool(OnboardingService.completeKey(uid), true);
    await _prefs.setBool(OnboardingService.kLegacyOnboardingComplete, true);
    if (_prefs.getString(OnboardingService.kLegacyOwnerUid) == null) {
      await _prefs.setString(OnboardingService.kLegacyOwnerUid, uid);
    }
    state = state.copyWith(categorizeDone: true, allowedAppsDone: nextAllowedDone);
  }

  Future<void> completeAllowedApps() async {
    final uid = _activeUid;
    if (uid == null) return;
    await _prefs.setBool(OnboardingService.allowedDoneKey(uid), true);
    state = state.copyWith(allowedAppsDone: true);
  }
}

final onboardingProvider =
    StateNotifierProvider<OnboardingNotifier, OnboardingState>((ref) {
  final prefs = ref.watch(sharedPreferencesProvider);
  final bridge = ref.watch(accessibilityBridgeServiceProvider);
  final authUser = ref.read(authStateProvider).valueOrNull;

  final notifier = OnboardingNotifier(
    prefs,
    checkAccessibility: bridge.isEnabled,
    initialUid: authUser?.uid,
  );
  ref.listen<AsyncValue>(authStateProvider, (_, next) {
    notifier.syncUser(next.valueOrNull?.uid);
  });
  return notifier;
});
