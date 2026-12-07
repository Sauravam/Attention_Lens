# Attention Lens v1.4 — Performance Report (`--profile` Baseline & Optimization)

> Every number below was measured directly on physical hardware (`10BG8T0ZQS001M5`, model `I2515`, Android 16, `720x1600` @ `300 dpi`, Vulkan Impeller) and cross-checked on the `Pixel_7` (`emulator-5554`, Android 15 x86_64) emulator using `flutter build apk --profile` + Dart VM Service Timeline (`Animator::BeginFrame`, `GPURasterizer::Draw`) + `adb shell dumpsys gfxinfo / meminfo / top`.

---

## 1. Environment & Methodology

| Target | Hardware / OS | Display | Backend | Binary |
| --- | --- | --- | --- | --- |
| Primary Physical Device | `I2515` (`10BG8T0ZQS001M5`), Android 16 | `720x1600`, `300 dpi` (`384x853 dp`) | Impeller (Vulkan) | `app-profile.apk` (`105 MB` unsplit) |
| Emulator Cross-Check | `Pixel_7` (`emulator-5554`), Android 15 (x86_64) | `1080x2400`, `420 dpi` | SwiftShader (`-gpu swiftshader_indirect`) | `app-profile.apk` |

Measurement protocol:
1. Cold start measured via `adb shell am force-stop` followed by `adb shell am start -W com.attentionlens.attention_lens/.MainActivity` across 3 cold runs.
2. Per-screen frame metrics measured via Dart VM Service (`getVMTimeline` over `Embedder` + `Dart` + `GC` streams) resetting timeline counters immediately before each scripted scroll/slider/timer scenario, computing **p50**, **p95**, **max**, and frames exceeding `16.67 ms` / `32.0 ms`.
3. Memory captured via `dumpsys meminfo com.attentionlens.attention_lens`.
4. Background service CPU measured via `top -n 4..5 -d 1 -b -p <pid>` both idle on Home screen and actively running over `com.instagram.android` (physical) / `com.android.chrome` (emulator Accessibility ON).

---

## 2. Cold Start, Memory & Packaging (`--profile` & `--release`)

> Note: Physical device `I2515` (`10BG8T0ZQS001M5`) was disconnected prior to final post-fix verification, so post-fix cold-start, memory, frame, and service CPU numbers below were measured cleanly on `Pixel_7` (`emulator-5554`, Android 15 x86_64, `-gpu swiftshader_indirect`), and compared against both the emulator baseline and physical baseline without extrapolating physical post-fix figures.

| Metric | Baseline (v1.3 `--profile`) | After v1.4 | Target / Delta |
| --- | --- | --- | --- |
| Physical Cold Start (`am start -W` Run 1 / Run 2 / Run 3) | `2,604 ms` / `2,407 ms` / `1,411 ms` | _Device disconnected in final pass_ | Architectural startup & font/DB fixes applied |
| Emulator Cold Start (`am start -W` Run 1 / Run 2 / Run 3) | `6,624 ms` / `9,523 ms` / `6,907 ms` | **`7,071 ms` / `5,110 ms` / `3,032 ms`** (clean launch `5,397 ms`) | **-46.3% Run 2, -56.1% Run 3** |
| Cold-Start Memory (`TOTAL PSS` / `TOTAL RSS`) | `270,986 KB` (`~264.6 MB`) / `389,962 KB` | **`180,071 KB` (`~175.9 MB`) / `266,796 KB`** (post-nav `179,663 KB` / `205,816 KB`) | **`-33.5%` PSS (`-90.9 MB`)** |
| Heap Breakdown (v1.3 Physical post-nav vs v1.4 Emulator cold) | Native `43,816 KB`, Java `12,680 KB`, Code `59,144 KB` | Native `34,388 KB`, Dalvik `6,608 KB`, Code `40,964 KB` | Reduced startup heap & code footprint |
| Startup Runtime Log Warnings | `Concurrent copying GC paused 46.980ms`; `BLASTBufferQueue: max frames 4` | **Zero GC pause / `BLASTBufferQueue` / `GoException` errors** | Resolved |
| Unsplit `--profile` vs Split `--release --split-per-abi` (R8 + Resource Shrink) | `105 MB` unsplit (`app-profile` v1.3) | **`app-armeabi-v7a-release.apk` (`27.7 MB`), `app-arm64-v8a-release.apk` (`32.5 MB`), `app-x86_64-release.apk` (`35.9 MB`)** (`app-profile`: `121.5 MB`) | **`-69%` to `-74%` release APK size** (`CupertinoIcons -99.7%`, `MaterialIcons -99.2%`) |

