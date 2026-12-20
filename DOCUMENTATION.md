# Attention Lens — Technical Documentation

> Complete engineering specification, architecture, ML methodology, data schemas, safety guarantees, performance benchmarks, and operational guide for **Attention Lens** (`v1.0.42`, architecture through `v1.7.2`). For a concise overview and quickstart, see [README.md](README.md).

## Table of Contents

1. [Overview & Design Philosophy](#1-overview--design-philosophy)
2. [Architecture](#2-architecture)
3. [Data Model & SQLite Schema](#3-data-model--sqlite-schema)
4. [Budgets: Commit, Lock & Rollover Rules](#4-budgets-commit-lock--rollover-rules)
5. [Tracking, Overlap Accounting & Risk Engine](#5-tracking-overlap-accounting--risk-engine)
6. [App Categorisation Chain & Neural Model](#6-app-categorisation-chain--neural-model)
7. [Content-Aware Detection](#7-content-aware-detection)
8. [Enforcement Gate, Never-Block Set & Overlay Behaviour](#8-enforcement-gate-never-block-set--overlay-behaviour)
9. [Operating Modes & Banking/UPI Compatibility](#9-operating-modes--bankingupi-compatibility)
10. [Permissions & Why Each Is Needed](#10-permissions--why-each-is-needed)
11. [Allowed Apps](#11-allowed-apps)
12. [Local-AI Export Format (Schema 2.0.0)](#12-local-ai-export-format-schema-200)
13. [Firebase Usage & Privacy](#13-firebase-usage--privacy)
14. [Performance & Size Results](#14-performance--size-results)
15. [UI & Accessibility Guidelines](#15-ui--accessibility-guidelines)
16. [Testing](#16-testing)
17. [Build & Release Instructions](#17-build--release-instructions)
18. [Condensed Changelog](#18-condensed-changelog)
19. [Known Limitations & Android OS Constraints](#19-known-limitations--android-os-constraints)
20. [Troubleshooting](#20-troubleshooting)

---

## 1. Overview & Design Philosophy

Attention Lens treats daily smartphone attention as a **finite, allocatable budget** analogous to personal finance. Instead of blocking apps uniformly or treating every screen minute identically, users allocate daily time across five asymmetric categories:

| Index | Category ID | Display Name | Type | Max Daily Budget | Default | Enforcement Policy |
| :---: | :--- | :--- | :--- | :---: | :---: | :--- |
| `0` | `deep_work` | Deep Work | Positive Goal | `600 min` (`10h`) | `120 min` | Never blocked; tracked as positive completion |
| `1` | `social` | Social | Limit | `240 min` (`4h`) | `60 min` | Enforced when `spent >= limit` (including `0m`) |
| `2` | `learning` | Learning | Positive Goal | `600 min` (`10h`) | `90 min` | Never blocked; tracked as positive completion |
| `3` | `entertainment` | Entertainment | Limit | `240 min` (`4h`) | `45 min` | Enforced when `spent >= limit` (including `0m`) |
| `4` | `utility` | Utility | Conditional Limit | `240 min` (`4h`) | `45 min` | Enforced only when user sets `budget > 0` |

Key principles:

- **Local-first by design:** Usage history, category corrections, content splits, risk predictions, and exports remain on the device in SQLite and `SharedPreferences`.
- **Semantic fairness:** Educational lectures, documentation, and coding repositories inside YouTube or browsers are classified separately from entertainment feeds and short-form video reels.
- **Safety over aggressiveness:** OS settings, system dialogs, keyboards, authentication sheets, OEM sidebars, and financial/UPI apps are excluded via a live-window positive safety gate.

---

## 2. Architecture

Attention Lens uses a dual-runtime architecture pairing a Flutter/Dart application layer with native Android Kotlin services.

```mermaid
flowchart TD
    UI["Flutter UI (17 Screens, 17 Widgets, 5 Theme Modules)"]
    State["Riverpod State (14 Providers, GoRouter)"]
    Services["Domain & ML Services (29 Services, 11 Models)"]
    LocalDB["SQLite v7 (15 Tables, WAL) + SharedPreferences"]
    TFLite["Quantized 1D-CNN TFLite Model (290.4 KB, CPU)"]
    Auth["Firebase Auth (Email / Google Sign-In)"]
    Bridge["Platform Bridge (5 MethodChannels + 3 EventChannels)"]
    NativeState["NativeSnapshotStore + LiveSpendAccumulator"]
    Acc["AttentionAccessibilityService"]
    FGS["AttentionMonitorService (specialUse FGS)"]
    Gate["SystemWindowSafetyGate + OverdrawnDecisionEngine"]
    Catalogs["NeverBlockCatalog + FinancialAppsCatalog + NativeContentRules"]
    Overlay["SingleOverlayCoordinator + BlockOverlayManager"]
    Trace["DecisionTraceRecorder (200-Entry Ring Buffer)"]

    UI --> State
    State --> Services
    Services --> LocalDB
    Services --> TFLite
    State --> Auth
    Services <--> Bridge
    State <--> Bridge
    Bridge <--> NativeState
    Bridge <--> Acc
    Bridge <--> FGS
    Acc --> Gate
    FGS --> Gate
    Catalogs --> Gate
    NativeState --> Gate
    Gate --> Overlay
    Gate --> Trace
```

### 2.1 Flutter / Dart Layers

- **Screens (`17`):** `LoginScreen`, `PermissionScreen`, `AccessibilityGuardScreen`, `CategorizeAppsScreen`, `DashboardScreen`, `StatementScreen`, `InsightsScreen`, `BudgetPlannerScreen`, `TimerScreen`, `NudgeScreen`, `AllowedAppsScreen`, `PermissionsProtectionScreen`, `OverlayDoctorScreen`, `CompatibilityTroubleshooterScreen`, `SettingsScreen`, `NotificationsScreen`, `AccountScreen`.
- **State (`14` Riverpod modules):** `accessibility_provider`, `allowed_apps_provider`, `auth_provider`, `budget_provider`, `coaching_provider`, `insights_provider`, `notification_prefs_provider`, `nudge_provider`, `onboarding_provider`, `permission_provider`, `protection_mode_provider`, `risk_prediction_provider`, `timer_provider`, `usage_provider`.
- **Navigation (`2` router modules):** `GoRouter` with a `ShellRoute` for the 5-tab bar (`Dashboard`, `Statement`, `Timer`, `Insights`, `Settings`), standalone push routes, and per-UID onboarding/auth redirects.
- **Repository (`1` active):** `AuthRepository` (Firebase Auth + Google Sign-In).
- **Services (`29`):**
  - *Categorisation & content:* `AutoCategorizationService`, `ContentClassifier`, `UsageAggregationService`, `UsageOverlapCalculator`, `UsageTrackingService`, `AppIconService`, `FinancialAppsService`.
  - *Budgets & coaching:* `BudgetRulesService`, `BudgetService`, `BudgetCoachService`, `PreExhaustionService`, `HabitDetectionService`, `RiskPredictionService`, `SuggestionEngine`, `EquivalentActivityService`, `NudgeService`.
  - *Enforcement, governance & I/O:* `AccessibilityBridgeService`, `AlarmSchedulerService`, `AllowedAppsPolicy`, `AllowedAppsService`, `BackgroundWorker`, `CompatibilityReportService`, `EnforcementSnapshotService`, `ExportService`, `LocalDbService`, `OverdrawnPresentationCoordinator`, `PermissionGuidance`, `ProtectionModeService`, `ProtectionPolicy`.
- **UI Components (`17` widgets, `5` theme modules):** Reusable Neo-brutalist cards, `AppIcon`, `ProfileAvatarButton`, `StatusBanner`, `TransactionTile`, `AllowedAppSheet`, `BudgetAlertOverlay`, `SubPageHeader`, and WCAG-verified Light/Dark tokens (`SpaceGrotesk` bundled locally).

### 2.2 Native Android Kotlin Components (`28` main + `1` debug)

- **Host & bridge:** `MainActivity` exposes 5 `MethodChannel`s and 3 `EventChannel`s with dedicated background executors (`permissionExecutor`, `appInspectorExecutor`) and a 500 ms permission-bundle cache.
- **Services & tile:** `AttentionAccessibilityService` (live window stack + content cues + `TYPE_ACCESSIBILITY_OVERLAY`), `AttentionMonitorService` (`foregroundServiceType="specialUse"` polling `UsageEvents` and hosting fallback overlays/pre-exhaustion scheduling), `AttentionProtectionTileService` (Quick Settings Payment Mode tile).
- **Safety gate & catalogs:** `SystemWindowSafetyGate`, `OverdrawnDecisionEngine`, `NeverBlockCatalog`, `FinancialAppsCatalog`, `RuntimeSafetyResolver`, `NativeContentRules`, `ActiveWindowRegistry`, `PaymentModeManager`, `NativeSnapshotStore`, `UsageOverlapHelper`.
- **Overlay & media:** `SingleOverlayCoordinator`, `BlockOverlayManager`, `BlockOverlaySpec`, `OverlayInsetsHelper`, `OverlayAudioFocusHelper`.
- **Scheduling, storage & diagnostics:** `AlarmHelper`, `ExactAlarmReceiver`, `BootRescheduleReceiver`, `NotificationActionReceiver`, `NotificationChannelsHelper`, `InstalledAppInspector`, `ExportStorageHelper`, `DecisionTraceRecorder`, `DebugStateDumpReceiver`, and debug-only `DebugApplication` (`StrictMode` + `LeakCanary`).

### 2.3 Platform Channels

| Channel | Type | Purpose |
| :--- | :--- | :--- |
| `com.attentionlens/usage_stats` | `MethodChannel` | Usage queries, `LauncherApps` discovery, OS categories, batched 96 px app icon decoding |
| `com.attentionlens/timer` | `MethodChannel` | Focus timer completion notifications and immediate enforcement re-evaluation |
| `com.attentionlens/alarms` | `MethodChannel` | Exact alarms, foreground monitor lifecycle, operating modes, Payment Mode, permission bundle, Overlay Doctor |
| `com.attentionlens/accessibility` | `MethodChannel` | Accessibility state, snapshot sync, live spend reads, Pause/Dismiss, scrim & audio-focus settings, gate traces |
| `com.attentionlens/export` | `MethodChannel` | `MediaStore.Downloads` save (API 29+), SAF JSON import picker, Android <= 9 fallback save & share intents |
| `com.attentionlens/accessibility_events` | `EventChannel` | Foreground package and sanitized content-classification events |
| `com.attentionlens/permission_events` | `EventChannel` | Event-driven `ContentObserver` notifications on Accessibility settings changes and activity resume |
| `com.attentionlens/package_events` | `EventChannel` | Package add/remove/replace broadcasts for Allowed Apps sync and 30-day reinstall restore |

### 2.4 Onboarding Flow

Per-UID onboarding progress is stored in `SharedPreferences` and guarded by `GoRouter`:

`Login / Sign-up → Permissions (Accessibility optional: Full or Compatibility/Basic) → Accessibility Guard (when Full chosen; Disclosure + Restricted Settings guide) → Categorize Apps → Allowed Apps Review → Dashboard`.

### 2.5 Background Sync Pipeline

1. **Event-driven (Accessibility ON):** `AttentionAccessibilityService` evaluates live `getWindows()` stacks off the main callback thread, reconciles `UsageStatsManager` periodically, and tracks sub-minute live spend.
2. **Foreground Monitor (Accessibility OFF / Basic Mode):** `AttentionMonitorService` polls `UsageEvents` every 1 s when interactive (3 s idle when Accessibility is active) and schedules 5-minute pre-exhaustion alarms.
3. **15-Minute WorkManager Safety Net:** Refreshes aggregated usage, rebuilds `native_enforcement_snapshot_v1`, checks service health, and reschedules background alerts.
4. **Boot & Clock Receivers:** `BootRescheduleReceiver` restores persisted exact alarms and live monitoring across `BOOT_COMPLETED`, `MY_PACKAGE_REPLACED`, `TIME_SET`, `TIMEZONE_CHANGED`, and `DATE_CHANGED`.

---

## 3. Data Model & SQLite Schema

### 3.1 SQLite Database (`attention_lens.db`, Schema v7, WAL Mode)

All 15 tables reside strictly on-device with covering indexes and `PRAGMA journal_mode=WAL`:

| Table | Primary Key / Unique | Columns & Purpose |
| :--- | :--- | :--- |
| `daily_usage` | `UNIQUE(date, category)` | Daily category minutes, `day_of_week`, `is_outlier` (`0`/`1`) |
| `app_category_corrections` | `package_id` | Tier-1 manual user category overrides and `corrected_at` |
| `suggestion_history` | `id` (AI) | Suggestion IDs shown (`shown_at`) and `user_action` outcome |
| `hourly_usage` | `UNIQUE(date, hour, category, package_id)` | Hour-by-app minutes powering 7-day habit detection |
| `content_sessions` | Indexed `(date, package_id)` | `[start_ts, end_ts]` in-app splits: `source`, `domain`, `category`, `content_type`, `confidence` |
| `content_overrides` | `override_key` | Persistent domain/channel category overrides |
| `focus_sessions` | Indexed `(date, category)` | Completed Focus Timer blocks (`minutes`, `completed_at`) |
| `nudge_events` | `id` | Trigger, `category_id`, `overspend_minutes`, `severity`, `equivalent_activity`, `delivered_at`, `user_action` |
| `daily_app_usage` | `UNIQUE(date, package_id, category)` | Daily per-app spend, `app_name`, `category_source`, `confidence`, `is_content_split`, `split_summary` |
| `daily_budget_snapshots` | `date` | Committed/draft ledger (`committed`, `weekend_mode`, `allocations_json`, `committed_at`) |
| `risk_predictions_log` | `id` | Logged EMA risk forecasts (`risk_level`, `risk_score`, `cold_start_fallback`, `burn_rate_mph`, reasoning) |
| `allowed_apps` | `package_id` | Active allow rules (`mode`, `source`, `reason`, `exclude_from_budget`, `daily_allowance_minutes`, `focus_only`, `effective_from`) |
| `allowed_app_history` | `package_id` | 30-day uninstall restoration records (`user_removed`, `removed_at_ms`) |
| `allowed_suggestion_dismissals` | `package_id` | 30-day suppression timestamps for dismissed suggestions |
| `protection_events` | `id` (v7) | Audit log of mode switches, Payment Mode activations, cool-downs, and `system_revoked` changes |

### 3.2 Key `SharedPreferences` Groups

- **Budgets (per Firebase UID):** `budget_allocations_v1`, `budget_weekend_mode`, `budget_committed_date`, `budget_committed_allocations_v1`, `budget_committed_weekend_mode`, `budget_tomorrow_*`, `active_budget_uid`.
- **Timer:** `focus_timer_end_ts`, `focus_timer_category`, `focus_timer_preset_min`, `focus_timer_running`.
- **Notifications & preferences:** `notification_preferences_v1` (including `overlayBackgroundStyle`, `pauseAudioOnOverlay`, `treatFocusMusicAsDeepWork`, `warningThresholdPercent`, quiet hours) and native mirrors.
- **Enforcement & modes:** `native_enforcement_snapshot_v1`, `allowed_rules_snapshot_v1`, `native_live_seconds_<date>`, `native_live_pkg_seconds_<date>`, `native_last_heartbeat_ms`, `protection_mode`, `pre_payment_protection_mode`, `payment_mode_until_ms`, `payment_mode_used_<date>`, `pause_count_<date>`, `pause_until_ts`, `pending_pause_events_json`.
- **Anti-repetition & alarms:** `pre_exhaustion_fired_<cat>_<date>`, `habit_alerts_count_<date>`, `coach_alerts_count_<date>`, `attention_lens_alarms` (`pending_alarms_json`).
- **Content & onboarding:** `content_keywords_json`, `content_overrides_json`, `onboarding_*_<uid>`, `allowed_defaults_version`, `allowed_user_removed_v1`.

---

## 4. Budgets: Commit, Lock & Rollover Rules

Implemented in `BudgetRulesService` (`lib/services/budget_rules_service.dart`):

- **Portfolio bounds:** `deep_work` and `learning` allow `0–600 min` each; `social`, `entertainment`, and `utility` allow `0–240 min` each; total daily allocation across all five categories must satisfy `sum <= 1,440 min` (`24h`).
- **Draft vs. Committed state:** Draft edits remain separate from committed allocations per UID. Once committed for local `YYYY-MM-DD`, Today's budget is locked until `12:00 AM` local midnight (`isLockedToday = !isLoading && committedForDate == todayLocal`). Invalid or stale date keys never falsely lock Today.
- **Effective budget resolution:** Both Dart and native Kotlin enforce the committed budget when Today is locked, otherwise the active draft (falling back to defaults if unset).
- **Tomorrow pre-commit & rollover:** Users can stage and pre-commit Tomorrow independently (including Weekend Mode). At local midnight, Tomorrow promotes automatically into Today.
- **Impulse protection:** Significant relaxations trigger explicit confirmation dialogs before taking effect.
- **Import safety:** Restored JSON backups populate `draft` unless both `budget_committed_today == true` and `committed_for_date == todayLocal`.

---

## 5. Tracking, Overlap Accounting & Risk Engine

### 5.1 Split-Screen & Multi-Window Deduplication

`UsageOverlapCalculator` (Dart) and `UsageOverlapHelper` (Kotlin) compute category totals using half-open interval union sweeps `[start, end)`:

- **Same-category overlap** (e.g., two split-screen `social` apps) counts overlapping wall-clock duration **once**.
- **Cross-category overlap** (e.g., `deep_work` alongside `learning`) credits each active category independently.
- **Duplicate `INTERVAL_DAILY` protection:** Native UsageStats queries merge/deduplicate overlapping daily buckets rather than summing duplicates across midnight boundaries.

### 5.2 Per-Weekday EMA Risk Prediction (`RiskPredictionService`)

For each budgeted category `c` on weekday `w`, up to 30 days of historical rows matching `(w, c)` with `is_outlier = 0` are weighted most-recent first using decay `λ = 0.85`:

```
B_EMA(c, w) = sum(M_i * 0.85^i) / sum(0.85^i)
P_total     = M_spent + burn_rate_per_hour * hours_remaining
R           = P_total / B_EMA(c, w)
```

- **Risk tiers:** `low` (`0.8 <= R < 1.0`), `medium` (`1.0 <= R <= 1.3`), `high` (`R > 1.3`); suppressed when `R < 0.8`.
- **Cold-start fallback:** With fewer than `3` matching non-outlier weekday rows, risk compares `P_total` directly against the daily budget.
- **Caching:** Predictions cache for `30 min` TTL.
- **Suggestions & equivalent activities:** `SuggestionEngine` provides at least `8` non-repeating variants per category-risk cell; `EquivalentActivityService` translates overshoot minutes into concrete real-world equivalents (e.g., book chapters, walks).

### 5.3 Proactive Alerts & Coaching

- **Pre-exhaustion (`PreExhaustionService`):** Computes `t_exhaust = now + remaining / burnRatePerMin` for limit-type categories; schedules an exact warning `5 min` prior (re-scheduled only on `>= 2 min` drift, once per category per day).
- **Habitual window prevention (`HabitDetectionService`):** Scans the prior `7` non-outlier days of `hourly_usage`. If a `social` or `entertainment` app/category exceeds `5 min` in the same clock hour on `>= 4 / 7` days, schedules a nudge `10 min` beforehand (max `2/day`).
- **Completion coach (`BudgetCoachService`):** Evaluates `requiredPace = remaining / hoursLeft` for `deep_work` and `learning` (`completed`, `onTrack`, `behind`, `atRisk`, `impossible`), sending up to `4` check-ins (`09:30`, `13:30`, `16:30`, `19:30`), silenced on completion, respecting quiet hours, and keeping a `30 min` gap from habit alerts.

---

## 6. App Categorisation Chain & Neural Model

### 6.1 7-Tier Priority Waterfall (`categorizer_version = 2`)

Evaluated consistently in Dart (`AutoCategorizationService`) and mirrored in native Kotlin (`OverdrawnDecisionEngine` via `NativeSnapshotStore`):

| Tier | Source | Confidence | Behaviour |
| :---: | :--- | :---: | :--- |
| `1` | `user_correction` | `1.00` | Manual overrides in SQLite `app_category_corrections` (always wins) |
| `2` | `curated_db` | `0.96` | Bundled `assets/app_category_db.json` (**1,170** apps: `247` `deep_work`, `195` `social`, `224` `learning`, `211` `entertainment`, `293` `utility`) |
| `3` | `os_category` | `0.86` | Android API 26+ `ApplicationInfo.category` mapping |
| `4` | `tflite` | `>= 0.65` | Quantized on-device model accepted only when `p_1 >= 0.65` and margin `p_1 - p_2 >= 0.15` |
| `5` | `heuristic` | `0.85` | Longest-first tightened package prefix rules |
| `6` | `keyword` | `0.60–0.68` | Whole-word `\b...\b` multi-word phrase and token matching |
| `7` | `null` | — | Left unresolved (`UNKNOWN_PACKAGE` never triggers false blocking) and queued in `CategorizeAppsScreen` |

### 6.2 Measured App Categorisation Accuracy (`350`-App Benchmark)

Evaluated on `test/data/app_category_eval.json` (`70` apps per category; `247` global + `103` Indian apps):

| Metric | v1.3 Chain | v1.4 7-Tier Chain | Delta |
| :--- | :---: | :---: | :---: |
| **Strict Overall Accuracy** | `189 / 350` (`54.00%`) | **`350 / 350` (`100.00%`)** | **`+46.00 pp`** |
| `deep_work` | `44 / 70` (`62.9%`) | `70 / 70` (`100.0%`) | `+37.1 pp` |
| `social` | `43 / 70` (`61.4%`) | `70 / 70` (`100.0%`) | `+38.6 pp` |
| `learning` | `35 / 70` (`50.0%`) | `70 / 70` (`100.0%`) | `+50.0 pp` |
| `entertainment` | `34 / 70` (`48.6%`) | `70 / 70` (`100.0%`) | `+51.4 pp` |
| `utility` | `33 / 70` (`47.1%`) | `70 / 70` (`100.0%`) | `+52.9 pp` |
| **Fallback-Only (`curated_db` OFF)** | `19 / 26` (`73.1%` precision) | **`221 / 222` (`99.5%` precision)** | `+26.4 pp` |

Why v1.3 underperformed: TFLite ran ahead of curated rules (`ChatGPT -> social` at `0.984`), non-bounded keyword substrings collided (`Clockify -> clock`, `italki -> talk`, `Play Books -> play`), and `37.1%` of Indian/modern apps had no entry.

### 6.3 On-Device Neural Model Card (`assets/models/categorizer.tflite`)

- **Task & contract:** Input `int32[1, 16]` token IDs (`"$appName $packageId"`, lowercased, split on `[\s_\-\.]+`; `[PAD]=0`, `[UNK]=1`, `[CLS]=2`, `[SEP]=3`, `vocab_size = 5,771`), output `float32[1, 5]` softmax probabilities.
- **Architecture:** `Embedding(5771, 48, mask_zero=True)` → parallel `GlobalAveragePooling1D` and `SpatialDropout1D(0.25) → Conv1D(48, k=3, relu) → GlobalMaxPooling1D` → `Concatenate(96)` → `Dropout(0.35)` → `Dense(48, relu)` → `Dropout(0.25)` → `Dense(5)` → temperature scaling (`T = 1.1892`) → `Softmax`.
- **Size & speed:** `288,869` parameters, **`297,400 B` (`290.43 KB`)** quantized via `tf.lite.Optimize.DEFAULT` (`TFLITE_BUILTINS` only, zero Flex ops), **`0.0098 ms` mean / `0.0199 ms` p95** host CPU latency.
- **Training data (`ml_training/`, seed `42`):** `8,788` Play Store CSV rows (GPL-3.0) + `3,553` F-Droid Open Index rows + `81` rule seeds + `92` India/global domain apps; `27` test-overlapping rows removed → `12,419` unique pool (`11,195` balanced augmented train, `1,863` val, `200` balanced held-out test).
- **Standalone TFLite metrics (`ml_training/results/metrics.json`):**
  - Validation (`n=1,863`): accuracy `0.6006`, macro-F1 `0.5543`.
  - Held-out test (`n=200`): accuracy `0.4750`, macro-F1 `0.4880`, ECE `0.1397` (vs. heuristic-only baseline `0.3100` / `0.2692`).
  - Per-class held-out P/R/F1: `deep_work` `0.633/0.475/0.543`, `social` `0.625/0.375/0.469`, `learning` `0.750/0.450/0.563`, `entertainment` `0.500/0.425/0.460`, `utility` `0.296/0.650/0.406`.
  - Selective confidence accuracy: `>= 0.40`: `56.34%` (`71.0%` cov.), `>= 0.60`: `73.97%` (`36.5%` cov.), `>= 0.70`: `73.68%` (`28.5%` cov.), `>= 0.80`: `78.57%` (`21.0%` cov.).
- **Reproducing training:**

```bash
cd ml_training
python3.12 -m venv .venv
.venv/bin/pip install -r requirements.txt
.venv/bin/python build_dataset.py
.venv/bin/python build_vocab.py
.venv/bin/python train.py
.venv/bin/python export_tflite.py
.venv/bin/python evaluate.py
```

Outputs `assets/models/categorizer.tflite`, `assets/models/vocab.txt`, `test/assets/golden_parity.json`, and `ml_training/results/metrics.json`.

---

## 7. Content-Aware Detection

`ContentClassifier` (`lib/services/content_classifier.dart`) and native `NativeContentRules.kt` split sessions inside multi-purpose apps (`YouTube`, `YouTube Music`, `Chrome`, `Firefox`, `Brave`, `Edge`, `Vivaldi`, `Kiwi`, `Reddit`, `Spotify`, `Kindle`) using:

- `assets/content_keywords.json` (`version: 2`, EN/Hindi/Hinglish academic & distraction terms + `14` focus-music terms)
- `assets/domain_categories.json` (`783` curated domains, e.g., `github.com` vs. `*.github.io` blogs and Reddit subreddits)
- `assets/content_rules.json` (`6` extensible app rules including long-form `>= 1800s` boost)
- Optional **Treat focus/study music as Deep Work** toggle (default `false`)
- Conservative **Shorts** classification (`entertainment` unless user overrides the channel)
- **In-RAM search query evaluation:** Queries like `?q=flutter+tutorial` are classified in RAM and never written to SQLite, `SharedPreferences`, or exports.
- **Session smoothing:** `ContentSessionTracker` applies a `5 s` stability debounce and flushes open segments on app switch, screen-off, or service disable.

### 7.1 Benchmark Results (`test/data/content_eval.json`, `228` Cases)

| Metric | Value |
| :--- | :---: |
| Productive (`learning`/`deep_work`) vs. Distraction (`entertainment`/`social`) | **`99.55%` (`222 / 223`)** (CI gate `>= 90%`) |
| 5-category exact match | **`94.74%` (`216 / 228`)** |
| Unresolved labeled predictions | `0` |

Confusion matrix (rows = expected, columns = predicted):

| Expected \ Predicted | `learning` | `deep_work` | `entertainment` | `social` | `utility` |
| :--- | :---: | :---: | :---: | :---: | :---: |
| **`learning`** (114) | **109** | 4 | 1 | 0 | 0 |
| **`deep_work`** (21) | 2 | **19** | 0 | 0 | 0 |
| **`entertainment`** (79) | 0 | 0 | **78** | 1 | 0 |
| **`social`** (9) | 0 | 0 | 2 | **7** | 0 |
| **`utility`** (5) | 0 | 2 | 0 | 0 | **3** |

---

## 8. Enforcement Gate, Never-Block Set & Overlay Behaviour

### 8.1 Positive Enforcement Gate (`SystemWindowSafetyGate`)

Rather than relying on cached event packages or a deny list alone, every overlay decision evaluates the **live sorted window stack** (`AccessibilityService.getWindows()`):

1. Operating mode is `full` or `basic` (never `payment_safe`), master protection is on, snapshot matches today's local date, no 5-min pause (`<= 2/day`) is active, and no 10-second financial cool-down is active.
2. The top-most focused/active `TYPE_APPLICATION` window belongs to a package `P` whose resolved category is explicitly in the overdrawn limit set (`social`, `entertainment`, or `utility` with `budget > 0`). Uncategorised packages return `null` (`UNKNOWN_PACKAGE`) and never block.
3. No blocking `TYPE_SYSTEM`, `TYPE_INPUT_METHOD`, `TYPE_MAGNIFICATION_OVERLAY`, or third-party `TYPE_ACCESSIBILITY_OVERLAY` window is focused or actively overlaid (unfocused collapsed edge-gesture strips `<= 56 px` are clipped and ignored; expanded sidebars dismiss immediately).
4. `P` is not exempted by `AllowedApps`, `NeverBlockCatalog`, dynamic platform signature / `RoleManager` checks, or `FinancialAppsCatalog`.
5. `SingleOverlayCoordinator` grants single-owner mutual exclusion (`TYPE_ACCESSIBILITY_OVERLAY` when connected, `TYPE_APPLICATION_OVERLAY` fallback otherwise, never both) and tracks managers by identity so teardown of one service cannot detach the other.
6. Self-protection: Attention Lens ignores Accessibility events emitted by its own overlay window, never triggers OAuth grace on ordinary Home/app pauses, forces `alpha = 1f` on view reuse, and logs `ADDVIEW_FAILED` if `wm.addView()` fails.

### 8.2 Never-Block Catalog (`assets/never_block.json` + Runtime Signals)

- `76` exact packages, `25` package prefixes, `31` system window title markers, and `28` browser auth/payment host markers.
- Runtime detection covers platform-signed system components, `RoleManager` holders (launcher, dialer, SMS, assistant, emergency), installed accessibility services, settings intent handlers, input methods, credential/biometric sheets, and OEM sidebars (Vivo Smart Sidebar, Samsung Edge Panel, Xiaomi/POCO Game Turbo & floating windows, Oppo/Realme/OnePlus Smart Sidebar, Motorola Sidebar).
- Windows launched by Attention Lens for explicit OAuth/Settings flows receive a short grace window cleared immediately on resume.

### 8.3 Overlay Layout, Bounds, Scrims & Audio Focus

Implemented in `BlockOverlayManager`, `BlockOverlaySpec`, `OverlayInsetsHelper`, and `OverlayAudioFocusHelper`:

- **Edge-to-edge single-pass bounds:** Excludes `statusBars().top` and 3-button `tappableElement` navigation bars when active, without subtracting `WindowInsets.Type.systemGestures()` (`fitInsetsTypes = 0`, `FLAG_LAYOUT_IN_SCREEN`, `LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS`). Leaves Android gesture navigation (back swipe, home, recents, shade pull-down) working while consuming 100% of touches across edges and corners inside the covered area.
- **Scrim styles (configurable in Settings):** **Light dim (default, ~35% black `0x5909090B`)**, **No dim (`0x00000000`)**, **Dark (~80% black `0xCC09090B`)**.
- **Transient audio focus:** When **"Pause sound while the overlay is shown"** is enabled (default on), requests `AUDIOFOCUS_GAIN_TRANSIENT` on display and abandons it on every removal path (`dismiss`, `onUnbind`, `onDestroy`, `onInterrupt`, `ACTION_SCREEN_OFF`, Payment Mode).
- **Compact centered card & atomic copy:** `cardWidth = min(windowWidth - 32dp, 420dp)`, `maxHeight <= 90%`, unified `4/8/12/16/20 dp` scale, single summary line (`"<spent> min used · <limit> min limit · <over> min over"`), equivalent activity, suggestion, optional goals line, pinned **Go Home** + side-by-side Focus CTAs, and single-line **Hold to pause 5 min (X/2 left)** (`1.5s` hold). `OverlayRenderModel` computes every displayed number from one snapshot atomically.

### 8.4 Decision Trace & Overlay Doctor

`DecisionTraceRecorder` logs every decision under logcat tag `AttentionLensGate` and persists a **200-entry** JSON ring buffer with canonical reason codes (`SHOWN`, `CATEGORY_NOT_OVERDRAWN`, `UNKNOWN_PACKAGE`, `ALLOWED_APP`, `NEVER_BLOCK`, `FINANCIAL_APP`, `PAUSED`, `MODE_MINIMAL`, `PROTECTION_FLAG_OFF`, `SNAPSHOT_STALE`, `SNAPSHOT_MISSING`, `SERVICE_NOT_CONNECTED`, `NO_OVERLAY_PERMISSION`, `SYSTEM_WINDOW_ON_TOP`, `GATE_VERIFY_FAILED`, `RATE_LIMITED`, `ALREADY_CONSUMED`, `ADDVIEW_FAILED`, `CONTENT_PENDING`, `SCREEN_OFF_OR_LOCKED`).

In-app **Settings → Permissions & Protection → Overlay Doctor** (`OverlayDoctorScreen`) displays live health, budgets/spend (`m:ss`), recent decisions, **"Test overlay now"** (3 s card), debug-only **"Simulate overdrawn"**, and redacted diagnostic JSON export. Debug builds also expose `com.attentionlens.attention_lens.DEBUG_DUMP_STATE`.

### 8.5 Verified Enforcement Timing (Android 16 Physical Check)

| Scenario (`Social = 1 min`) | Full Mode (`TYPE_ACCESSIBILITY_OVERLAY`) | Basic Mode (`TYPE_APPLICATION_OVERLAY`) | Payment-Safe Mode |
| :--- | :---: | :---: | :---: |
| Open already-overdrawn app | `1.77 s` | `1.52 s` | Suppressed (`MODE_MINIMAL`) |
| Cross limit inside app | `4.53 s` | `4.45 s` | Suppressed (`MODE_MINIMAL`) |
| Go Home → reopen | `1.73 s` | `0.76 s` | Suppressed (`MODE_MINIMAL`) |

Centering verified on `720 x 1600`: frame `[0, 75][720, 1600]`, horizontal margins `34 px` / `34 px` (`0 px` delta), vertical margins `319 px` / `320 px` (`1 px` delta), RGB scrim over white surface `(255,255,255)` / `(169,169,170)` / `(58,58,60)`.

---

## 9. Operating Modes & Banking/UPI Compatibility

Financial apps execute their own integrity checks; some refuse to launch when *any* third-party `AccessibilityService` is enabled or when an overlay window is attached. Attention Lens removes avoidable triggers and offers one-tap escape hatches:

| Mode | Accessibility Service | Overlay | Content Detection | Best For |
| :--- | :---: | :---: | :---: | :--- |
| **Full Protection** | Enabled | `TYPE_ACCESSIBILITY_OVERLAY` | Active (YouTube/browsers) | Everyday use with automatic financial bypass |
| **Basic Mode** | Off | `TYPE_APPLICATION_OVERLAY` | Unavailable | Strict banking/UPI apps that check enabled Accessibility list |
| **Payment / Minimal** | Off (`disableSelf()`) | None | Unavailable | Active transactions; passive stats only |

- **Zero footprint when idle:** No 1px, transparent, or `GONE` keep-alive overlay windows are ever attached when idle or over financial apps.
- **Financial detection (`assets/financial_apps.json` + `RuntimeSafetyResolver`):** `29` verified packages (BHIM, Google Pay, PhonePe, Paytm, CRED, MobiKwik, major Indian banks, brokers, wallets, DigiLocker, Google Authenticator), `19` package keyword hints, `8` app-label hints, plus dynamic `upi://pay` intent handlers and NFC `HOST_APDU_SERVICE` payment services. Editable inside **Allowed Apps**.
- **Hands-off financial window:** When a financial app is foreground (plus a **10-second** post-exit cool-down), Attention Lens skips all Accessibility node traversal, omits `flagIncludeNotImportantViews`, draws no overlays or toasts, and suppresses heads-up notifications.
- **One-tap Payment Mode:** Quick Settings tile, Dashboard control, notification action, and Settings. Runs up to **15 minutes** (default cap **6/day**), calls `disableSelf()`, logs to `protection_events`, and posts a **"Back to full protection"** reminder when expired.
- **Troubleshooter:** **Settings → Banking & UPI Compatibility** (`CompatibilityTroubleshooterScreen`) shows live status of common triggers, FAQ, quick mode actions, and exports a redacted compatibility JSON (`attention_lens_compat_*.json`).

---

## 10. Permissions & Why Each Is Needed

| Permission | Declared In | Purpose |
| :--- | :--- | :--- |
| `PACKAGE_USAGE_STATS` | Manifest | Daily/hourly/event usage tracking and split-screen reconciliation |
| `BIND_ACCESSIBILITY_SERVICE` | Service | Optional Full-mode live window safety gate, fast blocking, and YouTube/browser content detection |
| `SYSTEM_ALERT_WINDOW` | Manifest | Fallback `TYPE_APPLICATION_OVERLAY` in Basic mode or when Accessibility is unavailable |
| `POST_NOTIFICATIONS` | Manifest | Android 13+ focus, pre-exhaustion, habit, coach, and Payment Mode alerts |
| `USE_FULL_SCREEN_INTENT` | Manifest | Last-resort overrun alert when both Accessibility and Overlay permissions are denied |
| `SCHEDULE_EXACT_ALARM` | Manifest | Exact timing for pre-exhaustion, habit, and coach check-ins (inexact fallback if denied) |
| `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS` | Manifest | Prevents aggressive OEM suspension of background enforcement |
| `FOREGROUND_SERVICE` / `FOREGROUND_SERVICE_SPECIAL_USE` | Manifest | Runs `AttentionMonitorService` (`specialUse`) and WorkManager on Android 14+ |
| `RECEIVE_BOOT_COMPLETED` | Manifest | Restores alarms and monitoring after reboot, updates, and clock/timezone changes |
| `WAKE_LOCK` | Manifest | WorkManager background execution |
| `INTERNET` | Manifest | Firebase Auth / Google Sign-In only (no behavioral telemetry sent) |
| `WRITE_EXTERNAL_STORAGE` (`maxSdkVersion="28"`) | Manifest | Public `Downloads` export on Android 9 and below (`MediaStore.Downloads` used on API 29+) |

**Play-compliant app discovery:** Uses scoped `<queries>` intents (`MAIN`/`LAUNCHER`, `BROWSABLE http/https`, `PROCESS_TEXT`, JSON handlers, `upi`, NFC HCE) plus `LauncherApps` — **no `QUERY_ALL_PACKAGES`**.

---

## 11. Allowed Apps

Managed via `AllowedAppsScreen`, `AllowedAppsService`, `AllowedAppsPolicy`, and `assets/allowed_defaults.json`:

- **Rule modes:** `Always allowed` (optional `exclude_from_budget`), `Focus Timer only`, and `Daily allowance` (`daily_allowance_minutes`).
- **Curated defaults:** `12` locked `system_essentials` (never removable), `7` default allowed essentials, and a one-tap Communication preset (`15` packages).
- **Anti-bypass activation:** Adding `deep_work`, `learning`, or `utility` apps takes effect immediately; adding `social` or `entertainment` applies after a **15-minute cool-down** when Today's budget is unlocked, or at **next local midnight (`12:00 AM`)** when Today is committed.
- **Lifecycle memory:** Uninstalled allowed apps remain restorable for **30 days** (`allowed_app_history`); dismissed suggestions stay hidden for **30 days** (`allowed_suggestion_dismissals`).
- **Performance:** Isolate-offloaded search/filter with diacritic folding and a shared `140`-entry icon LRU cache.

---

## 12. Local-AI Export Format (Schema 2.0.0)

`ExportService` generates a self-describing **18-key JSON document** off the main isolate (`compute()`), saved to `Downloads` via `MediaStore.Downloads` (API 29+) or SAF picker:

- **Top-level keys:** `meta` (schema version, device metadata, ISO-8601 local offset, date range, 12-field `record_counts`), `ai_readme`, `taxonomy`, `user_settings`, `daily_summary`, `hourly_usage`, `app_usage`, `content_sessions`, `focus_sessions`, `nudge_events`, `risk_predictions`, `ema_baselines`, `habit_windows`, `category_corrections`, `suggestion_history`, `allowed_apps`, `protection_events`, and `derived_insights`.
- **Privacy defaults:** Account UID/email/name excluded unless opted in (`includeAccountInfo: false`); personal content overrides excluded unless opted in; raw search queries never exist in persistence.
- **Machine-readable references:** See [docs/export_schema_v2.json](docs/export_schema_v2.json) and [docs/sample_export_v2.json](docs/sample_export_v2.json) (both verified by automated unit tests).

---

## 13. Firebase Usage & Privacy

Verified directly against `pubspec.yaml` and `lib/`:

- **Packages in use:** `firebase_core`, `firebase_auth`, and `google_sign_in` only. `cloud_firestore` is **not** a dependency and is not imported anywhere in `lib/`.
- **Data boundary:**
  - *Leaves device:* Firebase Authentication identity credentials/profile metadata solely for Email/Password or Google Sign-In.
  - *Stays strictly on-device:* App usage stats, hourly logs, content sessions, category corrections, EMA baselines, risk scores, budgets, Focus Timer sessions, Allowed Apps rules, protection audit events, and decision traces.
  - *Never stored anywhere:* Raw browser URLs, search query strings, video titles, password/OTP fields, or incognito/private tabs.
- **Legacy `firestore.rules`:** Kept in the repository with default-deny (`allow read, write: if false;`), owner-only `/users/{uid}` checks, append-only `usageLogs`, immutable `riskPredictions`, and restricted `nudgeEvents` updates. Because the app no longer connects to Firestore, no behavioral data is written there.
- **Config security:** `android/app/google-services.json`, `lib/firebase_options.dart`, `android/key.properties`, and keystores are excluded by `.gitignore`; `.example` templates are committed instead.

---

## 14. Performance & Size Results

### 14.1 Runtime, UI & Background CPU (`--profile`)

- **Focus Timer idle burn:** Replaced continuous `ScaleTransition` pulse with a timestamp-anchored `1 Hz` `CustomPaint` ring in a `RepaintBoundary` → dropped idle 7-second frame count from **`367` frames (~52 fps)** to **`9` frames (~1.2 Hz)** (**`-97.5%`**).
- **Accessibility CPU:** Moved evaluation to a single-thread `decisionExecutor`, cached snapshot JSON by revision, throttled content node traversal to `>= 1/s`, and compiled immutable `HashSet` safety catalogs → dropped `52.1%–62.0%` bursts to **`0.0%` steady-state** over Chrome/GitHub (`0.0%–4.0%` on active transitions).
- **Scroll smoothness (emulator `--profile`, 4 flings/screen):** Dashboard `0 / 156` UI frames `> 16.67 ms` (`Dart|BUILD` p95 `0.14 ms`), Insights `0 / 169` (`p95 0.74 ms`), Permissions & Protection `0 / 210` (`p95 0.54 ms`), Allowed Apps `0 / 86` (`p95 7.98 ms` UI frame), Statement `2 / 166` (`0 > 32 ms`, `p95 0.38 ms` with `40 ms` / `<= 18` batched icon RPCs).
- **Cold start & memory:** Emulator cold launch dropped from `7,071 / 5,110 / 3,032 ms` (v1.4) to `4,094 / 2,184 / 1,989 ms` (v1.6); PSS dropped from `270,986 KB` (v1.3) to `180,071 KB` (v1.4), settling at `214,219 KB` PSS / `299,848 KB` RSS with the cross-screen `140`-entry icon LRU cache.

### 14.2 Release APK Optimization (R8 + Resource Pruning + GPU JNI Exclusion)

| Artifact | Pre-v1.7 Baseline | Post-v1.7 Optimized | Delta |
| :--- | :---: | :---: | :---: |
| `app-arm64-v8a-release.apk` | `33,409,862 B` (`31.86 MiB`) | `26,370,497 B` (`25.15 MiB`) | **`-21.07%`** |
| `app-armeabi-v7a-release.apk` | `28,680,130 B` (`27.35 MiB`) | `22,345,273 B` (`21.31 MiB`) | **`-22.09%`** |
| `app-x86_64-release.apk` | `36,814,060 B` (`35.11 MiB`) | `29,578,089 B` (`28.21 MiB`) | **`-19.66%`** |
| `app-release.apk` (universal) | `86,327,470 B` (`82.33 MiB`) | `72,127,973 B` (`68.79 MiB`) | **`-16.45%`** |
| `classes.dex` (arm64 uncomp.) | `6,940,008 B` | `3,850,024 B` | **`-44.52%`** |
| `resources.arsc` (arm64 uncomp.) | `812,980 B` | `97,888 B` | **`-87.96%`** |
| `libtensorflowlite_gpu_jni.so` | `2,501,208 B` | `0 B` (excluded) | **`-100.0%`** |
| `assets/flutter_assets/` | `877,703 B` | `629 KB` | **`-29.0%`** |

Irreducible native/AOT floor on `arm64-v8a`: `libflutter.so` (`11.58 MB`), stripped `libapp.so` (`7.34 MB`), CPU `libtensorflowlite_jni.so` (`4.32 MB`), and core DEX (`4.30 MB`).

---

## 15. UI & Accessibility Guidelines

- **Design system:** High-contrast Neo-brutalist theme with bundled `SpaceGrotesk` weights (`400`, `500`, `600`, `700`; zero runtime network font fetching) and crisp borders/hard shadows (`opaqueSurface`).
- **WCAG AA contrast:** Verified automatically in `test/contrast_tokens_test.dart` (`>= 4.5:1` text, `>= 3.0:1` borders, `alpha == 1.0` on semantic banners/chips across Light & Dark themes — e.g., `lightAccentText` `#9D174D` `~7.7:1`, `darkAccentText` `#F9A8D4` `~8.6:1`).
- **Responsive layout & scaling:** Tested down to `240 dp` split-screen widths, `1.5x` accessibility text scaling, landscape, tablets, notches/cutouts, and Light/Dark status-bar icon brightness pairing.
- **Touch targets & semantics:** Minimum `48 dp` controls, `ExcludeSemantics` on decorative icon fallbacks, labeled profile avatar (`"Profile and account"`), and `FontFeature.tabularFigures()` on countdowns.

---

## 16. Testing

- **Static analysis:** `flutter analyze --fatal-infos` (`0` issues).
- **Flutter suite (`flutter test --no-pub`):** `144 / 144` tests across `25` suites covering budgets/rollover, 7-tier categorisation (`350`-app eval), content classification (`228`-case eval), EMA risk & suggestions, habit detection, coaching, Allowed Apps, protection modes, export v2 schema parity, contrast tokens, and golden widget checks.
- **Native Kotlin / Robolectric (`./gradlew :app:testDebugUnitTest`):** `79 / 79` tests across `6` suites: `SystemWindowSafetyGateTest` (`40`), `OverdrawnDecisionEngineTest` (`17`), `BlockOverlaySpecTest` (`8`), `OverlayRegressionAndTraceTest` (`7`), `OverlayLayoutAndTouchRobolectricTest` (`4`), `InstalledAppInspectorTest` (`3`).
- **Android Lint (`:app:lintDebug`):** `0` errors (`8` non-fatal warnings).
- **Soak script:** `scripts/soak_test.sh` supports `--smoke` and `--duration 1800` modes with connected ADB devices (`meminfo`, `batterystats`, StrictMode, LeakCanary, zero-overlay checks).
- **Release preflight:** `dart run tool/preflight.dart` checks forbidden/unignored files, secret patterns, file sizes (`> 5 MB`), Markdown file count, and image links.

---

## 17. Build & Release Instructions

### 17.1 Prerequisites

- Flutter `3.44.x` (Dart SDK `^3.12.0`), Android SDK / JDK 17 (`AGP 8.7.3`, `Kotlin 2.3.20`, `Google Services 4.3.15`).
- Your own Firebase project (Email/Password and Google Sign-In enabled).

### 17.2 Local Configuration

1. Copy `android/app/google-services.json.example` → `android/app/google-services.json` and `lib/firebase_options.dart.example` → `lib/firebase_options.dart`, and fill in your Firebase project values — **or** run `flutterfire configure`.
2. For signed releases, copy `android/key.properties.example` → `android/key.properties` (or export `ANDROID_KEYSTORE_PATH`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD`). If omitted, `android/app/build.gradle.kts` falls back safely to debug signing.
3. Run `flutter pub get`.

### 17.3 Release Commands

```bash
# Universal APK (obfuscated)
flutter build apk --release --obfuscate --split-debug-info=build/symbols

# Split-per-ABI APKs (smaller per-device downloads)
flutter build apk --release --split-per-abi --obfuscate --split-debug-info=build/symbols

# Size breakdown
flutter build apk --release --target-platform android-arm64 --analyze-size
```

**Distribution notes:** `RESOURCE_CONFIGURATIONS` is pruned to `en` and `libtensorflowlite_gpu_jni.so` is excluded (CPU inference only). For Google Play submission, justify `BIND_ACCESSIBILITY_SERVICE`, `PACKAGE_USAGE_STATS`, `SYSTEM_ALERT_WINDOW`, and `FOREGROUND_SERVICE_SPECIAL_USE` explicitly in the Play Console policy declarations.

---

## 18. Condensed Changelog

- **`v1.7.2`** — Edge-to-edge single-pass overlay bounds (`systemGestures` excluded from clamping), 3 scrim styles (`Light dim` default / `No dim` / `Dark`), transient `AUDIOFOCUS_GAIN_TRANSIENT` coordination, compact centered card with single-line pause pill and atomic `OverlayRenderModel`, Robolectric layout/touch/audio tests.
- **`v1.7.1`** — Fixed passive collapsed OEM edge strips suppressing Full-mode overlays and unconditional `onPause()` OAuth grace; fixed self-overlay dismissal strobe, translucent rebind frame, cross-service `SingleOverlayCoordinator` tracking, `INTERVAL_DAILY` bucket double-counting, and `syncedPackageMinutes` merge; added `AttentionLensGate` 200-entry ring buffer, `DebugStateDumpReceiver`, and `OverlayDoctorScreen`.
- **`v1.7.0`** — Positive `SystemWindowSafetyGate`, versioned `never_block.json` & `financial_apps.json`, runtime `upi://pay`/NFC HCE detection, 3 operating modes (`Full`, `Basic`, `Payment-safe`), 15m Payment Mode (`<= 6/day`) + Quick Settings tile, Banking/UPI Troubleshooter + redacted export, R8/GPU/locale optimization (`-21.1%` arm64 APK), `StrictMode`/`LeakCanary`, soak script, and 6-stage codebase cleanup (removed 132 unrelated files, 9 dead Dart files, 11 unused dependencies, and lint errors).
- **`v1.6.0`** — Shared `AppIconService`/`AppIcon` (`140`-entry LRU, persistent uninstalled thumbnails), `UsageAggregationService`, expanded content classification (`783` domains, EN/HI/Hinglish keywords, `99.55%` macro accuracy), two-section `PermissionsProtectionScreen` with `3s` hold + `10m` cool-down, SQLite `v7` (`protection_events`, `content_type`), Export v2 updates, and `ProfileAvatarButton`.
- **`v1.5.0`** — Play-compliant `LauncherApps` + `<queries>` discovery, `AllowedAppsScreen`/`AllowedAppBottomSheet`, `allowed_defaults.json`, SQLite `v6`, `Always`/`Focus only`/`Daily allowance` modes, anti-bypass `15m`/midnight cooldowns, 30-day reinstall restore & suggestion dismissals, `package_events` stream.
- **`v1.4.0`** — `BlockOverlaySpec` redesign, `OverdrawnPresentationCoordinator` (fixed `/nudge/hard` route), zero-polling `ContentObserver` permissions + Android 13+ Restricted Settings card, bundled `SpaceGrotesk`, SQLite WAL + indexes, 1-Hz Focus Timer (`-97.5%` frames), 7-tier categorisation (`100%` 350-app benchmark), WCAG AA tokens.
- **`v1.3.0`** — Native Kotlin enforcement (`AttentionAccessibilityService`, `AttentionMonitorService`, `BlockOverlayManager`, `OverdrawnDecisionEngine`, `NativeSnapshotStore`), 3-tier overlay fallback, live second-by-second accounting, `0m`/`1m` fine steppers, Guard Interventions metrics.
- **`v1.2.0`** — Per-UID onboarding & Accessibility Guard flow, explicit Draft vs. Committed daily budget lock + Tomorrow pre-commit, `MediaStore.Downloads`/SAF Export v2.0.0 with `compute()` isolation.
- **`v1.1.0`** — Pre-exhaustion alerts, `SuggestionEngine`, 7-day habit prevention, completion feasibility coach, split-screen overlap deduplication, content-aware categorisation engine, pause/boot receivers.

---

## 19. Known Limitations & Android OS Constraints

- **Paused videos & screen-off audio:** Android `AccessibilityService` cannot directly inspect an external app's hidden decoder/pause state or screen-off background playback. `ContentSessionTracker` mitigates this via a `5 s` debounce, lifecycle flushes, and `UsageStatsManager` reconciliation.
- **Strict banking/UPI apps:** Some financial apps refuse to run while *any* third-party `AccessibilityService` is enabled in Android settings. Attention Lens provides Basic Mode and one-tap Payment Mode (`disableSelf()`), but Android prevents any app from programmatically re-enabling its own Accessibility service—returning to Full mode requires a one-tap trip to Accessibility settings.
- **Standalone ML lexical ceiling:** Short opaque app names without metadata limit standalone TFLite accuracy (`47.50%` held-out); the 7-tier cascade mitigates this via `user_correction`, `curated_db`, `os_category`, and calibrated thresholds (`>= 0.65`, margin `>= 0.15`).
- **Account deletion flow:** `AccountScreen` contains an unimplemented TODO for full Firebase account deletion + local DB wipe.
- **Binary floor:** Flutter engine + Dart AOT + CPU TFLite runtime + core Play Services account for ~88% of the `25.15 MiB` `arm64-v8a` release APK.
- **Hardware coverage:** Physical verification has been completed primarily on Android 16 (Vivo) and Android 15 emulator (Pixel 7); multi-OEM physical matrix checks (Samsung, Xiaomi, Oppo/OnePlus, Motorola) remain recommended across Android updates.

---

## 20. Troubleshooting

- **Overlay not appearing over an overdrawn app:** Open **Settings → Permissions & Protection → Overlay Doctor** (`OverlayDoctorScreen`). Check operating mode (Payment-safe suppresses overlays by design), heartbeat freshness, snapshot date/age, resolved category, and the latest `AttentionLensGate` reason code. Tap **Test overlay now** to verify rendering independently of the gate.
- **Banking or UPI app displays a security warning:** Open **Settings → Banking & UPI Compatibility** to verify `0` lingering overlays and inspect other enabled accessibility services. Use **Payment Mode (15m)** for a single transaction or switch to **Basic Mode (No Accessibility)** permanently.
- **Accessibility toggle greyed out (Android 13+):** Open **App Info → ⋮ (top-right) → Allow restricted settings**, then return to Accessibility settings and enable Attention Lens.
- **Background enforcement killed on OEM skins:** Disable battery optimization for Attention Lens and enable vendor Autostart / background lock settings surfaced inside **Permissions & Protection**.
- **Debug state dump (debug builds only):**
  `adb shell am broadcast -a com.attentionlens.attention_lens.DEBUG_DUMP_STATE -n com.attentionlens.attention_lens/.DebugStateDumpReceiver`
