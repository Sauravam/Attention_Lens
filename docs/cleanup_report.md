# Attention Lens v1.7 — Codebase Cleanup & Secrets Audit Report

> Executed cleanly in staged commits on branch `v1.7-hardening` (preserving `main` at `6650cb4` with zero git history rewriting). Every stage was verified with `flutter analyze --fatal-infos`, `flutter test --no-pub`, and `flutter build apk --release --split-per-abi`.

---

## 1. Staged Removal Summary

### Stage 1 — Repo Hygiene & `.gitignore`
- Hardened [.gitignore](file:///home/saurav/Documents/Attention_Lens/.gitignore) to ignore `.tmp/`, `*.apk`, `*.aab`, `**/build/`, `/build/symbols/`, `key.properties`, `**/*.jks`, `**/*.keystore`, `**/*.p12`, `**/*service-account*.json`, `.env`, and `.env.*`.
- Removed **132 tracked files (~96 MB)** of unrelated AudioRelay Java application and bundled OpenJDK runtime committed in `6650cb4`: `lib/app/` (`31 MB`, including `audiorelay.jar`) and `lib/runtime/` (`65 MB`).
- Removed tracked Gradle HTML build report (`android/build/reports/problems/problems-report.html`), untracked Flutter run logs (`flutter_01.log`, `flutter_02.log`), stale IntelliJ files (`.idea/`, `attention_lens.iml`, `android/attention_lens_android.iml`), and empty directories (`.tmp/`, `architecture/`, `lib/dev_tools/`).

### Stage 2 — Dead Dart Code & Unreachable Symbols
- Removed **9 unreachable / dead Dart files**:
  - `lib/providers/categorization_provider.dart`, `lib/models/category_correction.dart`
  - `lib/repositories/budget_repository.dart`, `insights_repository.dart`, `nudge_repository.dart`, `usage_repository.dart`
  - `lib/services/hard_nudge_overlay.dart`
  - `lib/widgets/neubrutalist_card.dart`
  - `lib/models/weekly_insight.dart`
- Removed dead symbols inside active files:
  - `overlayMain()`, `_HardNudgeOverlayApp`, and `GoogleFonts.config.allowRuntimeFetching` in [main.dart](file:///home/saurav/Documents/Attention_Lens/lib/main.dart).
  - Unused `InsightsState`, `InsightsNotifier`, and `insightsProvider` in [insights_provider.dart](file:///home/saurav/Documents/Attention_Lens/lib/providers/insights_provider.dart).
  - Unused `todayIsOutlierProvider`, `RiskPredictionNotifier`, and `riskPredictionProvider` in [risk_prediction_provider.dart](file:///home/saurav/Documents/Attention_Lens/lib/providers/risk_prediction_provider.dart).
  - Unused `PermissionStatusCard` in [permission_tiles.dart](file:///home/saurav/Documents/Attention_Lens/lib/widgets/permission_tiles.dart).
  - Unused legacy `NudgeNotifier` methods (`checkForNudges`, `recordNudgeAction`, `dismissNudge`, `updatePreference`) in [nudge_provider.dart](file:///home/saurav/Documents/Attention_Lens/lib/providers/nudge_provider.dart).
  - Legacy v1 `exportDatabase()`, `importDatabase()`, and `ImportResult` (superseded by `ExportService` + `exportV2RawData`/`importV2RawData`) in [local_db_service.dart](file:///home/saurav/Documents/Attention_Lens/lib/services/local_db_service.dart).

### Stage 3 — Unused Dependencies & Legacy Build Workarounds
- Removed **11 unused direct packages** (27 packages total including transitives) from [pubspec.yaml](file:///home/saurav/Documents/Attention_Lens/pubspec.yaml):
  `cloud_firestore`, `riverpod_annotation`, `fl_chart`, `freezed_annotation`, `json_annotation`, `google_fonts`, `uuid`, `disable_battery_optimization`, `system_alert_window`, `cupertino_icons`, `path_provider`.
- Removed deprecated `jcenter()` mirror from [android/build.gradle.kts](file:///home/saurav/Documents/Attention_Lens/android/build.gradle.kts), deleted `android/gradle/init.d/fix_jcenter.gradle`, removed `android.enableJetifier=true` from [gradle.properties](file:///home/saurav/Documents/Attention_Lens/android/gradle.properties), and removed unused `com.tl.systemalertwindow` rules from [proguard-rules.pro](file:///home/saurav/Documents/Attention_Lens/android/app/proguard-rules.pro).

### Stage 4 — Unused Assets, Icons & Duplicate Fonts
- Removed unreferenced bundled assets (`assets/images/logo_light.png`, `logo_dark.png`, `launcher_fg_dark.png`, `launcher.svg`, `assets/icons/Icon.svg`), identical unused `mipmap-*/ic_launcher_round` duplicates (`13` files, since `AndroidManifest.xml` specifies `android:roundIcon="@mipmap/ic_launcher"`), and duplicate Android-only TTF copies under `android/app/src/main/assets/fonts/`.
- Updated [BlockOverlayManager.kt](file:///home/saurav/Documents/Attention_Lens/android/app/src/main/kotlin/com/attentionlens/attention_lens/BlockOverlayManager.kt) to load `flutter_assets/assets/fonts/SpaceGrotesk-{Regular,Medium,Bold}.ttf` directly, resolving both font duplication and the silent `SpaceGrotesk-Medium.ttf` fallback bug.

### Stage 5 — Android Lint, Resource & Manifest Cleanup
- Removed redundant manual `RescheduleReceiver` manifest entry in [AndroidManifest.xml](file:///home/saurav/Documents/Attention_Lens/android/app/src/main/AndroidManifest.xml) (already merged by `work-runtime`), resolving `:app:lintDebug` `[MissingClass]` failure.
- Consolidated `drawable-v21/launch_background.xml` into [drawable/launch_background.xml](file:///home/saurav/Documents/Attention_Lens/android/app/src/main/res/drawable/launch_background.xml), fixed MediaStore `Cursor` close handling in [ExportStorageHelper.kt](file:///home/saurav/Documents/Attention_Lens/android/app/src/main/kotlin/com/attentionlens/attention_lens/ExportStorageHelper.kt), removed `Build.VERSION_CODES.M` obsolete SDK checks (`minSdk = 24`), removed API-26 `InlinedApi` constant warnings in `< O` branches, and dropped the unused `net.sqlcipher.**` keep rule in [proguard-rules.pro](file:///home/saurav/Documents/Attention_Lens/android/app/proguard-rules.pro).
- Result: `./gradlew :app:lintDebug` improved from **1 error, 30 warnings** to **0 errors, 14 warnings**.

### Stage 6 — Smoke Test & Documentation Hygiene
- Replaced the placeholder `expect(true, isTrue)` in [widget_test.dart](file:///home/saurav/Documents/Attention_Lens/test/widget_test.dart) with a real theme-aware `LoginScreen` smoke test.

---

## 2. Kept Deliberately (Do-Not-Break Decisions)

- **`firebase.json`, `firestore.rules`, `android/app/google-services.json`, `lib/firebase_options.dart`**: Kept intact so Firebase Auth, Google Sign-In, and project rule configuration continue working without disruption.
- **`assets/models/categorizer.tflite`, `vocab.txt`, `app_category_db.json`, `content_keywords.json`, `domain_categories.json`, `content_rules.json`, `allowed_defaults.json`**: Active native/Flutter runtime assets.
- **`ml_training/*.py`, `ml_training/data/*.csv`, `ml_training/results/*`**: Kept for model reproducibility & calibration audit (`ml_training/.venv/` & `ml_training/data/raw/` remain gitignored).
- **`assets/images/launcher_fg_light.png` & `flutter_launcher_icons`**: Kept for adaptive icon generation (`dev_dependency` only; not bundled in release APKs).
- **`lib/services/budget_service.dart` & `NeubrutalistDecorations.sectionCard`**: Kept because existing unit/contrast tests (`test/enforcement_snapshot_test.dart`, `test/contrast_tokens_test.dart`) exercise them directly.
- **`android/app/proguard-rules.pro` active rules**: TFLite, Firebase, WorkManager, Flutter Local Notifications, and native plugin rules kept verified (further tightened in Part 3).

---

## 3. Secrets & Sensitive Data Audit

A full scan of both the working tree and existing git commit (`6650cb4`) found:
- **Zero private signing keys, keystores, passwords, service-account keys, or `.env` files** (`*.jks`, `*.keystore`, `key.properties`, `*.p12`, `*.key`, `service-account*.json`, app `*.pem`).
- **Standard Firebase public Android client config in tracked `6650cb4`**:
  - `android/app/google-services.json` and `lib/firebase_options.dart` contain public Firebase client identifiers (`project_id: "attention-lens"`, `mobilesdk_app_id`, OAuth web `client_id` without `client_secret`, and restricted Android API key).
  - **History note**: Git history was **not** rewritten (`6650cb4` untouched per policy). For production hardening, keep `AIza...` keys restricted in Google Cloud Console by Android package name (`com.attentionlens.attention_lens`) + release SHA-1 certificate fingerprint.

---

## 4. Measured Size Impact Through Stage 6

| Artifact / Footprint | Baseline (Pre-v1.7) | After Cleanup (Stage 5/6) | Delta |
| --- | ---: | ---: | ---: |
| `app-armeabi-v7a-release.apk` | `28,680,130 B` | `26,124,800 B` | **`-2,555,330 B` (`-8.9%`)** |
| `app-arm64-v8a-release.apk` | `33,409,862 B` | `30,788,998 B` | **`-2,620,864 B` (`-7.8%`)** |
| `app-x86_64-release.apk` | `36,814,060 B` | `34,209,583 B` | **`-2,604,477 B` (`-7.1%`)** |
| Workspace total (`du -sh .`) | `5.4 GB` | `4.0 GB` | **`-1.4 GB`** (excl. Part 3 R8/JNI/shrinks) |