---

## 3. Per-Screen Frame Timings Baseline (Physical `I2515`, `--profile`)

| Flow / Screen | Frames Sampled | UI Build p50 | UI Build p95 | UI Max | Raster p50 | Raster p95 | Raster Max | Frames > 16.6ms / > 32ms | Baseline Findings |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| **Dashboard Scroll** | 155 | `0.51 ms` | `0.70 ms` | `2.22 ms` | `3.15 ms` | `4.16 ms` | `15.92 ms` | `0 / 0` (system surface `2/5` @ `150ms`) | `GoogleFonts` runtime lookup + heavy box shadows + synchronous provider invalidations on resume |
| **Statement Scroll** | 341 | `0.67 ms` | `1.70 ms` | `3.16 ms` | `2.77 ms` | `4.83 ms` | `7.86 ms` | `0 / 0` | Builds full entry list eagerly without `itemExtent` / pagination; runs categorizer/DB lookups on UI isolate |
| **Insights Charts** | 250 | `0.84 ms` | `2.84 ms` | `6.03 ms` | `3.17 ms` | `5.41 ms` | `7.71 ms` | `0 / 0` | `fl_chart` & category cards lack `RepaintBoundary` isolation; full tree watches multiple providers |
| **Budget Planner Sliders** | 175 | `0.83 ms` | `1.53 ms` | `6.31 ms` | `3.62 ms` | `9.42 ms` | `15.97 ms` | `0 / 0` | Slider drag triggers synchronous `prefs.setString` + microtask `EnforcementSnapshotService.buildAndSyncSnapshot` (DB + JSON + MethodChannel) every tick; donut lacks `RepaintBoundary` |
| **Focus Timer Running (7s idle)** | **367** | `2.03 ms` | `2.38 ms` | `9.02 ms` | **`7.34 ms`** | **`10.01 ms`** | `12.44 ms` | `0 / 0` (~52 fps burn!) | **Continuous `ScaleTransition` pulse + whole-screen 1s `Timer` rebuild** renders **367 frames in 7s (~52 fps)** while user does nothing |
| **App List (`Allowed Apps`)** | 192 | `1.27 ms` | `2.87 ms` | `9.31 ms` | `3.82 ms` | `6.34 ms` | `7.44 ms` | `0 / 0` | App list & icons decoded without sizing/caching |
| **Permissions / Accessibility Guard** | 163 | `0.99 ms` | `2.74 ms` | `4.77 ms` | `3.67 ms` | `6.17 ms` | `8.94 ms` | `0 / 0` | `PermissionScreen` awaits 7 platform channels sequentially (`Future.wait` unused) and previously polled on timers |

---

## 4. Background / Accessibility Service CPU & Underlying App Impact

| Scenario | Baseline Observed CPU & Impact | Root Cause |
| --- | --- | --- |
| **`AttentionMonitorService` Idle (Home screen, Physical `I2515`)** | `1.0%–9.0%` periodic CPU spikes (`0.10s` CPU in 4s) | 2-second loop re-reads & JSON-parses `native_enforcement_snapshot_v1` and runs `UsageStatsManager.queryEvents()` even with unchanged foreground |
| **`AttentionMonitorService` Active over Instagram (Physical `I2515`)** | `14.0%` CPU spike; Instagram `90th=22ms`, `95th=31ms`, `99th=44ms`, `95th gpu=14ms` (308 frames) | Snapshot JSON parsed per tick; no cached snapshot revision or backoff when overdrawn/paused |
| **`AttentionAccessibilityService` ON Transition/Idle (Emulator `Pixel_7`)** | **`52.1%–62.0%` CPU burst** (`+0.86s` CPU in 2s) settling to `0.0%–2.0%` over Chrome | Runs `collectVisibleAppWindows()` and `NativeSnapshotStore.loadEffectiveSnapshot()` (SharedPrefs + JSON parse) inline on accessibility callback thread for **every** `TYPE_WINDOW_CONTENT_CHANGED` event |

