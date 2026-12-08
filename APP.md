# Attention Lens — Technical Architecture & System Report

> [!NOTE]
> Every claim in this document is grounded in the actual source code, configuration files, training scripts, and evaluation outputs in the [Attention_Lens](file:///home/saurav/Documents/Attention_Lens) repository.

------

## 1. System Overview & Core Features

### 1.1 Problem Statement

Attention Lens addresses the challenge of **unregulated digital attention expenditure** among smartphone users. Rather than relying solely on punitive screen-time blockers, it reconceptualises daily attention as a finite, allocatable budget — analogous to personal finance. Users set category-level "attention budgets," receive real-time feedback on consumption via a banking-metaphor UI, and are nudged through escalating interventions powered by on-device machine learning.

As described in [pubspec.yaml](file:///home/saurav/Documents/Attention_Lens/pubspec.yaml#L2):

> *"Attention Lens — A digital wellbeing app that treats your daily attention like a budget."*

### 1.2 Implemented User-Facing Features

| #    | Feature                                                      | Screen / Component                                           | Key Source File(s)                                           |
| ---- | ------------------------------------------------------------ | ------------------------------------------------------------ | ------------------------------------------------------------ |
| 1    | **Authentication** (Email/Password + Google Sign-In)         | `LoginScreen`                                                | [login_screen.dart](file:///home/saurav/Documents/Attention_Lens/lib/screens/login/login_screen.dart), [auth_repository.dart](file:///home/saurav/Documents/Attention_Lens/lib/repositories/auth_repository.dart), [auth_provider.dart](file:///home/saurav/Documents/Attention_Lens/lib/providers/auth_provider.dart) |
| 2    | **Permission Onboarding** (UsageStats, Notifications, Overlay, Battery Optimisation) | `PermissionScreen`                                           | [permission_screen.dart](file:///home/saurav/Documents/Attention_Lens/lib/screens/onboarding/permission_screen.dart), [permission_provider.dart](file:///home/saurav/Documents/Attention_Lens/lib/providers/permission_provider.dart) |
| 3    | **App Categorization Onboarding** (manual category assignment UI) | `CategorizeAppsScreen`                                       | [categorize_apps_screen.dart](file:///home/saurav/Documents/Attention_Lens/lib/screens/onboarding/categorize_apps_screen.dart) |
| 4    | **Dashboard** — Remaining balance hero, burn rate badge, digital wallet cards, 24h area chart, AI Insight card, outlier toggle | `DashboardScreen`                                            | [dashboard_screen.dart](file:///home/saurav/Documents/Attention_Lens/lib/screens/dashboard/dashboard_screen.dart) |
| 5    | **Statement** — Bank-statement-style transaction ledger (Today + Yesterday), per-app time entries with signed +/− amounts | `StatementScreen`                                            | [statement_screen.dart](file:///home/saurav/Documents/Attention_Lens/lib/screens/statement/statement_screen.dart) |
| 6    | **Focus Timer** — Pomodoro-style sessions with 15/25/45/60-min presets, category tagging, wall-clock persistence, completion notification | `TimerScreen`                                                | [timer_screen.dart](file:///home/saurav/Documents/Attention_Lens/lib/screens/timer/timer_screen.dart), [timer_provider.dart](file:///home/saurav/Documents/Attention_Lens/lib/providers/timer_provider.dart) |
| 7    | **Insights** — Weekly bar chart (7-day trend), category progress bars, top apps today | `InsightsScreen`                                             | [insights_screen.dart](file:///home/saurav/Documents/Attention_Lens/lib/screens/insights/insights_screen.dart), [insights_provider.dart](file:///home/saurav/Documents/Attention_Lens/lib/providers/insights_provider.dart) |
| 8    | **Budget Planner** — Category-level slider allocation, segmented donut ring, used/limit display, weekend mode toggle, "Commit Budget" CTA | `BudgetPlannerScreen`                                        | [budget_planner_screen.dart](file:///home/saurav/Documents/Attention_Lens/lib/screens/budget/budget_planner_screen.dart), [budget_provider.dart](file:///home/saurav/Documents/Attention_Lens/lib/providers/budget_provider.dart) |
| 9    | **Soft Nudges** (80% threshold SnackBar) + **Budget Overdrawn Interventions** (system-safe native overlay + Accessibility gate + Focus redirect + `NudgeScreen`) | `NudgeScreen`, `BudgetAlertOverlay`, `BlockOverlayManager` | [nudge_screen.dart](file:///home/saurav/Documents/Attention_Lens/lib/screens/nudges/nudge_screen.dart), [budget_alert_overlay.dart](file:///home/saurav/Documents/Attention_Lens/lib/widgets/budget_alert_overlay.dart), [BlockOverlayManager.kt](file:///home/saurav/Documents/Attention_Lens/android/app/src/main/kotlin/com/attentionlens/attention_lens/BlockOverlayManager.kt), [nudge_provider.dart](file:///home/saurav/Documents/Attention_Lens/lib/providers/nudge_provider.dart) |
| 10   | **Equivalent Activity Mapping** — Maps overspend time to real-world alternatives ("In that time you could have walked 1km") | `EquivalentActivityService`                                  | [equivalent_activity_service.dart](file:///home/saurav/Documents/Attention_Lens/lib/services/equivalent_activity_service.dart) |
| 11   | **Settings Hub, Allowed Apps & Banking Compatibility** — Launcher-visible Allowed Apps manager (defaults, Financial/UPI editable section, system locks, suggestions, Focus-only & Daily Allowance modes, anti-bypass cooldown/midnight rules, presets, bulk Undo), 3 operating modes (`Full`, `Basic`, `Payment-safe`), 15m Payment Mode toggle (6/day cap), `"Trouble opening banking/UPI apps?"` troubleshooter & redacted exporter, theme toggle, account, notification prefs, local JSON export/import | `AllowedAppsScreen`, `CompatibilityTroubleshooterScreen`, `SettingsScreen`, `PermissionsProtectionScreen` | [allowed_apps_screen.dart](file:///home/saurav/Documents/Attention_Lens/lib/screens/settings/allowed_apps_screen.dart), [compatibility_troubleshooter_screen.dart](file:///home/saurav/Documents/Attention_Lens/lib/screens/settings/compatibility_troubleshooter_screen.dart), [protection_mode_service.dart](file:///home/saurav/Documents/Attention_Lens/lib/services/protection_mode_service.dart), [financial_apps_service.dart](file:///home/saurav/Documents/Attention_Lens/lib/services/financial_apps_service.dart) |

> [!NOTE]
> A previously prototyped Parental Controls module (mock child profiles, lockdown windows, and extension requests) was intentionally removed from scope to keep the codebase focused on solo-user digital wellbeing.

### 1.3 Five-Category Taxonomy

The system classifies every installed app into exactly one of five attention categories (defined in [auto_categorization_service.dart](file:///home/saurav/Documents/Attention_Lens/lib/services/auto_categorization_service.dart#L31-L37)):

| Index | ID              | Display Name  | Semantic Meaning                                 |
| ----- | --------------- | ------------- | ------------------------------------------------ |
| 0     | `deep_work`     | Deep Work     | Productive, focused work (Notion, Slack, Office) |
| 1     | `social`        | Social        | Social media and messaging (Instagram, WhatsApp) |
| 2     | `learning`      | Learning      | Educational content (Duolingo, Coursera)         |
| 3     | `entertainment` | Entertainment | Passive consumption (YouTube, Netflix, Spotify)  |
| 4     | `utility`       | Utility       | System/tool apps (Gmail, Maps, Settings)         |

------

## 2. Technology Stack & Frameworks

### 2.1 Flutter / Dart

| Component   | Version    | Source                                                       |
| ----------- | ---------- | ------------------------------------------------------------ |
| Dart SDK    | `^3.12.0`  | [pubspec.yaml#L7](file:///home/saurav/Documents/Attention_Lens/pubspec.yaml#L7) |
| App version | `1.0.42+1` | [pubspec.yaml#L4](file:///home/saurav/Documents/Attention_Lens/pubspec.yaml#L4) |

### 2.2 State Management

| Package               | Version  | Role                     |
| --------------------- | -------- | ------------------------ |
| `flutter_riverpod`    | `^2.6.1` | Primary state management |

The app uses `StateNotifier`, `AsyncNotifier`, `FutureProvider.family`, `StreamProvider`, and `Provider` patterns throughout. Key state classes: `CategoriesNotifier`, `ActiveBudgetNotifier`, `TimerNotifier`, `NudgeNotifier`, `UsagePermissionNotifier`, `OutlierNotifier`, `ProtectionModeNotifier`, `PermissionProtectionNotifier`.

### 2.3 Navigation

| Package     | Version   |
| ----------- | --------- |
| `go_router` | `^15.1.2` |

The routing architecture (in [app_router.dart](file:///home/saurav/Documents/Attention_Lens/lib/router/app_router.dart)) uses a `ShellRoute` for the 5-tab bottom navigation and standalone `GoRoute` entries for push-only screens. A global `redirect` guard bridges auth state and usage permission state via a custom `_RouterNotifier` that listens to both Riverpod providers.

### 2.4 Cloud Backend (Firebase)

| Service        | Package         | Version   |
| -------------- | --------------- | --------- |
| Firebase Core  | `firebase_core` | `^3.15.2` |
| Firebase Auth  | `firebase_auth` | `^5.7.0`  |
| Google Sign-In | `google_sign_in`| `^6.3.0`  |

Firebase project ID: `attention-lens` (from [firebase.json](file:///home/saurav/Documents/Attention_Lens/firebase.json)).

### 2.5 On-Device AI & Storage

| Package              | Version   | Role                                                |
| -------------------- | --------- | --------------------------------------------------- |
| `tflite_flutter`     | `^0.11.0` | TensorFlow Lite interpreter for on-device inference |
| `sqflite`            | `^2.3.3`  | Local SQLite database (30-day usage + corrections)  |
| `shared_preferences` | `^2.3.4`  | Budget allocations, timer state, weekend mode       |

### 2.6 Background Processing & Notifications

| Package                        | Version   | Role                                         |
| ------------------------------ | --------- | -------------------------------------------- |
| `workmanager`                  | `^0.6.0`  | 15-minute periodic background task           |
| `flutter_local_notifications`  | `^18.0.1` | Soft/hard nudge notification channels        |
| `system_alert_window`          | `^2.0.11` | Draw-over-other-apps overlay for hard nudges |
| `disable_battery_optimization` | `^1.1.2`  | OEM battery kill prevention                  |

### 2.7 UI & Visualisation

| Package        | Version   | Role                                 |
| -------------- | --------- | ------------------------------------ |
| `fl_chart`     | `^0.70.2` | Area charts, bar charts              |
| `google_fonts` | `^6.2.1`  | Space Grotesk typography             |
| `flutter_svg`  | `^2.3.0`  | SVG logo rendering                   |
| `intl`         | `^0.19.0` | Date/time formatting                 |

### 2.8 Native Android Configuration

| Component               | Value                              | Source                                                       |
| ----------------------- | ---------------------------------- | ------------------------------------------------------------ |
| Application ID          | `com.attentionlens.attention_lens` | [build.gradle.kts](file:///home/saurav/Documents/Attention_Lens/android/app/build.gradle.kts#L11) |
| Compile SDK             | Flutter default                    | [build.gradle.kts](file:///home/saurav/Documents/Attention_Lens/android/app/build.gradle.kts#L12) |
| Java/Kotlin target      | JVM 17                             | [build.gradle.kts](file:///home/saurav/Documents/Attention_Lens/android/app/build.gradle.kts#L18-L19) |
| Kotlin version          | `2.3.20`                           | [settings.gradle.kts](file:///home/saurav/Documents/Attention_Lens/android/settings.gradle.kts#L26) |
| Android Gradle Plugin   | `8.7.3`                            | [settings.gradle.kts](file:///home/saurav/Documents/Attention_Lens/android/settings.gradle.kts#L22) |
| Google Services plugin  | `4.3.15`                           | [settings.gradle.kts](file:///home/saurav/Documents/Attention_Lens/android/settings.gradle.kts#L24) |
| Core library desugaring | `1.2.2`                            | [build.gradle.kts](file:///home/saurav/Documents/Attention_Lens/android/app/build.gradle.kts#L56) |

**Android Permissions** (from [AndroidManifest.xml](file:///home/saurav/Documents/Attention_Lens/android/app/src/main/AndroidManifest.xml)):

- `PACKAGE_USAGE_STATS` — `UsageStatsManager` daily, hourly, and `queryEvents` multi-window tracking
- `POST_NOTIFICATIONS` — Android 13+ notification delivery across focus, pre-exhaustion, habit prevention, coach, and active-monitor channels
- `SYSTEM_ALERT_WINDOW` — Tier-2 native `TYPE_APPLICATION_OVERLAY` ("Draw Over Other Apps") fallback drawn by `AttentionMonitorService` (`BlockOverlayManager`) when Accessibility is off
- `USE_FULL_SCREEN_INTENT` — Tier-3 high-priority `CHANNEL_BUDGET_OVERRUN` full-screen fallback notification when neither Accessibility nor Overlay permission is granted
- `SCHEDULE_EXACT_ALARM` — Exact `AlarmManager` scheduling for 5-min pre-exhaustion alerts, 10-min habit prevention alerts, and completion coaching check-ins (falls back to inexact `setAndAllowWhileIdle` if denied/revoked)
- `RECEIVE_BOOT_COMPLETED` — Reschedules exact alarms, WorkManager tasks, and `AttentionMonitorService` after reboot and clock/date/timezone changes (`TIME_SET`, `TIMEZONE_CHANGED`, `DATE_CHANGED`) via `BootRescheduleReceiver`
- `WAKE_LOCK` — Background task execution
- `INTERNET` — Firebase Auth/Firestore
- `FOREGROUND_SERVICE` & `FOREGROUND_SERVICE_SPECIAL_USE` — WorkManager and `AttentionMonitorService` (`foregroundServiceType="specialUse"` for `targetSdk = 36`)
- `WRITE_EXTERNAL_STORAGE` (`android:maxSdkVersion="28"`) — Public `Downloads` export only on Android 9 and below; Android 10+ uses Scoped Storage `MediaStore.Downloads` without broad storage permissions
- `BIND_ACCESSIBILITY_SERVICE` (on `AttentionAccessibilityService`) — Tier-1 primary overdrawn enforcement via `TYPE_ACCESSIBILITY_OVERLAY`, multi-window bounds inspection, and privacy-filtered YouTube/browser content signals

------

## 3. System Architecture & Data Flow

### 3.1 Layered Architecture

The application follows a **four-layer architecture** with a native Android bridge:

1. **UI Layer** — 14 screens + 15 reusable widgets with an accessible Neubrutalist design system ([theme/](file:///home/saurav/Documents/Attention_Lens/lib/theme/), bundled Space Grotesk TTFs in `assets/fonts/`), responsive down to `240dp` split-screen multi-window widths (`resizeableActivity="true"`), including the two-step [AccessibilityGuardScreen](file:///home/saurav/Documents/Attention_Lens/lib/screens/onboarding/accessibility_guard_screen.dart) onboarding flow, unified [PermissionsProtectionScreen](file:///home/saurav/Documents/Attention_Lens/lib/screens/settings/permissions_protection_screen.dart), live auto-suggested confirmation queue in [CategorizeAppsScreen](file:///home/saurav/Documents/Attention_Lens/lib/screens/onboarding/categorize_apps_screen.dart), `-1m`/`+1m` fine budget steppers (`0m` min) and opaque pinned bars in [BudgetPlannerScreen](file:///home/saurav/Documents/Attention_Lens/lib/screens/budget/budget_planner_screen.dart), `"Allowed Apps"` allowlist manager in [SettingsScreen](file:///home/saurav/Documents/Attention_Lens/lib/screens/settings/settings_screen.dart), `"Guard Interventions"` metrics in [InsightsScreen](file:///home/saurav/Documents/Attention_Lens/lib/screens/insights/insights_screen.dart), and [ExportImportFlow](file:///home/saurav/Documents/Attention_Lens/lib/widgets/export_import_dialogs.dart) sheets
2. **State Management Layer** — 13 Riverpod provider modules mediating between UI, storage, routing guards ([onboardingProvider](file:///home/saurav/Documents/Attention_Lens/lib/providers/onboarding_provider.dart), [PermissionProtectionNotifier](file:///home/saurav/Documents/Attention_Lens/lib/providers/permission_provider.dart), `_RouterNotifier`), and native channels
3. **Service / Repository Layer** — 22 services handling budget rules (`draft` vs `committed` state model), [overdrawn_presentation_coordinator.dart](file:///home/saurav/Documents/Attention_Lens/lib/services/overdrawn_presentation_coordinator.dart), [permission_guidance.dart](file:///home/saurav/Documents/Attention_Lens/lib/services/permission_guidance.dart), `EnforcementSnapshotService` (unified native rule + usage + suggestion snapshot & >10m heartbeat self-heal), `ExportService` (v2.0.0 JSON built in `compute()` + v1->v2 migration), pre-exhaustion projection, `SuggestionEngine`, habit detection, completion coaching, usage overlap deduplication, content classification, ML inference, local storage, and notification delivery; 5 repository classes (`AuthRepository` is actively wired for Firebase Auth)
4. **Native Bridge** — Kotlin `MainActivity` exposing five `MethodChannel`s (`com.attentionlens/usage_stats`, `com.attentionlens/timer`, `com.attentionlens/alarms`, `com.attentionlens/accessibility`, `com.attentionlens/export`) and two `EventChannel`s (`com.attentionlens/accessibility_events`, `com.attentionlens/permission_events`), plus [OverdrawnDecisionEngine.kt](file:///home/saurav/Documents/Attention_Lens/android/app/src/main/kotlin/com/attentionlens/attention_lens/OverdrawnDecisionEngine.kt), [BlockOverlaySpec.kt](file:///home/saurav/Documents/Attention_Lens/android/app/src/main/kotlin/com/attentionlens/attention_lens/BlockOverlaySpec.kt), [NativeSnapshotStore.kt](file:///home/saurav/Documents/Attention_Lens/android/app/src/main/kotlin/com/attentionlens/attention_lens/NativeSnapshotStore.kt), [ExportStorageHelper.kt](file:///home/saurav/Documents/Attention_Lens/android/app/src/main/kotlin/com/attentionlens/attention_lens/ExportStorageHelper.kt), `AttentionAccessibilityService`, `BlockOverlayManager`, `AttentionMonitorService`, `AlarmHelper`, `ExactAlarmReceiver`, `BootRescheduleReceiver`, `NotificationActionReceiver`, `UsageOverlapHelper`, and `NativeContentRules`; SQLite via `sqflite` (DB v5 with WAL + covering indexes)
5. **Background Pipeline** — Event-driven native Accessibility enforcement + `AttentionMonitorService` 2s interactive polling (when Accessibility is OFF), backed by a 15-minute WorkManager safety net that refreshes usage, rebuilds `native_enforcement_snapshot_v1`, self-heals stopped monitor services, and fires backup overdrawn alerts

### 3.1.1 Onboarding Gate & Accessibility Guard Flow (v1.2)

- **Strict Per-UID Route Ordering (`app_router.dart` / `resolveRouterRedirect`)**:
  `Login / Sign-up → PermissionScreen → AccessibilityGuardScreen (Step 1: Disclosure + Consent → Step 2: Android Settings or "Skip for now (overlay-only mode)") → CategorizeAppsScreen → AllowedAppsScreen (onboarding review step) → Dashboard`.
- **Persistence & Anti-Bypass**: Step `1` vs `2` and completion flags are persisted per Firebase UID (`onboarding_perm_done_<uid>`, `onboarding_accessibility_step_<uid>`, `onboarding_accessibility_done_<uid>`, `onboarding_complete_<uid>`, `onboarding_allowed_done_<uid>`, `onboarding_legacy_owner_uid`); returning pre-v1.5 users who already finished `CategorizeAppsScreen` migrate cleanly without forced re-onboarding; `PopScope(canPop: false)` prevents back-button skipping and GoRouter redirects block deep-link bypasses.
- **Migration & Live Re-check**: Pre-v1.2 installs migrate cleanly for the first returning user (showing Accessibility Guard once if the OS service is disabled); secondary accounts on the same device always get a fresh onboarding flow. `DashboardScreen` re-checks `accessibilityEnabledProvider` on launch and resume and displays a non-blocking `"Accessibility Guard is off"` re-enable banner when disabled.

### 3.1.2 Budget State Model & Daily Lock (v1.2–v1.3)

- **Explicit Draft vs Committed State (`BudgetRulesService` / `BudgetSnapshot`)**:
  Draft allocations (`budget_allocations_v1_<uid>`) and committed allocations (`budget_committed_allocations_v1_<uid>`) are stored separately per UID, anchored by a strict `YYYY-MM-DD` local calendar date (`committedForDate`). `minCategoryMinutes = 0` (with `-1m`/`+1m` stepper buttons alongside 5-min sliders) enables immediate `0m` and `1m` test budgets.
- **Effective Budget Choice**: Both Dart enforcement (`BudgetRulesService.effectiveAllocations`) and native Kotlin enforcement use today's **committed** budget if Today is locked (`committedForDate == todayLocal`), otherwise the current **draft** (falling back to defaults if none set). This ensures edits made before tapping Commit still protect the user immediately.
- **Lock Invariant**: Today is locked **if and only if** `!isLoading && committedForDate == todayLocal` (`_strictDatePattern` rejects corrupt/empty/stale values). `BudgetPlannerScreen` renders a neutral loading bar until hydration completes, requires an explicit `"Commit Today's Budget?"` confirmation dialog before locking, keeps Tomorrow pre-commit independent, and ensures imported backups restore into `draft` without auto-locking Today unless both `budget_committed_today == true` and `committed_for_date == todayLocal`.

### 3.1.3 Native "Budget Overdrawn" Enforcement & 3-Tier Overlay Architecture (v1.3)

To guarantee that overdrawn overlays appear immediately and reliably over **any** overdrawn app even when Flutter/Attention Lens is killed or swiped from Recents:

1. **Single Enforced Category Constant**: `OverdrawnDecisionEngine.overdrawnEnforcedCategories` (Kotlin) & `BudgetRulesService.overdrawnEnforcedCategories` (Dart) both hold `{'social', 'entertainment', 'utility'}`:
   - `social` & `entertainment`: overdrawn whenever `spent >= limit` (including `budget == 0m`, which counts as overdrawn immediately on open).
   - `utility`: overdrawn whenever `spent >= limit` **and** `budget > 0` (no block if user gave Utility `0m`).
   - `deep_work` & `learning`: goal-type categories — exceeding them is positive and **never** produces an overdrawn screen.
2. **Any-App Coverage via Unified Native Snapshot (`EnforcementSnapshotService`)**: Every budget change, usage sync, WorkManager cycle, resume, and user categorization (`user_correction`, TFLite, heuristic, keyword) atomically writes `native_enforcement_snapshot_v1` (effective budgets, synced spend, resolved package→category map, allowlist, coaching lines, unfinished goals, pause state) into `FlutterSharedPreferences` and triggers `AttentionAccessibilityService.requestReevaluate()`. Unmapped packages fall back inside `OverdrawnDecisionEngine.fallbackCategoryForPackage()`.
3. **3-Tier Native Overlay Fallback Chain (`BlockOverlayManager` + Kotlin Services)**:
   - **Tier 1 (Primary)**: `AttentionAccessibilityService` listens to window/content events (280ms debounce for app panes, 0ms instant dismiss on Home/Launcher/SystemUI/Settings/Keyguard/Dialer/IME/Permission dialogs) and renders `BlockOverlayManager` directly with `WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY` (bundled `SpaceGrotesk-Regular.ttf` / `SpaceGrotesk-Bold.ttf`, no `SYSTEM_ALERT_WINDOW` required, no Flutter engine needed). Supports multi-window split-screen & PiP partial bounds cleanly.
   - **Tier 2 (Overlay Fallback when Accessibility OFF)**: `AttentionMonitorService` runs an interactive-only 2-second loop using `UsageStatsManager.queryEvents()` (`ACTIVITY_RESUMED`) + `LiveSpendAccumulator` and draws `BlockOverlayManager` via `TYPE_APPLICATION_OVERLAY` (`SYSTEM_ALERT_WINDOW`) + bundled Space Grotesk UI when Accessibility is off/revoked.
   - **Tier 3 (Notification Fallback when both Permissions OFF)**: `AttentionMonitorService` fires an `Importance.MAX` `CHANNEL_BUDGET_OVERRUN` full-screen-intent notification with **Go Home** / **Start 25m Deep Work** / **Start 25m Learning** actions (`NotificationActionReceiver`).
4. **Content-Level 2-Second Grace Window**: For YouTube and supported browsers (`contentCapablePackages`), `OverdrawnDecisionEngine` waits up to `CONTENT_GRACE_WINDOW_MS = 2000L` for `ActiveWindowRegistry` content classification so educational/deep-work videos/articles are never blocked when Entertainment is overdrawn, falling back to app category if unresolved after 2s.
5. **Live Foreground Second-by-Second Ticker & Midnight Self-Heal**: Both `AttentionAccessibilityService` (5s screen-on ticker) and `AttentionMonitorService` (2s poll) increment `LiveSpendAccumulator` monotonically per active non-exempt category (deduplicating split-screen apps in the same category), catching `spent >= limit` mid-session without waiting for lagged `UsageStatsManager` buckets. Stale snapshots or clock/date rollovers (`TIME_SET`/`DATE_CHANGED`/midnight) reset live counters and re-sync via `EnforcementSnapshotService.selfHealIfStale`.
6. **Audit Telemetry**: Every native overlay impression & outcome (`went_home`, `started_focus`, `paused`, `left_app`) appends an `overdrawn_overlay` event to `pending_pause_events_json`, synced into SQLite `nudge_events` (`package_id`, `duration_seconds`), exported in v2.0.0 `nudge_events[]`, and summarized on the **Insights → Guard Interventions** card.

### 3.1.4 Native Overlay Redesign, Self-Window Safety & Presentation Coordination (v1.4)

- **Pure-Kotlin Layout & Copy Spec ([BlockOverlaySpec.kt](file:///home/saurav/Documents/Attention_Lens/android/app/src/main/kotlin/com/attentionlens/attention_lens/BlockOverlaySpec.kt)) & Renderer ([BlockOverlayManager.kt](file:///home/saurav/Documents/Attention_Lens/android/app/src/main/kotlin/com/attentionlens/attention_lens/BlockOverlayManager.kt))**:
  - Replaces the edge-clipped dark box with an `89%` dark scrim + single centered scrollable card (`min(92% usable width, 420dp)`), safe `WindowInsets` (`systemBars() | displayCutout()`, `LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES`), `>= 48dp` interactive targets (`Go Home` `50dp`), present-tense budget summary (`"You're X min over your Y min <Category> budget."`), dual **Start 25-min Deep Work** / **Start 25-min Learning** buttons when both goals are incomplete, integrated pause hold-fill frame, 130ms fade-in, parked view hierarchy reuse, and Back key intercept triggering `Go Home`.
- **Android System Dialog & Self-Protection (`OverdrawnDecisionEngine`)**: Exempts Android framework dialogs (`package == "android"` for ANR/chooser dialogs), DocumentsUI (`com.android.documentsui`, `com.google.android.documentsui`), downloads UI, autofill, credential, and biometric prompts, and skips floating popups while `Attention Lens` itself occupies `>= 80%` fullscreen (preserving enforcement for true split-screen distraction panes).
- **Idempotent Overdrawn Presentation & Deep-Link Repair ([overdrawn_presentation_coordinator.dart](file:///home/saurav/Documents/Attention_Lens/lib/services/overdrawn_presentation_coordinator.dart))**: Deduplicates `(dateKey, categoryId, eventId)` across foreground dialogs, WorkManager notification taps, and `/nudge/hard` intents (`OverdrawnPresentationCoordinator.normalizeRoutePath` eliminates the pre-v1.4 `GoException: no routes for location: /nudge/hard`), using `NudgeScreen` live stats without continuous pulse/blur overhead.

### 3.1.5 Zero-Polling Permission Architecture & Unified Protection Screen (v1.4)

- **Event-Driven Updates**: Replaces UI `Timer.periodic` permission pollers with native Android `ContentObserver` notifications (`ENABLED_ACCESSIBILITY_SERVICES`, `ACCESSIBILITY_ENABLED`, `AppOpsManager` changes, and `Activity.onResume`) pushed over `EventChannel("com.attentionlens/permission_events")` plus Flutter `WidgetsBindingObserver` resume checks debounced cleanly (`180ms` via `DebouncedAction`).
- **Cached Off-UI Bundle & Package-Scoped Intents ([MainActivity.kt](file:///home/saurav/Documents/Attention_Lens/android/app/src/main/kotlin/com/attentionlens/attention_lens/MainActivity.kt))**: `getPermissionBundle` executes on a background executor and caches results for `500ms`; Android settings intents scope cleanly via `package:<appId>` for Usage Access, Draw Over Apps, Exact Alarms, Battery Optimization, and App Info.
- **Android 13+ Restricted Settings & OEM Guidance ([permission_guidance.dart](file:///home/saurav/Documents/Attention_Lens/lib/services/permission_guidance.dart), [permissions_protection_screen.dart](file:///home/saurav/Documents/Attention_Lens/lib/screens/settings/permissions_protection_screen.dart))**: Detects sideloaded installers on API 33+ and surfaces `RestrictedSettingsCard` (1-tap **Open App Info** with `⋮ → Allow restricted settings` steps), `CollapsibleOemHintCard` vendor steps, auto-advancing Accessibility Step 2 -> Categorize Apps on live `ContentObserver` enable, and Dashboard `"Accessibility Guard is off"` deep link to `/settings/permissions-protection`.

### 3.1.6 Performance Foundation, Semantic Tokens & Focus Timer Polish (v1.4)

- **Fonts, Database & Isolate Offloading**: Bundles Space Grotesk TTFs locally in `assets/fonts/` (`GoogleFonts.config.allowRuntimeFetching = false`), upgrades SQLite to **v6** (`PRAGMA journal_mode=WAL`, covering indexes on `daily_app_usage`, `nudge_events`, and `allowed_apps`), debounces slider snapshot pushes (`250ms`), paginates `StatementScreen` (`50` entries + Load More), defers secondary startup services past first frame, caches native `EnforcementSnapshot` JSON by revision, and splits release APKs per ABI with R8/shrinkResources (`27.7–35.9 MB` vs `121.5 MB` unsplit profile).
- **UI Readability & Focus Timer Geometry**: Paired opaque semantic WCAG AA tokens (`AppColors`), `opaqueSurface` shadows (`NeubrutalistDecorations`), `RepaintBoundary` ring isolation + `1 Hz` `Timer` tick (`TimerNotifier.syncClockFromTimestamp()`), single-row horizontal `48dp` preset chips, and pinned opaque header/footer bars in `BudgetPlannerScreen` (`NumberFormat('#,##0')`, `>= 12sp` captions).

### 3.1.7 Allowed Apps: Complete Enumeration, Smart Defaults & Anti-Bypass Policy (v1.5)

- **Definitions**:
  - **Allowed app**: an app that Attention Lens never blocks or covers with the overdrawn overlay, regardless of its category budget. By default its time still counts in Statement, Insights, and budgets (so analytics remain honest); each app offers a `"Don't count toward budget"` toggle (default OFF) that excludes its minutes from budget/overdrawn limit tallies while keeping Statement/Insights accurate.
  - **System essentials (`source = 'system'`, locked)**: immutable, non-removable entries displaying a lock icon and human-readable reason: Attention Lens, Phone/Dialer & InCallUI (including dynamic default Dialer role), Emergency/SOS & Safety Hub, Core Android SystemUI / Settings / PermissionController, Launcher/Home (including default Home role), IME Keyboards, Contacts, SMS/default Messaging role, Clock/Alarm, Camera, Calculator, Maps/Navigation, and UPI/Banking apps.
  - **Browsers exempt caveat**: Default browsers are identified cleanly in role metadata (`isDefaultBrowser`) without being system-locked, ensuring browser content detection (`youtube.com`, `reddit.com`, etc.) cannot be bypassed via web navigation.
- **Play-Store Compliant Native Enumeration (`AndroidManifest.xml` `<queries>` + `InstalledAppInspector.kt`)**:
  - Declares `<queries>` for `ACTION_MAIN / CATEGORY_LAUNCHER` plus `ACTION_VIEW / BROWSABLE` (`http` and `https`), avoiding the Play-restricted `QUERY_ALL_PACKAGES` permission.
  - Queries both primary-user `PackageManager.queryIntentActivities` and multi-profile `LauncherApps.getProfiles()` / `LauncherApps.getActivityList()` (Personal + exposed Work / Dual / Clone profiles), deduplicated cleanly by `(packageId, userSerial)` (`appKey` = `<package>` or `<package>#u<serial>`), returning label, `osCategory`, `isSystem`, `installTimeMs`, `lastTimeUsedMs`, work-profile flag, and live OS role flags (`TelecomManager`, `Telephony.Sms`, `ACTION_VIEW`, `CATEGORY_HOME`).
  - Loads downscaled `96x96` PNG app icons lazily per visible row via batched MethodChannel (`getAppIconsBatch`), cached natively on disk (`cache/app_icons_v1/`) and in Flutter's bounded LRU RAM cache (`InstalledIconCache`, max `140` entries). Refreshes automatically on resume, pull-to-refresh, and `BroadcastReceiver` (`ACTION_PACKAGE_ADDED`/`REMOVED`/`REPLACED` streamed over `com.attentionlens/package_events`).
  - Verify live launcher count on any Android device via:
    `adb shell cmd package query-activities -a android.intent.action.MAIN -c android.intent.category.LAUNCHER | grep "packageName=" | sort -u | wc -l`.
- **Smart Pre-Populated Defaults & Suggestions (`assets/allowed_defaults.json`, `AllowedAppsService`)**:
  - Versioned on-device JSON (`allowed_defaults_version`) covering `communication`, `safety`, `navigation`, `finance_upi`, `health`, `utilities`, and `education` including Indian UPI/rail/telecom apps and OEM variants (Samsung, Xiaomi/HyperOS, Oppo/Realme, Vivo, OnePlus, Pixel, Motorola).
  - Applies defaults ONLY to packages installed on the device, NEVER overriding prior user removals (`allowed_user_removed_v1`), removes entries upon uninstall while restoring previous rules if reinstalled within `30 days` (`allowed_app_history`), and emits a one-time batched prompt when new unknown apps appear.
  - Ranks evidence-based suggestions (Focus-session participation, high daily use in `deep_work`/`learning`/`utility`, zero overdrawn involvement), suppressing dismissed suggestions for `30 days`.
- **Anti-Bypass Rule (`AllowedAppsPolicy`)**:
  - Single constant `kEnforcedCooldownCategories = {'social', 'entertainment'}` & `kUnlockedAllowCooldown = Duration(minutes: 15)`:
    - Allowing a `social` or `entertainment` app shows a confirmation dialog explaining why and sets `effective_from` to **next local midnight (`00:00:00`)** if today's budget is committed, or `+15 min` cooldown if unlocked.
    - Allowing `utility`, `learning`, or `deep_work` takes effect immediately (`effective_from = 0`); removing any non-system app always takes effect immediately.
  - Pushed into `NativeSnapshotStore` (`allowedRules` + standalone `allowed_rules_snapshot_v1` fallback for midnight boundary evaluation), honoring `effective_from`, `focus_only` (live `flutter.focus_timer_running` + `end_ts`), and `daily_allowance_minutes` (live per-package `LiveSpendAccumulator` counters). Never exposes an `"Allow"` action inside the Overdrawn overlay itself.

### 3.2 End-to-End Data Flow

```mermaid
flowchart TD
    subgraph Android["Android Native Layer"]
        USM["UsageStatsManager<br/>(PACKAGE_USAGE_STATS)"]
        MC["MethodChannel<br/>'com.attentionlens/usage_stats'"]
        TIMER_MC["MethodChannel<br/>'com.attentionlens/timer'"]
    end

    subgraph Flutter["Flutter Service Layer"]
        UTS["UsageTrackingService<br/>fetchTodayUsage()"]
        ACS["AutoCategorizationService<br/>TFLite + Heuristics"]
        BCS["BudgetService<br/>attributeLogs()"]
        RPS["RiskPredictionService<br/>EMA Engine"]
        NS["NudgeService<br/>Notification Channels"]
        HNOS["HardNudgeOverlayService<br/>SYSTEM_ALERT_WINDOW"]
    end

    subgraph Storage["On-Device Storage"]
        SQLite["SQLite (attention_lens.db)<br/>daily_usage + app_category_corrections"]
        SP["SharedPreferences<br/>budgets + timer state"]
    end

    subgraph Cloud["Cloud Auth (Firebase)"]
        FA["Firebase Auth<br/>(AuthRepository)"]
    end

    subgraph Background["Background Worker (Isolate)"]
        WM["WorkManager<br/>15-min periodic task"]
    end

    subgraph UI["UI Layer (Riverpod Providers)"]
        DASH["DashboardScreen<br/>Wallet Cards + Area Chart"]
        STMT["StatementScreen<br/>Transaction Ledger"]
        INSGT["InsightsScreen<br/>Weekly Charts"]
        ALERT["BudgetAlertOverlay<br/>Hard Nudge"]
    end

    USM -->|"queryUsageStats()"| MC
    MC -->|"getAppUsage / getHourlyBuckets"| UTS
    UTS -->|"List of UsageLog"| ACS
    ACS -->|"CategorySuggestion<br/>(User → TFLite → Heuristic → Keyword)"| BCS
    BCS -->|"Map categoryId → minutes"| RPS
    RPS -->|"RiskPrediction<br/>(EMA baseline vs projected)"| NS
    NS -->|"hard / soft nudge"| ALERT
    RPS -->|"HIGH risk"| HNOS

    ACS -.->|"290 KB quantized model + vocab"| TFLite["TFLite Model<br/>categorizer.tflite"]
    ACS -.->|"user corrections"| SQLite
    RPS -.->|"30-day history"| SQLite
    UTS -->|"saveDailyUsage()"| SQLite

    WM -->|"runs _runUsageSyncTask()"| MC
    WM -->|"reads corrections"| SQLite
    WM -->|"runs predict()"| RPS
    WM -->|"fires notification"| NS

    UTS --> DASH
    UTS --> STMT
    SQLite --> INSGT
    SP --> DASH
```

### 3.3 Background Sync Pipeline

The `BackgroundWorker` class ([background_worker.dart](file:///home/saurav/Documents/Attention_Lens/lib/services/background_worker.dart)) registers a `@pragma('vm:entry-point')` top-level function `callbackDispatcher()` that runs in a separate Dart isolate via WorkManager as a 15-minute reconciliation & self-heal safety net alongside continuous native monitoring. The 8-step pipeline:

1. **Read usage** from `UsageStatsManager` via `MethodChannel`
2. **Read hourly buckets** for burn-rate computation
3. **Load corrections** from SQLite for package → category mapping (`pkgToCat`)
4. **Persist** category, hourly, and per-app attribution totals to SQLite
5. **Compute burn rate** from 2-hour rolling window of hourly buckets
6. **Resolve effective budgets & sync native snapshot**: uses `BudgetRulesService.effectiveAllocations` (committed if locked today, else draft/defaults) and updates `native_enforcement_snapshot_v1` via `EnforcementSnapshotService`
7. **Run EMA risk engine** per category (for contextual coaching hints) and self-heal `AttentionMonitorService` if stopped while enabled
8. **Backup overdrawn alerts**: fires `budget_overrun` heads-up notifications directly from `BudgetRulesService.isCategoryOverdrawn(spent >= limit)` without EMA risk gates or 30s Flutter popup collisions (native `BlockOverlayManager` handles on-screen overlays).

------

## 4. AI/ML Models & Predictive Algorithms

### 4.1 Model 1: Compact On-Device Neural Text Classifier (`categorizer.tflite`)

| Property                 | Value                                                        |
| ------------------------ | ------------------------------------------------------------ |
| **File path**            | [assets/models/categorizer.tflite](file:///home/saurav/Documents/Attention_Lens/assets/models/categorizer.tflite) (`297,400` bytes / `290.43 KB`) |
| **Vocabulary**           | [assets/models/vocab.txt](file:///home/saurav/Documents/Attention_Lens/assets/models/vocab.txt) (`5,771` lines) |
| **Integration class**    | `AutoCategorizationService` in [auto_categorization_service.dart](file:///home/saurav/Documents/Attention_Lens/lib/services/auto_categorization_service.dart) |
| **Architecture**         | `Embedding(5771, 48, mask_zero=True)` → parallel `GlobalAveragePooling1D` (masked) + `Conv1D(48, k=3, relu) → GlobalMaxPooling1D` → `Concatenate(96)` → `Dense(48, relu)` → `Dense(5)` + calibrated Softmax ($T = 1.1892$) |
| **Input tensor**         | `[1, 16]` — `int32` (token IDs from `"$appName $packageId"`, padded/truncated to `16`) |
| **Output tensor**        | `[1, 5]` — `float32` calibrated softmax probabilities per category |
| **Confidence threshold** | `0.60` (empirically verified via calibration curve; below this, falls through to heuristics) |
| **Tokenization**         | Exact Python/Dart parity (`[\s_\-\.]+` split + CamelCase/digit & 2-way/affix compound fallback); `[PAD]=0, [UNK]=1, [CLS]=2, [SEP]=3` |
| **Ops & Execution**      | On-device via `tflite_flutter ^0.11.0`, `TFLITE_BUILTINS` only (`0` Select-TF ops), dynamic-range quantized |
| **Inference latency**    | `0.0098 ms` mean (`0.0199 ms` p95) on x86_64 CPU; singleton interpreter cached after init |

> [!NOTE]
> Rather than bundling a ~25 MB MobileBERT model (which requires WordPiece subword tokenization, ~30k vocab, and 3 input tensors), Attention Lens uses this purpose-built compact CNN+Pooling classifier that matches the exact `[1, 16]` `int32` → `[1, 5]` `float32` contract in under `0.3 MB`.

#### 4.1.1 Fallback Decision Chain (`v1.4`, `categorizer_version = 2`)

`AutoCategorizationService.suggest()` ([auto_categorization_service.dart](file:///home/saurav/Documents/Attention_Lens/lib/services/auto_categorization_service.dart)) executes an upgraded **seven-tier decision chain** (benchmark details in [docs/categorization_report.md](file:///home/saurav/Documents/Attention_Lens/docs/categorization_report.md)) and runs a version-gated background reconciliation pass that re-evaluates stale auto-categorizations while strictly preserving every `user_correction`:

| Priority | Source            | Confidence             | Description                                                  |
| -------- | ----------------- | ---------------------- | ------------------------------------------------------------ |
| 1        | `user_correction` | `1.00`                 | SQLite `app_category_corrections` table — manual choices/confirmations always win |
| 2        | `curated_db`      | `0.96`                 | Bundled [assets/app_category_db.json](file:///home/saurav/Documents/Attention_Lens/assets/app_category_db.json) (`1,170` unique global + Indian Play Store apps; shared natively with `OverdrawnDecisionEngine`) |
| 3        | `os_category`     | `0.86`                 | Android `ApplicationInfo.category` (API 26+) via `com.attentionlens/usage_stats` (`GAME`/`AUDIO`/`VIDEO` → `entertainment`, `SOCIAL` → `social`, `PRODUCTIVITY` → `deep_work`, `NEWS` → `learning`, `MAPS`/`IMAGE`/`ACCESSIBILITY` → `utility`) |
| 4        | `tflite`          | `>= 0.65` (`Δ >= 0.15`) | Calibrated on-device TFLite softmax with top-1 minus top-2 probability margin gate |
| 5        | `heuristic`       | `0.85`                 | Longest-first tightened package prefixes (broad OEM catch-alls `com.samsung.android`, `com.miui`, `com.oneplus` removed) |
| 6        | `keyword`         | `0.60–0.68`            | Multi-word phrases (`\b...\b`) followed by whole-word tokens (eliminates `italki`, `Clockify`, `Codecademy`, `Google Play Books` substring collisions) |
| 7        | `null`            | —                      | Surfaced at top of [CategorizeAppsScreen](file:///home/saurav/Documents/Attention_Lens/lib/screens/onboarding/categorize_apps_screen.dart) with source/confidence badges & `"Confirm All Suggested"` bulk confirmation (defaults to `utility` in rollups) |

### 4.2 Model 2: EMA-Based Behavioural Risk Prediction Engine

| Property                 | Value                                                        |
| ------------------------ | ------------------------------------------------------------ |
| **Implementation**       | `RiskPredictionService` in [risk_prediction_service.dart](file:///home/saurav/Documents/Attention_Lens/lib/services/risk_prediction_service.dart) |
| **Algorithm**            | Exponential Moving Average (EMA) with day-of-week filtering  |
| **EMA decay factor**     | $\alpha = 0.85$ ([line 37](file:///home/saurav/Documents/Attention_Lens/lib/services/risk_prediction_service.dart#L37)) |
| **History window**       | 30-day rolling window from SQLite                            |
| **Cold-start threshold** | Minimum 3 same-day-of-week data points ([line 41](file:///home/saurav/Documents/Attention_Lens/lib/services/risk_prediction_service.dart#L41)) |
| **Cache TTL**            | 30 minutes ([line 45](file:///home/saurav/Documents/Attention_Lens/lib/services/risk_prediction_service.dart#L45)) |
| **Execution**            | 100% on-device (pure Dart computation over SQLite data)      |

#### 4.2.1 EMA Calculation

The EMA baseline is computed by `_computeEma()` ([lines 178–192](file:///home/saurav/Documents/Attention_Lens/lib/services/risk_prediction_service.dart#L178-L192)):

$$\text{EMA} = \frac{\sum_{i=0}^{n-1} v_i \cdot \alpha^i}{\sum_{i=0}^{n-1} \alpha^i}$$

where $v_i$ is the minutes spent on day $i$ (0 = most recent), and $\alpha = 0.85$. Rows are filtered by:

- Same `day_of_week` (Monday usage only compared to Mondays)
- `is_outlier = 0` (sick days, travel excluded)

#### 4.2.2 Risk Scoring

The projected end-of-day total is computed as:

$$\text{projected} = \text{spentMinutes} + \text{burnRate} \times \text{hoursRemaining}$$

The risk score $r = \text{projected} / \text{EMA baseline}$ maps to ([lines 126–167](file:///home/saurav/Documents/Attention_Lens/lib/services/risk_prediction_service.dart#L126-L167)):

| Risk Score $r$      | Level    | Action                      |
| ------------------- | -------- | --------------------------- |
| $r < 0.80$          | `null`   | No nudge                    |
| $0.80 \leq r < 1.0$ | `low`    | Informational card          |
| $1.0 \leq r < 1.3$  | `medium` | Soft nudge                  |
| $r \geq 1.3$        | `high`   | Hard nudge + system overlay |

#### 4.2.3 Cold-Start Fallback

When fewer than 3 historical data points exist for the current day-of-week, `_burnRateFallback()` ([lines 247–298](file:///home/saurav/Documents/Attention_Lens/lib/services/risk_prediction_service.dart#L247-L298)) uses projected-to-budget percentage:

| Projected % of Budget | Risk Level |
| --------------------- | ---------- |
| ≥ 150%                | `high`     |
| ≥ 100%                | `medium`   |
| ≥ 70% (spent)         | `low`      |
| < 70%                 | `null`     |

### 4.3 Burn Rate Computation

Computed in two locations:

1. **Foreground**: `BudgetService.computeBurnRate()` ([budget_service.dart#L40-L47](file:///home/saurav/Documents/Attention_Lens/lib/services/budget_service.dart#L40-L47)) — total spent / hours elapsed
2. **Background**: `_runUsageSyncTask()` ([background_worker.dart#L117-L129](file:///home/saurav/Documents/Attention_Lens/lib/services/background_worker.dart#L117-L129)) — 2-hour lookback window from hourly buckets

### 4.4 Selective Nudge Targeting & Overdrawn Categories

Limit-type enforcement is governed by a single source-of-truth constant (`BudgetRulesService.overdrawnEnforcedCategories` / `OverdrawnDecisionEngine.overdrawnEnforcedCategories`):

```dart
static const Set<String> overdrawnEnforcedCategories = {
  'social',
  'entertainment',
  'utility',
};
```

- `social` and `entertainment` enforce for any budget `>= 0` (`0m` triggers immediately; `spent >= limit`).
- `utility` enforces at `spent >= limit` only when the user set a positive budget (`budget > 0`).
- `deep_work` and `learning` are goal-type categories and never trigger blocking interruptions.

------

## 5. Data Schema & Privacy Architecture

### 5.1 SQLite Schema (On-Device, DB Version 6)

**Table `daily_usage`**:

| Column          | Type                       | Description                |
| --------------- | -------------------------- | -------------------------- |
| `id`            | INTEGER PK AUTOINCREMENT   | Row ID                     |
| `date`          | TEXT NOT NULL              | ISO-8601 date (YYYY-MM-DD) |
| `category`      | TEXT NOT NULL              | Snake_case category ID     |
| `minutes_spent` | INTEGER NOT NULL DEFAULT 0 | Minutes in this category   |
| `day_of_week`   | INTEGER NOT NULL           | 1 (Mon) – 7 (Sun)          |
| `is_outlier`    | INTEGER NOT NULL DEFAULT 0 | 1 = excluded from EMA/habits |
|                 | UNIQUE(`date`, `category`) | Preserves `is_outlier` on upsert |

**Indexes**:
- `idx_usage_dow_cat` on (`day_of_week`, `category`) — optimises EMA queries
- `idx_usage_date` on (`date`) — optimises today's sync lookup

**Table `app_category_corrections`**:

| Column         | Type             | Description            |
| -------------- | ---------------- | ---------------------- |
| `package_id`   | TEXT PRIMARY KEY | Android package name   |
| `category`     | TEXT NOT NULL    | User-assigned category |
| `corrected_at` | TEXT NOT NULL    | ISO-8601 timestamp     |

**Tables added in v1.1 (`_dbVersion = 2`)**:

| Table | Key Columns | Purpose |
| --- | --- | --- |
| `suggestion_history` | `id` PK, `category`, `suggestion_id`, `shown_at`, `user_action` | Non-repeating (last `N >= 5`) & feedback-weighted `SuggestionEngine` history (`idx_suggestion_cat_shown`) |
| `hourly_usage` | `id` PK, `date`, `hour`, `category`, `package_id`, `minutes`, `UNIQUE(date, hour, category, package_id)` | Hourly usage buckets powering 4-of-7 habit detection (`idx_hourly_date_hour`) |
| `content_sessions` | `id` PK, `date`, `package_id`, `source`, `domain`, `category`, `start_ts`, `end_ts`, `confidence` | Debounced content-level classification minutes without storing raw titles/full URLs (`idx_content_date_pkg`) |
| `content_overrides` | `override_key` PK, `category`, `updated_at` | User `"Not right? Change"` overrides keyed by domain or SHA-256 `channel:<sha256>` hash |
| `focus_sessions` | `id` PK, `date`, `category`, `minutes`, `completed_at` | Additive Focus Timer completion log (`idx_focus_date_cat`) |
| `nudge_events` | `id` PK, `trigger`, `category_id`, `overspend_minutes`, `severity`, `equivalent_activity`, `delivered_at`, `user_action` | Persisted nudge and 5-min block-escape (`paused_5m`) audit trail |

**Tables & Columns added in v1.2 (`_dbVersion = 3`, `_onUpgrade` preserves existing v1/v2 data)**:

| Table | Key Columns | Purpose |
| --- | --- | --- |
| `focus_sessions` (extended) | `+ start_ts`, `+ end_ts`, `+ planned_minutes`, `+ completed` | Complete Focus Timer planned/actual session bounds |
| `nudge_events` (extended) | `+ risk_level`, `+ reasoning_text`, `+ suggestion_id` | Links nudges back to EMA risk severity and suggested action |
| `suggestion_history` (extended) | `+ suggestion_text` | Self-contained suggestion prompt phrasing |
| `daily_app_usage` | `id` PK, `date`, `package_id`, `app_name`, `category`, `category_source`, `confidence`, `minutes_spent`, `is_content_split`, `split_summary`, `last_used_at` | Longitudinal per-app attribution source, confidence, and content-split records (`UNIQUE(date, package_id, category)`) |
| `daily_budget_snapshots` | `date` PK, `committed`, `weekend_mode`, `allocations_json`, `committed_at`, `updated_at` | Preserves what budget applied on each historical calendar day |
| `risk_predictions_log` | `id` PK, `date`, `category`, `risk_level`, `risk_score`, `cold_start_fallback`, `projected_minutes`, `baseline_minutes`, `budget_minutes`, `burn_rate_mph`, `reasoning_text`, `driving_factor`, `suggestion_id`, `suggestion_text`, `predicted_at` | Longitudinal AI risk & suggestion audit history (`idx_risk_pred_date`) |

**Columns added in v1.3 (`_dbVersion = 4`, `_ensureV4Columns` via `_onUpgrade`)**:

| Table | Key Columns | Purpose |
| --- | --- | --- |
| `nudge_events` (extended) | `+ package_id`, `+ duration_seconds` | Tracks the exact offending app package and overlay duration (seconds) for every native `overdrawn_overlay` intervention (`went_home`, `started_focus`, `paused`, `left_app`) |

**Indexes added in v1.4 (`_dbVersion = 5`, `_ensureV5Indexes` via `_onUpgrade`)**:
- Covering WAL indexes on `daily_app_usage`, `nudge_events`, `daily_usage`, and `hourly_usage`.

**Tables added in v1.5 (`_dbVersion = 6`, `_createV6Tables` via `_onUpgrade` + legacy migration)**:

| Table | Key Columns | Purpose |
| --- | --- | --- |
| `allowed_apps` | `package_id` PK, `mode`, `source`, `reason`, `exclude_from_budget`, `daily_allowance_minutes`, `focus_only`, `effective_from`, `created_at`, `updated_at` | Rich Allowed Apps rules (`always`, `focus_only`, `daily_allowance`) migrated safely from legacy `enforcement_exempt_packages_v1` |
| `allowed_app_history` | All `allowed_apps` columns + `user_removed`, `removed_at_ms` | Enables 30-day automatic restore upon app reinstall without overriding explicit user removals |
| `allowed_suggestion_dismissals` | `package_id` PK, `dismissed_at_ms` | Enforces 30-day cooldown after dismissing a smart Allowed Apps suggestion |

### 5.1.1 Local-AI Export Schema `2.0.0` & Android Downloads Storage

- **Schema specification**: [docs/export_schema_v2.json](file:///home/saurav/Documents/Attention_Lens/docs/export_schema_v2.json) | Sample payload: [docs/sample_export_v2.json](file:///home/saurav/Documents/Attention_Lens/docs/sample_export_v2.json).
- **Self-describing 17 top-level keys**: `meta`, `ai_readme`, `taxonomy`, `user_settings`, `daily_summary[]`, `hourly_usage[]`, `app_usage[]`, `content_sessions[]`, `focus_sessions[]`, `nudge_events[]`, `risk_predictions[]`, `ema_baselines`, `habit_windows[]`, `category_corrections[]`, `suggestion_history[]`, `allowed_apps[]` (added in v1.5 with category, mode, source, reason, `exclude_from_budget`, `daily_allowance_minutes`, `focus_only`, ISO `effective_from_iso`), and `derived_insights`. Import validates `allowed_apps` schema bounds and merges non-destructively (backward-compatible with older v2.0.0 exports omitting `allowed_apps`).
- **Android Storage Matrix**:
  - Android 10+ (API 29+): `MediaStore.Downloads` with `RELATIVE_PATH = Download/`, `IS_PENDING` atomic write, and collision-safe `_1`/`_2` display-name suffixing (no storage permission requested).
  - Android <= 9 (API <= 28): `Environment.DIRECTORY_DOWNLOADS` + runtime `WRITE_EXTERNAL_STORAGE` (`maxSdkVersion="28"`) + `FileProvider` URIs for `ACTION_VIEW` / `ACTION_SEND`.
  - Import: Android Storage Access Framework (`ACTION_OPEN_DOCUMENT`) validating v1 and v2 JSON with record-count/date-range preview and non-destructive draft restoration.
- **Performance & Privacy**: JSON construction and aggregate calculations (`ema_baselines`, `habit_windows`, `derived_insights`) execute in a background Dart `compute()` isolate; Compact mode strips granular `hourly_usage` rows while preserving insights; email/UID/displayName are excluded unless explicit `"Include account info"` is checked.

### 5.2 SharedPreferences Keys

| Key | Type | Location |
| --- | --- | --- |
| `budget_allocations_v1` | JSON string | [budget_rules_service.dart](file:///home/saurav/Documents/Attention_Lens/lib/services/budget_rules_service.dart) |
| `budget_weekend_mode` | bool | [budget_rules_service.dart](file:///home/saurav/Documents/Attention_Lens/lib/services/budget_rules_service.dart) |
| `budget_committed_date` / `budget_committed_allocations_v1` / `budget_committed_weekend_mode` | String / JSON / bool | Daily lock & worker committed snapshot ([budget_rules_service.dart](file:///home/saurav/Documents/Attention_Lens/lib/services/budget_rules_service.dart)) |
| `budget_tomorrow_date` / `budget_tomorrow_allocations_v1` / `budget_tomorrow_weekend_mode` / `budget_tomorrow_committed` | String / JSON / bool | Next-day pre-commit & midnight rollover ([budget_rules_service.dart](file:///home/saurav/Documents/Attention_Lens/lib/services/budget_rules_service.dart)) |
| `focus_timer_end_ts` / `focus_timer_category` / `focus_timer_preset_min` / `focus_timer_running` | int / String / int / bool | [timer_provider.dart](file:///home/saurav/Documents/Attention_Lens/lib/providers/timer_provider.dart) |
| `notification_preferences_v1` & native mirrors (`notif_master_enabled`, `notif_budget_alerts`, `notif_habit_prevention`, `notif_coach_enabled`, `notif_fg_monitor_enabled`, `content_detection_paused`, `notif_quiet_enabled`, `notif_quiet_start`, `notif_quiet_end`) | JSON / bool / String | [notification_prefs_provider.dart](file:///home/saurav/Documents/Attention_Lens/lib/providers/notification_prefs_provider.dart) |
| `pre_exhaustion_fired_<cat>_<date>` / `pre_exhaustion_scheduled_ts_<cat>_<date>` | bool / int | [pre_exhaustion_service.dart](file:///home/saurav/Documents/Attention_Lens/lib/services/pre_exhaustion_service.dart) |
| `habit_alerts_count_<date>` / `habit_dismissed_<date>_<windowKey>` | int / bool | [habit_detection_service.dart](file:///home/saurav/Documents/Attention_Lens/lib/services/habit_detection_service.dart) |
| `coach_alerts_count_<date>` / `last_coach_or_habit_ts_<date>` | int / int | [budget_coach_service.dart](file:///home/saurav/Documents/Attention_Lens/lib/services/budget_coach_service.dart) |
| `pause_count_<date>` / `pause_until_ts` / `pending_pause_events_json` | int / int / JSON | 2/day 5-min block escape state ([BlockOverlayManager.kt](file:///home/saurav/Documents/Attention_Lens/android/app/src/main/kotlin/com/attentionlens/attention_lens/BlockOverlayManager.kt)) |
| `content_keywords_json` / `content_overrides_json` | JSON strings | Native mirror for background Accessibility enforcement ([NativeContentRules.kt](file:///home/saurav/Documents/Attention_Lens/android/app/src/main/kotlin/com/attentionlens/attention_lens/NativeContentRules.kt)) |
| `attention_lens_alarms` → `pending_alarms_json` | Separate SharedPreferences XML | Persisted alarms for `BootRescheduleReceiver` ([AlarmHelper.kt](file:///home/saurav/Documents/Attention_Lens/android/app/src/main/kotlin/com/attentionlens/attention_lens/AlarmHelper.kt)) |
| `onboarding_perm_done_<uid>` / `onboarding_accessibility_step_<uid>` / `onboarding_accessibility_done_<uid>` / `onboarding_accessibility_skipped_<uid>` / `onboarding_complete_<uid>` / `onboarding_allowed_done_<uid>` / `onboarding_legacy_owner_uid` | bool / int / String | Per-UID onboarding, Accessibility Guard, and Allowed Apps review progression ([onboarding_provider.dart](file:///home/saurav/Documents/Attention_Lens/lib/providers/onboarding_provider.dart)) |
| `active_budget_uid` + `budget_*_<uid>` | String / scoped keys | Per-UID budget draft & committed isolation mirrored for background worker ([budget_rules_service.dart](file:///home/saurav/Documents/Attention_Lens/lib/services/budget_rules_service.dart)) |
| `native_enforcement_snapshot_v1` / `allowed_rules_snapshot_v1` / `native_live_seconds_<date>` / `native_live_pkg_seconds_<date>` / `native_last_heartbeat_ms` / `enforcement_exempt_packages_v1` | JSON / long | Unified native overdrawn snapshot, midnight-resilient structured allowed rules, live category & per-package counters, self-heal heartbeat, and mirrored allowlist ([enforcement_snapshot_service.dart](file:///home/saurav/Documents/Attention_Lens/lib/services/enforcement_snapshot_service.dart), [NativeSnapshotStore.kt](file:///home/saurav/Documents/Attention_Lens/android/app/src/main/kotlin/com/attentionlens/attention_lens/NativeSnapshotStore.kt)) |
| `allowed_defaults_version` / `allowed_user_removed_v1` / `allowed_known_packages_v1` / `allowed_prompted_new_apps_v1` / `allowed_catalog_cache_v1` / `allowed_active_preset_v1` / `os_role_*` | int / JSON / String | Versioned Allowed Apps defaults tracking, permanent user-removal memory, batched new-app prompts, cached app catalog, and native OS role holders ([allowed_apps_policy.dart](file:///home/saurav/Documents/Attention_Lens/lib/services/allowed_apps_policy.dart)) |

### 5.3 Firestore Collections & Security Rules

Defined by [firestore.rules](file:///home/saurav/Documents/Attention_Lens/firestore.rules) (94 lines):

```
/users/{uid}                           ← User profile
/users/{uid}/budgets/{dateKey}         ← Daily budget snapshots
/users/{uid}/categories/{categoryId}   ← Category budgets
/users/{uid}/usageLogs/{logId}         ← Raw usage log entries
/users/{uid}/nudgeEvents/{eventId}     ← Nudge delivery + response log
/users/{uid}/riskPredictions/{id}      ← On-device ML predictions
```

Key security policies:
- **Owner-only access:** `isOwner(uid)` (`request.auth.uid == uid`) on all paths
- **Cross-user write prevention:** `isValidOwnerField(uid)` validates `userId` field matches auth UID
- **Append-only usage logs:** `allow delete: if false`
- **Immutable predictions:** `allow update: if false` on `riskPredictions`
- **Restricted nudge updates:** Only `userAction` and `updatedAt` fields may be modified
- **Default deny:** `match /{document=**} { allow read, write: if false; }`

### 5.4 Privacy Architecture: On-Device vs. Cloud

| Data Type                           | Active Storage in App     | Leaves Device?           |
| ----------------------------------- | ------------------------- | ------------------------ |
| Raw usage stats (per-app, per-hour) | SQLite only               | ❌ Never                  |
| App → category corrections          | SQLite only               | ❌ Never                  |
| EMA baselines / risk scores         | Computed in-memory        | ❌ Never                  |
| TFLite inference                    | On-device                 | ❌ Never                  |
| Budget allocations & timer state    | SharedPreferences         | ❌ Local in current build |
| User identity / authentication      | Firebase Auth             | ✅ Auth required          |

------

## 6. Training Data, Methodology & Model Outcomes

### 6.1 Reproducible Training Pipeline (`ml_training/`)

The repository contains the full reproducible training, export, and evaluation pipeline under [ml_training/](file:///home/saurav/Documents/Attention_Lens/ml_training/):
- [build_dataset.py](file:///home/saurav/Documents/Attention_Lens/ml_training/build_dataset.py) — dataset ingestion, mapping, leakage-guarded deduplication, stratified split, train-only augmentation
- [build_vocab.py](file:///home/saurav/Documents/Attention_Lens/ml_training/build_vocab.py) — builds [vocab.txt](file:///home/saurav/Documents/Attention_Lens/assets/models/vocab.txt) (`5,771` tokens)
- [train.py](file:///home/saurav/Documents/Attention_Lens/ml_training/train.py) — trains the `288,869`-parameter neural classifier with `8%` uniform `[UNK]` word-dropout and validation temperature scaling ($T = 1.1892$)
- [export_tflite.py](file:///home/saurav/Documents/Attention_Lens/ml_training/export_tflite.py) — exports dynamic-range quantized `categorizer.tflite` (`290.43 KB`) and generates `36` Dart/Python parity cases in [golden_parity.json](file:///home/saurav/Documents/Attention_Lens/test/assets/golden_parity.json)
- [evaluate.py](file:///home/saurav/Documents/Attention_Lens/ml_training/evaluate.py) — computes held-out test metrics vs. heuristic baseline, calibration, [metrics.json](file:///home/saurav/Documents/Attention_Lens/ml_training/results/metrics.json), and [confusion_matrix.png](file:///home/saurav/Documents/Attention_Lens/ml_training/results/confusion_matrix.png)
- [MODEL_CARD.md](file:///home/saurav/Documents/Attention_Lens/ml_training/MODEL_CARD.md) — full model card

### 6.2 Dataset & Measured Outcomes

- **Sources:** Google Play Store CSV (`krishnaik06/playstore-Dataset`, GPL-3.0, `8,788` mapped unique apps) + F-Droid Open Index (`f-droid.org/repo/index-v1.json`, `3,553` real `packageName` apps) + `81` rule seeds + `92` India/global domain apps.
- **Splits (strictly deduplicated against test overlap; `27` overlapping rows removed):**
  - `train.csv`: `11,195` augmented & class-balanced rows (`2,200` `deep_work`, `2,200` `social`, `2,200` `learning`, `2,275` `entertainment`, `2,320` `utility`)
  - `val.csv`: `1,863` non-augmented rows
  - `test_heldout.csv`: `200` hand-labeled real Android apps (`40` per class, zero overlap with train/val)

| System / Split | Accuracy | Macro-F1 | Notes |
|---|---|---|---|
| Validation (`val.csv`, n=1,863) — TFLite | `0.6006` | `0.5543` | Real Play Store + F-Droid apps |
| Held-out test (`test_heldout.csv`, n=200) — Heuristic-only baseline | `0.3100` | `0.2692` | `153/200` fell back to default `utility` |
| **Held-out test (`test_heldout.csv`, n=200) — Quantized TFLite** | **`0.4750`** | **`0.4880`** | **+16.5 pp accuracy / +0.2188 macro-F1 over baseline** |
| Held-out test (`test_heldout.csv`, n=200) — Hybrid chain (`>= 0.60`) | `0.4200` | `0.4366` | TFLite handles `73/200` at **`73.97%` selective accuracy** |

### 6.3 EMA Algorithm — Self-Supervised Online Personalization

`RiskPredictionService` requires no pre-training: it computes weekday-filtered EMA baselines ($\alpha = 0.85$) over the user's 30-day SQLite history, excludes user-flagged outlier days, and falls back to a burn-rate heuristic during the first 3 occurrences of each weekday.

------

## 7. Key Technical Contributions & Limitations

### 7.1 Technical Contributions

1. **Attention-as-Budget Metaphor with Financial UX Primitives** — Reconceptualises screen time as wallets, transactions, burn rate, and bank statements.
2. **Privacy-Preserving On-Device ML Pipeline** — Both app categorization (`.tflite`) and behavioural risk forecasting (EMA) run locally without transmitting per-app telemetry to the cloud.
3. **Day-of-Week EMA Personalised Baseline with Outlier Exclusion** — Compares like-with-like weekdays and excludes atypical days via `markDayAsOutlier()`.
4. **Multi-Tier Cascading Classification with Human-in-the-Loop Overrides** — `user_correction → curated_db → os_category → TFLite (>= 0.65, Δ >= 0.15) → package heuristic → word-boundary keyword → manual` (`100.00%` on 350-app benchmark; `99.5%` fallback precision without curated DB).
5. **Asymmetric Native & In-App Guard Targeting** — Only Social, Entertainment, and positively-budgeted Utility trigger blocking interventions; Deep Work and Learning goal categories are never blocked.

### 7.2 Limitations & Future Work

| Limitation | Detail | Mitigation / Future Work |
|---|---|---|
| **Short-text / opaque brand ceiling** | While the `290.43 KB` TFLite model substantially outperforms heuristics (`0.4880` vs `0.2692` macro-F1, `73.97%` selective accuracy at `≥ 0.60`), opaque brand names lacking descriptive words (e.g., `"MUBI"`, `"Zalo"`) map to `[UNK]` with low confidence and fall back to manual onboarding. | Fetch Play Store category/short description during onboarding or expand character n-gram / subword representations. |
| **Android-only** | Native `UsageStatsManager`, `AlarmManager`, and `AccessibilityService` integrations are Android-specific. | Explore iOS `DeviceActivityMonitor` (Family Controls entitlement). |
| **Android 12–16 `SCHEDULE_EXACT_ALARM` revocation / denial** | On Android 12–16 (`targetSdk = 36`), users can revoke exact alarms in system settings; Play policy also restricts `USE_EXACT_ALARM` to alarm clocks and calendars. | Checks `AlarmManager.canScheduleExactAlarms()` at runtime, falls back smoothly to inexact `setAndAllowWhileIdle()`, and surfaces an optional exact-alarm toggle/deep link in `NotificationsScreen` and `PermissionScreen`. |
| **Android 15+ FGS & `BOOT_COMPLETED` restrictions** | Android enforces a 15-minute minimum on WorkManager, caps `dataSync` FGS at 6h/24h on Android 15+, and may block background FGS starts from `BOOT_COMPLETED`. | Runs `AttentionMonitorService` under `foregroundServiceType="specialUse"` (pauses polling when screen is off, notification toggleable in Settings), guards `BOOT_COMPLETED` starts with `try/catch`, restores alarms via `BootRescheduleReceiver`, and keeps WorkManager as the 15-minute safety net. |
| **OEM aggressive background killers & Accessibility consent** | OEM skins (Samsung One UI, Xiaomi MIUI/HyperOS, Vivo/iQOO OriginOS, Oppo ColorOS) may kill FGS/Accessibility services unless exempted; Android requires explicit user consent in system Accessibility settings, and `QUERY_ALL_PACKAGES` is Play-restricted. | Keeps `PermissionScreen` battery-optimization flow + optional Accessibility consent card; degrades cleanly to `UsageStatsManager` + `SYSTEM_ALERT_WINDOW` overlays if Accessibility is disabled; avoids `QUERY_ALL_PACKAGES`. |
| **Third-party DOM changes & privacy limits** | YouTube/browser accessibility view trees can change across app updates, and Attention Lens refuses to log raw video titles, channel names, or full URLs on disk. | Combines view-ID + structural heuristics in `AttentionAccessibilityService`, falls back to app-level categories below confidence threshold, skips incognito/password/payment windows, hashes channel overrides with SHA-256, and exposes `"Pause content detection"` + `"Not right? Change"`. |
| **Unwired cloud sync repositories** | `BudgetRepository`, `UsageRepository`, `NudgeRepository`, and `InsightsRepository` remain un-wired to active providers, and `CategorizeAppsScreen` uses a starter list (`NotificationsScreen` now persists all preferences locally via `notificationPrefsProvider`). | Align repository collection names with `firestore.rules` if cloud sync is enabled later. |
| **No federated/server-side model retraining** | User corrections stored in SQLite (`app_category_corrections` and `content_overrides`) override future inferences locally without updating shared model weights. | Explore federated averaging with differential privacy. |
| **Single-device scope & no formal trial** | Usage tracking and SQLite history stay strictly on-device, and behavioural efficacy has not been evaluated in a controlled human trial. | Keep local-first privacy posture; run a within-subject study using local `nudge_events` outcomes. |

> *(Note: Parental Controls were removed from scope as part of project streamlining.)*

### 7.3 Android OS Constraints & Compliant Alternatives Built (v1.4 Deliverable 5)

| Android Platform Constraint | Why Android Enforces It / Where Users Hit Friction | Closest Compliant Alternative Built in Attention Lens |
| --- | --- | --- |
| **Android 13+ Sideloaded Restricted Settings** (`ACCESS_RESTRICTED_SETTINGS`) | Android 13+ locks the Accessibility toggle with a greyed-out dialog for apps installed outside Google Play (debug, APK sideloads, Firebase App Distribution). | `MainActivity.getPermissionBundle()` detects installer source on API 33+, surfaces `RestrictedSettingsCard` inside `AccessibilityGuardScreen` & `PermissionsProtectionScreen` with numbered `⋮ → Allow restricted settings` steps and 1-tap `ACTION_APPLICATION_DETAILS_SETTINGS` deep link (`package:` URI). |
| **Play Accessibility Policy & Revocation Risk** | Accessibility APIs require explicit user opt-in and can be toggled off by OEM battery savers or user choice without blocking app usage. | Strict on-device consent disclosure (`Step 1` -> `Step 2`), zero cloud upload, automatic `ContentObserver` detection, plus automatic degradation to `AttentionMonitorService` (`UsageStatsManager` + `TYPE_APPLICATION_OVERLAY`) and high-priority overdrawn notifications when Accessibility is off. |
| **`UsageStatsManager` Delay & No Direct App-Launch Broadcast** | Android 14–16 prohibits background broadcast listeners for arbitrary third-party Activity launches without `AccessibilityService`; `UsageStatsManager` aggregates buckets with lag. | Tier 1 (`AttentionAccessibilityService`) reacts immediately (`280ms` debounce) to `TYPE_WINDOW_STATE_CHANGED`/`TYPE_WINDOWS_CHANGED`; when Accessibility is off, Tier 2 (`AttentionMonitorService`) polls `queryEvents()` every `2s` *only* while `screenInteractive` is true (`0.0%` CPU idle on Home/screen off) and tracks live seconds monotonically. |
| **Non-Dismissible System Dialogs, Lockscreen & Keyboard Safety** | Blocking keyguard, dialer, emergency calls, IME keyboards, settings, SAF file pickers, or ANR dialogs risks locking users out of their device. | `OverdrawnDecisionEngine` hard-exempts Attention Lens (when fullscreen), `"android"` framework dialogs, `SystemUI`, home launchers, dialer/telecom/emergency, keyguard, IMEs, permission controllers, `documentsui`, autofill/biometrics/credentials, plus any user allowlist entry; `BlockOverlayManager` handles `WindowInsets` (`SHORT_EDGES`), `FLAG_NOT_FOCUSABLE` for split panes, and Back = `Go Home`. |
| **OEM Aggressive Background Killers** | Xiaomi HyperOS/MIUI, Samsung One UI, Vivo OriginOS, and Oppo ColorOS terminate background services even with partial WakeLocks. | Requests standard `Battery Optimization Exemption` intent cleanly with `CollapsibleOemHintCard` vendor instructions and repairs stopped FGS / alarm state via `WorkManager` >10m heartbeat self-heal and `BootRescheduleReceiver`. |
| **Restricted Dual / Work Containers & Accessibility `UserHandle` Blindness (v1.5)** | Android isolates restricted profiles (e.g., Samsung Secure Folder or enterprise MDM cross-profile blocks) so `LauncherApps.getActivityList` only exposes permitted user handles; public `AccessibilityWindowInfo` also reports `packageName` without `UserHandle`. | Queries all `LauncherApps.profiles` deduplicated by `(packageId, userSerial)` with `Work` badges; if OS blocks cross-profile visibility, personal + exposed clone/work profiles remain complete, and enforcement matches cleanly by exact or base package. |
| **No `QUERY_ALL_PACKAGES` & Non-Broadcast Background App Installs (v1.5)** | Google Play strictly restricts `QUERY_ALL_PACKAGES`, and manifest receivers for `PACKAGE_ADDED` no longer wake killed apps on API 26+. | Declares `<queries>` (`MAIN/LAUNCHER` + `VIEW http/https`) for Play-compliant complete launcher visibility (`256/256` matched on physical `I2515`), pairs dynamic `BroadcastReceiver` (`RECEIVER_EXPORTED`) while running with diff-based resume reconciliation (`allowed_known_packages_v1`). |
| **Paused Videos & Background Media Inference Limits (v1.6)** | `AccessibilityService` can observe foreground window UI hierarchies, navigation URLs, and visible playback/title nodes, but cannot reliably detect paused video decode states once controls auto-hide or audio playing with the screen locked. | `ContentSessionTracker` enforces a `5s` stability debounce before opening/switching segments, flushes active segments immediately on `app_switch`, `screen_off`, and service/content-detection disable, and reconciles against Android `UsageStatsManager` (`UsageOverlapCalculator`) via a single pure `UsageAggregationService` so total foreground time is never inflated. |

### 7.4 v1.6 System Additions (Shared Icons, Content Pipeline, Protection Controls & Header Navigation)

1. **Shared Icon Pipeline ([app_icon_service.dart](file:///home/saurav/Documents/Attention_Lens/lib/services/app_icon_service.dart), [app_icon.dart](file:///home/saurav/Documents/Attention_Lens/lib/widgets/app_icon.dart), [InstalledAppInspector.kt](file:///home/saurav/Documents/Attention_Lens/android/app/src/main/kotlin/com/attentionlens/attention_lens/InstalledAppInspector.kt)):**
   - Extracted the Allowed Apps icon fetcher and LRU cache (`140` entries, `18`-item batches over a `40ms` window, `gaplessPlayback`, downscaled `cacheWidth`/`cacheHeight`) into shared `AppIconService` + `AppIcon` (`ExcludeSemantics`, optional `contentTypeBadge` chip, and category-tinted uppercase-initial fallback).
   - `InstalledAppInspector.kt` persists version-keyed compressed PNG thumbnails under `app_icons_persistent_v1` (capped at `1,000` files) so uninstalled apps retain crisp icons on Statement and Insights; reused across Allowed Apps, Statement (Today & Yesterday), Insights (`Top apps`), Dashboard wallet breakdown sheets, Categorize Apps, `BudgetAlertOverlay`, and `NudgeScreen`.
2. **Visible Content-Aware Categorisation & Single `UsageAggregationService` ([usage_aggregation_service.dart](file:///home/saurav/Documents/Attention_Lens/lib/services/usage_aggregation_service.dart), [content_classifier.dart](file:///home/saurav/Documents/Attention_Lens/lib/services/content_classifier.dart), [NativeContentRules.kt](file:///home/saurav/Documents/Attention_Lens/android/app/src/main/kotlin/com/attentionlens/attention_lens/NativeContentRules.kt)):**
   - Expanded content taxonomy with [domain_categories.json](file:///home/saurav/Documents/Attention_Lens/assets/domain_categories.json) (`783` curated domains), [content_rules.json](file:///home/saurav/Documents/Attention_Lens/assets/content_rules.json), and [content_keywords.json](file:///home/saurav/Documents/Attention_Lens/assets/content_keywords.json) (`v2`, EN + Hindi + Hinglish, focus music rules), achieving **99.55%** (`222/223`) productive-vs-entertainment accuracy and **94.74%** (`216/228`) 5-class accuracy on [content_eval.json](file:///home/saurav/Documents/Attention_Lens/test/data/content_eval.json) (reported in [content_classification_report.md](file:///home/saurav/Documents/Attention_Lens/docs/content_classification_report.md)).
   - Unified Dashboard, Statement, Insights, BackgroundWorker, and native snapshot totals behind `UsageAggregationService.aggregateDay`, keeping raw titles/search queries strictly in RAM while persisting aggregate `content_sessions` (SQLite `v7` with `content_type` column) and dual-scope user overrides (`"This session only"` vs `"Always for domain/channel"`), plus an opt-out `"Treat focus/study music as Deep Work"` Settings toggle (default OFF).
3. **Two-Section Permissions & Protection + Anti-Bypass Cool-Down ([protection_policy.dart](file:///home/saurav/Documents/Attention_Lens/lib/services/protection_policy.dart), [permissions_protection_screen.dart](file:///home/saurav/Documents/Attention_Lens/lib/screens/settings/permissions_protection_screen.dart)):**
   - Reorganized Permissions & Protection into top status health (`Protection: Full / Partial / Off`), **Section A** (`6` OS permission switches with 2-denial fallback to App Notification Settings + `system_revoked` transition logging on resume), and **Section B** (`6` in-app feature switches showing `Needs ...` dependency banners + `Fix` CTAs).
   - Turning OFF `Master Protection`, `Content detection`, or `Live tracking service` while Today's budget is committed triggers `HoldToConfirmDisableSheet` (`3s` hold -> cancellable `10m` native `AlarmManager` + notification cool-down that survives process kill/reboot, or quick `15m`/`1h` pause against the daily cap) and records events in SQLite `protection_events` (exported in Export v2 with opt-in `Include personal content overrides`, default OFF).
4. **Working Header Profile Avatar ([profile_avatar_button.dart](file:///home/saurav/Documents/Attention_Lens/lib/widgets/profile_avatar_button.dart), [app_header.dart](file:///home/saurav/Documents/Attention_Lens/lib/widgets/app_header.dart)):**
   - Replaced static header person icons on Dashboard, Statement, Insights, and Settings with `ProfileAvatarButton` (`>= 48dp` target, `"Profile and account"` semantics, downscaled cached network avatar or theme-safe initials fallback, subtle Partial/Off status dot, and `420ms` double-tap guard pushing `AppRoutes.account` once), alongside a `Permissions & Protection` shortcut in `AccountScreen`.

### 7.5 v1.7 System Additions (System-Safe Gate, Banking/UPI Modes, Optimisation & Cleanup)

1. **Positive System-Safe Enforcement Gate ([SystemWindowSafetyGate.kt](file:///home/saurav/Documents/Attention_Lens/android/app/src/main/kotlin/com/attentionlens/attention_lens/SystemWindowSafetyGate.kt), [NeverBlockCatalog.kt](file:///home/saurav/Documents/Attention_Lens/android/app/src/main/kotlin/com/attentionlens/attention_lens/NeverBlockCatalog.kt), [SingleOverlayCoordinator.kt](file:///home/saurav/Documents/Attention_Lens/android/app/src/main/kotlin/com/attentionlens/attention_lens/SingleOverlayCoordinator.kt), [OverdrawnDecisionEngine.kt](file:///home/saurav/Documents/Attention_Lens/android/app/src/main/kotlin/com/attentionlens/attention_lens/OverdrawnDecisionEngine.kt)):**
   - Replaced cache-driven deny-list fallback with `evaluateLiveWindows()` operating on the live `AccessibilityService.getWindows()` tree (type, layer, focus, bounds, title): overlays require an explicitly categorized `social`/`entertainment` top-most focused app (unknown packages return `null`) while blocking overlays over any system dialog, Notification Shade, Quick Settings, Accessibility shortcut/button/menu, IME, Settings, lock screen, Google Sign-In/Credential Manager/One Tap, OEM sidebars (`com.vivo.upslide`, Samsung Edge Panel, MIUI Security/Floating, ColorOS/Oplus/Realme/OnePlus/Motorola sidebars), or Attention Lens OAuth windows.
   - Clamped overlay windows to strict safe-area insets (never covering status bar, navigation bar, IME, or gesture edges), added ~500ms live verify & `2.5s` max unverified timeout, guaranteed teardown on `onUnbind`/screen-off/user-switch, enforced single-source overlay exclusivity via `WeakReference`-backed `SingleOverlayCoordinator`, and fixed `AttentionMonitorService` stale `UsageStats` lag.
2. **Banking/UPI Compatibility, Operating Modes & Diagnostics ([FinancialAppsCatalog.kt](file:///home/saurav/Documents/Attention_Lens/android/app/src/main/kotlin/com/attentionlens/attention_lens/FinancialAppsCatalog.kt), [RuntimeSafetyResolver.kt](file:///home/saurav/Documents/Attention_Lens/android/app/src/main/kotlin/com/attentionlens/attention_lens/RuntimeSafetyResolver.kt), [PaymentModeManager.kt](file:///home/saurav/Documents/Attention_Lens/android/app/src/main/kotlin/com/attentionlens/attention_lens/PaymentModeManager.kt), [AttentionProtectionTileService.kt](file:///home/saurav/Documents/Attention_Lens/android/app/src/main/kotlin/com/attentionlens/attention_lens/AttentionProtectionTileService.kt), [protection_mode_service.dart](file:///home/saurav/Documents/Attention_Lens/lib/services/protection_mode_service.dart), [compatibility_troubleshooter_screen.dart](file:///home/saurav/Documents/Attention_Lens/lib/screens/settings/compatibility_troubleshooter_screen.dart)):**
   - Added [assets/financial_apps.json](file:///home/saurav/Documents/Attention_Lens/assets/financial_apps.json) + runtime `upi://pay` and NFC HCE discovery, zero Accessibility node inspection + `10s` post-exit cool-down, head-up/`fullScreenIntent` suppression across native `ExactAlarmReceiver`, Dart `BackgroundWorker`, and `NudgeService`, plus editable `Financial, UPI & banking` section and `Financial & Banking` filter chip in Allowed Apps.
   - Added 3 selectable operating modes (`Full`, `Basic (No Accessibility)`, `Payment / Minimal`) with optional Accessibility onboarding (`AccessibilityGuardScreen`), one-tap **Payment Mode** (`15m` max, `6/day` cap, `disableSelf()`, Quick Settings tile, FGS action, `"Back to full protection"` notification, SQLite `protection_events` logging, and Export v2 sync), and routed `NotificationsScreen` `"Live Usage Monitor Service"` through the 10-minute cooldown guard (`toggleProtectionFeatureWithGuard`).
   - Built [CompatibilityTroubleshooterScreen](file:///home/saurav/Documents/Attention_Lens/lib/screens/settings/compatibility_troubleshooter_screen.dart) (`"Trouble opening banking/UPI apps?"`) with live 5-point checks, FAQ, and [CompatibilityReportService](file:///home/saurav/Documents/Attention_Lens/lib/services/compatibility_report_service.dart) exporting redacted diagnostic JSON to Downloads; documented architecture in [docs/banking_compatibility.md](file:///home/saurav/Documents/Attention_Lens/docs/banking_compatibility.md).
3. **Codebase Cleanup, R8 Shrinking & Optimisation ([docs/cleanup_report.md](file:///home/saurav/Documents/Attention_Lens/docs/cleanup_report.md), [docs/performance_report_v1.7.md](file:///home/saurav/Documents/Attention_Lens/docs/performance_report_v1.7.md), [scripts/soak_test.sh](file:///home/saurav/Documents/Attention_Lens/scripts/soak_test.sh)):**
   - Staged cleanup removed 132 tracked AudioRelay/JDK files (`-1.4 GB` repo delta), 9 dead Dart files, 11 unused direct deps, `jcenter()`/Jetifier, duplicate launcher assets/fonts, and fixed `:app:lintDebug` `[MissingClass]`.
   - Narrowed [proguard-rules.pro](file:///home/saurav/Documents/Attention_Lens/android/app/proguard-rules.pro), excluded unused `**/libtensorflowlite_gpu_jni.so` (`-2.50 MB/ABI`), pruned resources to `en`, enabled `--obfuscate --split-debug-info=build/symbols` (cutting `arm64-v8a` release APK `-21.07%` to `26.37 MB`, `classes.dex` `-44.5%`, `resources.arsc` `-88.0%`), and added debug `StrictMode` + `LeakCanary` (`DebugApplication.kt`).

------

## Appendix A: Complete File Manifest

```
lib/
├── main.dart                                    # App entry point, WorkManager + deep link init
├── firebase_options.dart                        # FlutterFire config (auto-generated)
├── router/
│   ├── app_router.dart                          # GoRouter config + timer query-param deep links
│   └── app_shell.dart                           # ShellRoute with 5-tab bottom nav
├── models/                                      # 11 data models
│   ├── allowed_app.dart                         ├── app_usage_entry.dart
│   ├── burn_rate.dart                           ├── category.dart
│   ├── category_suggestion.dart                 ├── notification_preferences.dart
│   ├── nudge_event.dart                         ├── risk_prediction.dart
│   ├── usage_log.dart                           ├── user_budget.dart
│   └── user_profile.dart
├── providers/                                   # 14 Riverpod provider modules
│   ├── accessibility_provider.dart              ├── allowed_apps_provider.dart
│   ├── auth_provider.dart                       ├── budget_provider.dart
│   ├── coaching_provider.dart                   ├── insights_provider.dart
│   ├── notification_prefs_provider.dart         ├── nudge_provider.dart
│   ├── onboarding_provider.dart                 ├── permission_provider.dart
│   ├── protection_mode_provider.dart            ├── risk_prediction_provider.dart
│   ├── timer_provider.dart                      └── usage_provider.dart
├── repositories/                                # 1 repository module
│   └── auth_repository.dart
├── services/                                    # 29 services
│   ├── accessibility_bridge_service.dart        # Accessibility, permission events, Payment Mode & native snapshot bridge
│   ├── alarm_scheduler_service.dart             # AlarmManager, FGS & anti-bypass cooldown native bridge
│   ├── allowed_apps_policy.dart                 # Anti-bypass cooldown/midnight rules, diacritic search, filter/sort, presets, suggestions
│   ├── allowed_apps_service.dart                # Versioned defaults engine, financial defaults, 30d restore & batched install prompts
│   ├── app_icon_service.dart                    # Shared lazy batched icon loader + 140-entry RAM LRU cache
│   ├── auto_categorization_service.dart         # 7-tier v2 pipeline (curated DB + OS category + TFLite + parity)
│   ├── background_worker.dart                   # WorkManager isolate + effective budget, snapshot reconciliation & Payment cooldown check
│   ├── budget_coach_service.dart                # Deep Work/Learning pace & check-in scheduler
│   ├── budget_rules_service.dart                # Per-UID draft vs committed lock, effective budgets, 0m min, 10h/24h limits
│   ├── budget_service.dart                      # Pure budget computation (spent >= limit overspend check)
│   ├── compatibility_report_service.dart        # Redacted Banking/UPI compatibility JSON builder & Downloads exporter
│   ├── content_classifier.dart                  # On-device EN/Hindi/Hinglish & 783-domain classifier + ContentSessionTracker
│   ├── enforcement_snapshot_service.dart        # Unified native enforcement snapshot, protection toggles, cooldown drain & self-heal
│   ├── equivalent_activity_service.dart         # Overspend -> activity mapping
│   ├── export_service.dart                      # AI Export 2.0.0 (+ protection_events, operating_mode & opt-in content overrides) + SAF importer
│   ├── financial_apps_service.dart              # Verified UPI, banking, broker, wallet & 2FA package catalog + heuristics
│   ├── habit_detection_service.dart             # 4-of-7 habit windows & 10-min prevention
│   ├── local_db_service.dart                    # SQLite DB v7 (WAL + allowed_apps + content_type + protection_events + covering indexes)
│   ├── nudge_service.dart                       # Notifications + Focus Timer actions + financial/payment suppression
│   ├── overdrawn_presentation_coordinator.dart  # Idempotent overdrawn guard + /nudge/hard route normalization
│   ├── permission_guidance.dart                 # Vendor OEM steps, Restricted Settings helper & DebouncedAction
│   ├── pre_exhaustion_service.dart              # 5-min pre-exhaustion projection
│   ├── protection_mode_service.dart             # 3 operating modes (Full/Basic/Payment-safe) & 6/day 15m Payment Mode state machine
│   ├── protection_policy.dart                   # Pure protection health summary, dependency blockers & anti-bypass cooldown rules
│   ├── risk_prediction_service.dart             # EMA risk engine
│   ├── suggestion_engine.dart                   # >=8-variant non-repeating contextual templates
│   ├── usage_aggregation_service.dart           # Single source of truth for Dashboard, Statement, Insights, Worker & Snapshot totals
│   ├── usage_overlap_calculator.dart            # Split-screen overlap interval deduplicator
│   └── usage_tracking_service.dart              # UsageStats, queryEvents, detailed multi-profile apps & persistent icon thumbnails
├── screens/                                     # 16 screens (incl. CompatibilityTroubleshooterScreen)
├── widgets/                                     # 17 reusable widgets (incl. AppIcon, ProfileAvatarButton, AllowedAppBottomSheet, StatusBanner)
└── theme/                                       # 5 theme files (WCAG AA semantic tokens + opaque Neubrutalism)

docs/
├── banking_compatibility.md                     # Banking/UPI troubleshooting, operating modes & FAQ
├── categorization_report.md                     # 350-app benchmark confusion matrix & v1.4 accuracy report
├── cleanup_report.md                            # 6-stage codebase cleanup & secrets audit report
├── content_classification_report.md             # 228-case EN/Hindi/Hinglish + domain content classifier benchmark report
├── export_schema_v2.json                        # JSON Schema Draft 2020-12 for Export v2.0.0
├── performance_report.md                        # v1.6 --profile baseline vs post-fix & split-per-abi release sizes
├── performance_report_v1.7.md                   # v1.7 APK, R8, GPU JNI exclusion & binary tree attribution report
├── sample_export_v2.json                        # Reference sample v2.0.0 export payload
├── screenshots/                                 # Before/after light & dark UI verification captures (v1.4, v1.5, v1.6)
└── ui_audit.md                                  # Screenshots O/A/B/C/D UI/contrast audit & gallery

scripts/
└── soak_test.sh                                 # 30-minute ADB soak test & StrictMode/LeakCanary sampler

test/                                            # 24 Dart unit/widget/golden suites + fixtures
├── allowed_apps_test.dart                       ├── allowed_apps_widget_test.dart
├── app_icon_widget_test.dart                    ├── auto_categorization_test.dart
├── background_worker_test.dart                  ├── budget_lock_v2_test.dart
├── budget_rules_test.dart                       ├── content_classifier_test.dart
├── contrast_tokens_test.dart                    ├── enforcement_snapshot_test.dart
├── export_service_test.dart                     ├── habit_and_coach_test.dart
├── onboarding_gate_test.dart                    ├── overdrawn_presentation_test.dart
├── permission_ux_test.dart                      ├── pre_exhaustion_test.dart
├── profile_header_test.dart                     ├── protection_mode_test.dart
├── split_screen_layout_test.dart                ├── suggestion_engine_test.dart
├── ui_v1_4_golden_test.dart                     ├── usage_aggregation_test.dart
├── usage_overlap_test.dart                      ├── widget_test.dart
├── data/ (app_category_eval.json, content_eval.json)
├── assets/golden_parity.json                    └── goldens/ (allowed_apps, statement, insights PNGs)

android/app/src/
├── debug/kotlin/com/attentionlens/attention_lens/
│   └── DebugApplication.kt                      # Debug-only StrictMode + LeakCanary initializer
└── main/
    ├── AndroidManifest.xml                      # Permissions, receivers, FGS, QS Tile, FileProvider, Accessibility, <queries>
    ├── res/values/strings.xml                   # Accessibility disclosure string
    ├── res/xml/accessibility_service_config.xml # Interactive windows + view IDs config
    ├── res/xml/file_paths.xml                   # FileProvider paths for <= API 28 Downloads export
    └── kotlin/com/attentionlens/attention_lens/ # 24 Kotlin modules
        ├── ActiveWindowRegistry.kt              ├── AlarmHelper.kt
        ├── AttentionAccessibilityService.kt     ├── AttentionMonitorService.kt
        ├── AttentionProtectionTileService.kt    ├── BlockOverlayManager.kt
        ├── BlockOverlaySpec.kt                  ├── BootRescheduleReceiver.kt
        ├── ExactAlarmReceiver.kt                ├── ExportStorageHelper.kt
        ├── FinancialAppsCatalog.kt              ├── InstalledAppInspector.kt
        ├── MainActivity.kt                      ├── NativeContentRules.kt
        ├── NativeSnapshotStore.kt               ├── NeverBlockCatalog.kt
        ├── NotificationActionReceiver.kt        ├── NotificationChannelsHelper.kt
        ├── OverdrawnDecisionEngine.kt           ├── PaymentModeManager.kt
        ├── RuntimeSafetyResolver.kt             ├── SingleOverlayCoordinator.kt
        ├── SystemWindowSafetyGate.kt            └── UsageOverlapHelper.kt
android/app/src/test/kotlin/com/attentionlens/attention_lens/
├── BlockOverlaySpecTest.kt                      # Pure Kotlin overlay copy, layout & WCAG contrast JUnit tests
├── InstalledAppInspectorTest.kt                 # Multi-profile deduplication & OS role holder unit tests
├── OverdrawnDecisionEngineTest.kt               # JVM JUnit suite covering native enforcement & Allowed Apps modes
└── SystemWindowSafetyGateTest.kt                # 40 JVM tests covering OS safety gate, sidebars, banking & Payment Mode

assets/allowed_defaults.json                     # Versioned essentials defaults, OEM variants & preset packages
assets/app_category_db.json                      # Bundled 1,170-app curated lookup database
assets/content_keywords.json                     # Versioned v2 EN/Hindi/Hinglish content keyword & channel rules
assets/content_rules.json                        # Multi-signal content weights, Reddit subs & focus-music rules
assets/domain_categories.json                    # 783 curated domain category & content-type rules
assets/financial_apps.json                       # Verified UPI, Indian banking, broker, wallet & 2FA packages/hints
assets/fonts/                                    # Bundled SpaceGrotesk-Regular/Medium/SemiBold/Bold.ttf
assets/models/categorizer.tflite                 # Quantized TFLite binary (297,400 bytes / 290.43 KB)
assets/models/vocab.txt                          # 5,771-token vocabulary
assets/never_block.json                          # Authoritative OS, Settings, Auth, Accessibility & OEM sidebar exclusions
firestore.rules                                  # 94 lines — owner-only, append-only, default-deny
```