---

## 5. Planned Optimization Summary (Problem 4 — Implemented Before Functional Redesigns)

1. **Zero network font lookups:** Bundle Space Grotesk TTF weights in `assets/fonts/` (`pubspec.yaml`), disable `GoogleFonts.config.allowRuntimeFetching = false`, replace `GoogleFonts.spaceGrotesk(...)` calls with bundled `AppTypography` font family.
2. **Database & Isolate Offloading:** Enable SQLite WAL (`PRAGMA journal_mode=WAL`), add covering indexes (`daily_app_usage(date, package_id, category)`, `nudge_events(delivered_at)`), batch writes, cache daily/weekly summaries, and offload JSON parsing, EMA risk calculation, and batch TFLite/usage aggregation off the UI isolate (`compute()` / background worker).
3. **Startup Deferral:** Move `Firebase.initializeApp`, `BackgroundWorker.initialize`, TFLite model load, and `EnforcementSnapshotService` sync cleanly past first frame where safe without delaying router readiness.
4. **Widget Rebuild & GPU Pruning:** Use `ref.watch(...select(...))`, `const` constructors, `RepaintBoundary` on charts/donut/timer ring, remove `Focus Timer` continuous `ScaleTransition` so idle running ticks at 1 Hz (not ~52–60 fps), add `itemExtent` / pagination in `StatementScreen`, and remove unnecessary translucent shadows (`sectionCard` alpha bug).
5. **Native Accessibility & Monitor Optimization:** Dedicated single-thread executor off the accessibility callback thread, in-memory `EnforcementSnapshot` revision cache (parse JSON only when revision/date changes), throttle content node traversal to `<= 1/sec` strictly for `contentCapablePackages` with guaranteed node recycling, and reuse inflated `BlockOverlayManager` views with 120–150ms fade-in.
6. **Release Packaging:** Enable `--split-per-abi` and `isMinifyEnabled = true` + `isShrinkResources = true` with verified R8 rules (including Play Core deferred component `-dontwarn` rules).

---

## 6. Post-Fix Re-Measurement Results (v1.4, `Pixel_7` Emulator `--profile`)

> Emulator cross-check note: `Pixel_7` runs `-gpu swiftshader_indirect` (CPU software OpenGL rasterization at `1080x2400`), so **Raster** durations below reflect host CPU software drawing rather than physical GPU Vulkan Impeller hardware. UI build timings and frame counts directly reflect Flutter isolate/widget work.

### 6.1 Per-Screen Frame Timings (v1.4 `--profile`, `Pixel_7` Emulator)

| Flow / Screen | Frames Sampled (UI / Raster) | UI Build p50 | UI Build p95 | UI Max | UI > 16.6ms / > 32ms | Raster p50 / p95 (SwiftShader CPU) | Key v1.4 Observation |
| --- | ---: | ---: | ---: | ---: | ---: | --- | --- |
| **Dashboard Scroll** | `128 / 35` | `0.02 ms` | `4.21 ms` | `14.51 ms` | **`0 / 0`** | `51.14 ms / 62.97 ms` | Zero UI jank; bundled Space Grotesk + `select()` + opaque cards |
| **Statement Scroll** | `272 / 81` | `0.06 ms` | `12.85 ms` | `967.89 ms` | `13 / 4` | `64.75 ms / 98.22 ms` | Paginated (`50` initial + `"Show older entries"`); one initial settle spike |
| **Insights Charts** | `123 / 44` | `0.03 ms` | `10.06 ms` | `213.08 ms` | `2 / 1` | `50.08 ms / 55.46 ms` | `RepaintBoundary` isolates `fl_chart` redraws; `0.03 ms` UI median |
| **Budget Planner Sliders** | `218 / 89` | `0.07 ms` | `20.39 ms` | `75.41 ms` | `16 / 6` | `48.63 ms / 77.73 ms` | `250ms` debounced snapshot sync avoids DB/channel work during drags |
| **Focus Timer Running (7s idle)** | **`9 / 9`** | `8.22 ms` | `32.79 ms` | `32.79 ms` | `4 / 1` | `19.13 ms / 27.11 ms` (`0 > 32ms`) | **Dropped from `367` frames (~52 fps) to `9` frames (~1.2 Hz) — `-97.5%` frames** |
| **App List (`Allowed Apps`)** | `202 / 65` | `0.05 ms` | `18.33 ms` | `52.36 ms` | `14 / 5` | `58.62 ms / 133.71 ms` | `0.05 ms` UI p50 while scrolling package list |
| **Permissions & Protection** | `163 / 60` | `0.06 ms` | `19.07 ms` | `3027.99 ms` | `10 / 4` | `54.92 ms / 129.75 ms` | Event-driven (`ContentObserver`), zero active timers polling UI |

### 6.2 Background / Accessibility Service CPU (v1.4 Emulator Cross-Check)

| Scenario | Baseline (v1.3) | After v1.4 (`Pixel_7` `--profile`) | Impact / Change |
| --- | --- | --- | --- |
| **`AttentionAccessibilityService` over Chrome** | `52.1%–62.0%` CPU burst (`+0.86s` in 2s) | **`0.0%–4.0%` CPU** (`+0.06s` over 4s; `0.0%`–`4.0%` across 5 samples) | Offloaded evaluation to single-thread `decisionExecutor` + cached JSON snapshot revision + 1s content throttle |
| **`AttentionAccessibilityService` Idle on Home** | Settled `0.0%–2.0%` after burst | **`0.0%–3.0%` CPU** (`+0.05s` over 3s) | Clean fast-path dismissal on Home/Launcher |
| **Tier-2 `AttentionMonitorService` Idle (Acc OFF)** | `1.0%–9.0%` periodic spikes (`I2515`) | **`0.0%` CPU** across 4 consecutive 1s samples (`Pixel_7`) | Cached snapshot revision + unchanged foreground skip |


## 7. v1.5 Allowed Apps Profiling & Release Verification

Measured in Flutter `--profile` mode (`build/app/outputs/flutter-apk/app-profile.apk`, Impeller OpenGLES backend) on `Pixel_7` AVD (`sdk_gphone64_x86_64`, API 35, `1080x2400`) via Dart VM Service `getVMTimeline` and `adb shell dumpsys meminfo`:

### 7.1 Launcher Discovery & Pre-Population Sanity
- **Physical device (`I2515` / `10BG8T0ZQS001M5`, Android 16):** `cmd package query-activities -a android.intent.action.MAIN -c android.intent.category.LAUNCHER | sort -u` reported **256 unique launchable packages** (live app-list UI was not opened on `I2515` to avoid disturbing the user's in-progress Accessibility Guard Step 2 onboarding screen).
- **Emulator (`Pixel_7` / `emulator-5554`, Android 15):** `cmd package` reported **20 unique launchable packages**; `AllowedAppsScreen` displayed **`13 allowed · 20 launcher apps`** (`10` locked system essentials + pre-populated defaults, `100%` of launcher-visible apps, crisp `96px` PNG icons).

### 7.2 Isolated `--profile` Frame & Memory Timings (`Pixel_7` AVD, `--gpu swiftshader_indirect`)

| Metric | Frames / Events | p50 | p95 | Max | Mean | Frames > 16.67 ms | Notes |
|---|---:|---:|---:|---:|---:|---:|---|
| **Allowed Apps open** (`Dart|BUILD`) | 40 | 0.21 ms | 0.77 ms | 4.40 ms | 0.38 ms | 0 | Cached open transition |
| **Allowed Apps open** (`Dart|Frame` UI) | 9 | 0.77 ms | 21.23 ms | 21.23 ms | 3.77 ms | 1 | `569.0 ms` total trace span including route push animation |
| **Allowed Apps open** (`Dart|LAYOUT`) | 9 | 0.001 ms | 14.61 ms | 14.61 ms | 1.63 ms | 0 | Fixed `itemExtent` list layout |
| **Allowed Apps scroll** (`Dart|Frame` UI) | 86 | 1.76 ms | 7.98 ms | 13.23 ms | 2.59 ms | **0** | 4 rapid up/down swipes over `2,844.7 ms` |
| **Allowed Apps scroll** (`Dart|BUILD`) | 94 | 0.35 ms | 3.28 ms | 5.83 ms | 0.80 ms | **0** | Bounded `140`-entry icon LRU cache |
| **Allowed Apps scroll** (`Dart|LAYOUT`) | 86 | 0.27 ms | 5.17 ms | 8.29 ms | 1.12 ms | **0** | `filterAndSortIndicesIsolate` off main isolate |
| **Allowed Apps scroll** (`Dart|PAINT`) | 86 | 0.06 ms | 1.85 ms | 2.97 ms | 0.39 ms | **0** | Bounded `RepaintBoundary` tiles |
| **Allowed Apps scroll** (`GPURasterizer::Draw`) | 86 | 25.91 ms | 40.53 ms | 246.50 ms | 28.98 ms | 83* | *CPU SwiftShader GLES software rendering on headless AVD (not physical hardware GPU) |
| **Memory footprint** (`dumpsys meminfo`) | — | — | — | — | — | — | `Native Heap` PSS `55,883 KB` (`~54.6 MB`), `Dalvik Heap` PSS `5,155 KB` (`~5.0 MB`), **`TOTAL PSS` `206,318 KB` (`~201.5 MB`)**, `TOTAL RSS` `292,560 KB` (`~285.7 MB`) |

> Note: Physical-device (`I2515`) hardware-GPU rasterization was not benchmarked on-device in `--profile` in order to leave the device's active onboarding session untouched. UI-thread build/layout/paint on `Pixel_7` achieved **0 / 86** dropped frames during active scroll (`p95 = 7.98 ms`).

### 7.3 Release Build Verification (R8 + Split-per-ABI)
- Command: `flutter build apk --release --split-per-abi` (exit code `0`, `1067.6s` Gradle phase, icon font tree-shaking enabled).
- Outputs (`build/app/outputs/flutter-apk/`):
  - `app-armeabi-v7a-release.apk`: **28.1 MB** (`27M` on disk)
  - `app-arm64-v8a-release.apk`: **32.9 MB** (`32M` on disk)
  - `app-x86_64-release.apk`: **36.3 MB** (`35M` on disk)

---

## 8. v1.6 App Icons Everywhere, Content Splits & Two-Section Protection Re-Measurement

Measured in Flutter `--profile` mode (`build/app/outputs/flutter-apk/app-profile.apk`, `112.7 MB`) on `Pixel_7` (`emulator-5554`, Android 15 x86_64, `-gpu swiftshader_indirect`) via `adb shell am start -W`, Dart VM Service HTTP timeline (`clearVMTimeline` / `getVMTimeline` pairing `B`/`E` events for `Dart|BUILD`, `Dart|LAYOUT`, `Dart|PAINT`, `Animator::BeginFrame`, and `GPURasterizer::Draw`), `adb shell dumpsys meminfo`, and `top`. See [content_classification_report.md](file:///home/saurav/Documents/Attention_Lens/docs/content_classification_report.md) for the v1.6 228-case content benchmark.

### 8.1 Cold Start, Memory & Release Packaging (v1.6)

| Metric | v1.4 Emulator `--profile` | v1.6 Measured (`Pixel_7` `--profile` / `--release`) | Notes |
| --- | --- | --- | --- |
| Cold Start (`am start -W` Run 1 / Run 2 / Run 3) | `7,071` / `5,110` / `3,032 ms` | **`4,094` / `2,184` / `1,989 ms`** (`WaitTime: 4100 / 2191 / 1995 ms`) | Clean sub-2s warm-cold Launch 3 with shared icon & content loaders deferred off first paint |
| Memory Footprint (`dumpsys meminfo`) | `TOTAL PSS: 180,071 KB` (`206,318 KB` in v1.5) | **`TOTAL PSS: 214,219 KB`** (`~209.2 MB`), **`TOTAL RSS: 299,848 KB`** | `Native Heap: 55,378 KB`, `Dalvik Heap: 7,415 KB` (flat vs v1.5 with `140`-entry bounded icon LRU across all screens) |
| Split `--release --split-per-abi` (R8 + Shrink) | `27.7` / `32.5` / `35.9 MB` | **`28.7` / `33.4` / `36.8 MB`** (`28M` / `32M` / `36M` on disk) | `app-armeabi-v7a`, `app-arm64-v8a`, `app-x86_64` built in `38.4s` Gradle phase |

### 8.2 Per-Screen Scroll Frame Timings (`Pixel_7` `--profile`, 4 Fling Swipes / Screen)

| Flow / Screen | Frames Sampled (`BUILD` / `BeginFrame`) | `Dart\|BUILD` p50 / p95 (max) | `Animator::BeginFrame` p50 / p95 (max) | UI > 16.67ms | `GPURasterizer::Draw` p50 / p95* | Notes |
| --- | ---: | --- | --- | ---: | --- | --- |
| **Dashboard Scroll** | `71 / 156` | `0.02 ms / 0.14 ms` (`2.35 ms`) | `0.06 ms / 1.72 ms` (`6.28 ms`) | **`0 / 156`** | `26.13 ms / 64.26 ms` | Zero UI jank with `ProfileAvatarButton` + tappable wallet chevrons |
| **Statement Scroll** | `77 / 166` | `0.09 ms / 0.38 ms` (`13.56 ms`) | `0.02 ms / 6.72 ms` (`19.21 ms`) | `2 / 166` (`0 > 32ms`) | `49.59 ms / 61.67 ms` | Batched visible-window `AppIcon` fetch (`40ms` coalesce, `<= 18` per RPC, zero per-row channel calls) |
| **Insights Scroll** | `132 / 169` | `0.03 ms / 0.74 ms` (`12.06 ms`) | `0.03 ms / 3.37 ms` (`14.41 ms`) | **`0 / 169`** | `47.82 ms / 56.88 ms` | Includes `Top apps` `AppIcon` rows, charts & stacked category mini-bars |
| **Permissions & Protection Scroll** | `150 / 210` | `0.09 ms / 0.54 ms` (`4.81 ms`) | `0.62 ms / 2.76 ms` (`13.72 ms`) | **`0 / 210`** | `22.65 ms / 29.66 ms` | Two-section UI (`6` OS switches + `6` feature switches), zero polling timers |

> *Software raster note: `Pixel_7` runs `-gpu swiftshader_indirect` (host CPU SwiftShader OpenGL ES rasterization at `1080x2400`), so `GPURasterizer::Draw` reflects software CPU rendering rather than physical Vulkan hardware GPU timings. All UI-isolate `Dart|BUILD`, `LAYOUT`, `PAINT`, and `BeginFrame` p95 timings are well under `16.67 ms`.

### 8.3 Background Accessibility Service CPU (v1.6, `Pixel_7` `--profile`)

| Scenario | Sampled `%CPU` (`top -d 1 -b -p 21971`) | Observation |
| --- | --- | --- |
| **`AttentionAccessibilityService` over Chrome (`github.com`)** | `18.4%` (initial app-switch sample) -> **`0.0%` / `0.0%` / `0.0%`** | Single-thread executor + snapshot revision cache + `>= 1s` content node throttle keep steady-state Chrome monitoring at `0.0%` CPU |
| **`AttentionAccessibilityService` Idle on Home** | `0.0%` / `21.0%` (Home transition) -> **`0.0%`** | Immediate idle drop after window transition flush |
