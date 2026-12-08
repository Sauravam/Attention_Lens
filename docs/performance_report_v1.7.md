# Attention Lens v1.7 — Performance, Size & Battery Report

> Baseline metrics were captured prior to v1.7 changes (`main` / `4fcd129`). Post-optimization metrics reflect the verified `v1.7-hardening` release builds (Stages 1–6 cleanup + R8 narrowing + unused GPU JNI exclusion + English resource pruning + `--obfuscate --split-debug-info=build/symbols`) and `--analyze-size`.

---

## 1. Environment & Methodology

- **Physical Device (Baseline Diagnostic):** `vivo I2515` (`10BG8T0ZQS001M5`), Android 16 (SDK 36), `versionName 1.0.42`. *(Device was detached from ADB prior to Part 3 final APK run; hardware soak and live post-v1.7 `meminfo`/`batterystats` metrics can be collected immediately upon reconnect via [scripts/soak_test.sh](file:///home/saurav/Documents/Attention_Lens/scripts/soak_test.sh).)*
- **Release Size & Tree Attribution:** `flutter build apk --release --split-per-abi --obfuscate --split-debug-info=build/symbols`, universal `flutter build apk --release --obfuscate --split-debug-info=build/symbols`, and `flutter build apk --release --target-platform android-arm64 --analyze-size`.
- **Debug Diagnostics:** `DebugApplication` (`android/app/src/debug/kotlin/.../DebugApplication.kt`) enables `StrictMode` thread/VM policy logging alongside `com.squareup.leakcanary:leakcanary-android:2.14` (`debugImplementation` only; zero bytes in release).

---

## 2. Baseline vs Post-v1.7 Optimization Comparison

| Metric | v1.6 Baseline (Pre-v1.7) | v1.7 Post-Optimization | Delta |
| --- | ---: | ---: | --- |
| `app-arm64-v8a-release.apk` | `33,409,862 B` (`31.86 MiB`) | **`26,370,497 B` (`25.15 MiB`)** | **`-7,039,365 B` (`-21.07%`)** |
| `app-armeabi-v7a-release.apk` | `28,680,130 B` (`27.35 MiB`) | **`22,345,273 B` (`21.31 MiB`)** | **`-6,334,857 B` (`-22.09%`)** |
| `app-x86_64-release.apk` | `36,814,060 B` (`35.11 MiB`) | **`29,578,089 B` (`28.21 MiB`)** | **`-7,235,971 B` (`-19.66%`)** |
| `app-release.apk` (universal) | `86,327,470 B` (`82.33 MiB`) | **`72,127,973 B` (`68.79 MiB`)** | **`-14,199,497 B` (`-16.45%`)** |
| `classes.dex` (arm64 uncompressed) | `6,940,008 B` | **`3,850,024 B`** | **`-3,089,984 B` (`-44.52%`)** |
| `classes2.dex` (arm64 uncompressed) | `453,136 B` | **`452,272 B`** | `-864 B` (`-0.19%`) |
| `resources.arsc` (arm64 uncompressed) | `812,980 B` | **`97,888 B`** | **`-715,092 B` (`-87.96%`)** |
| `lib/arm64-v8a/libapp.so` (uncompressed) | `8,520,592 B` | **`7,340,944 B`** | **`-1,179,648 B` (`-13.84%`)** |
| `lib/arm64-v8a/libtensorflowlite_gpu_jni.so` | `2,501,208 B` | **`0 B` (excluded)** | **`-2,501,208 B` (`-100%`)** |
| `lib/arm64-v8a/libtensorflowlite_jni.so` | `4,320,472 B` | `4,320,472 B` (CPU runtime) | Irreducible TFLite CPU core |
| `lib/arm64-v8a/libflutter.so` | `11,579,872 B` | `11,579,872 B` | Irreducible Flutter engine |
| `assets/flutter_assets/` (`--analyze-size`) | `877,703 B` (`857 KB`) | **`629 KB`** | **`-249 KB` (`-29.0%`)** |
| `MaterialIcons-Regular.otf` (tree-shaken) | `1,645,184 B` raw | **`17,560 B`** (`98.9%` pruned) | Tree-shaken |
| Repo total footprint (`du -sh .`) | `5.4 GB` | **`4.0 GB`** | **`-1.4 GB`** |
| `flutter analyze --fatal-infos` | `0` issues | **`0` issues** | Clean |
| `flutter test --no-pub` | `129` passing | **`137` passing** (+8 v1.7 suites) | All passing |
| Gradle `:app:testDebugUnitTest` | Pass (`27` cases pre-v1.7) | **`67` passing** (+40 gate/mode cases) | All passing |
| Gradle `:app:lintDebug` | `1 error, 30 warnings` | **`0` errors** | Resolved |

---

## 3. Binary Tree & Irreducible Floor Analysis (`--analyze-size`)

Inside the `26,370,497 B` (`29,227,717 B` uncompressed, 514 files) `arm64-v8a` release APK:

- **`23.24 MB` uncompressed native + AOT core (`79.5%` of uncompressed APK):**
  - `lib/arm64-v8a/libflutter.so`: `11,579,872 B` (Flutter engine + Impeller + Skia + Dart VM runtime).
  - `lib/arm64-v8a/libapp.so`: `7,340,944 B` (stripped Dart AOT snapshot: `package:flutter` `3 MB`, `package:attention_lens` `1 MB`, Dart core libraries, Riverpod, GoRouter, Firebase Auth, TFLite FFI).
  - `lib/arm64-v8a/libtensorflowlite_jni.so`: `4,320,472 B` (XNNPACK / CPU TFLite runtime; `libtensorflowlite_gpu_jni.so` `2.50 MB` was safely excluded because GPU delegation is never used).
- **`4.30 MB` uncompressed DEX (`classes.dex` `3,850,024 B` + `classes2.dex` `452,272 B`):** shrunk by `44.5%` after tightening [proguard-rules.pro](file:///home/saurav/Documents/Attention_Lens/android/app/proguard-rules.pro) and removing unused plugins (`cloud_firestore`, `google_fonts`, `system_alert_window`, etc.).
- **`97,888 B` `resources.arsc` (`-88.0%`):** achieved via `resourceConfigurations += listOf("en")` in [build.gradle.kts](file:///home/saurav/Documents/Attention_Lens/android/app/build.gradle.kts) and removing duplicate launcher PNG/SVG assets.
- **`629 KB` `flutter_assets`:** led by quantized `categorizer.tflite` (`297,400 B`), `SpaceGrotesk` 4 weights (`277 KB`), curated databases (`~98 KB`), `vocab.txt` (`44.5 KB`), and `NOTICES.Z` (`114 KB`).

Because `libflutter.so`, `libtensorflowlite_jni.so`, `libapp.so`, and core Firebase Auth/WorkManager DEX bytecode form an **~88% irreducible native/AOT runtime floor**, per-ABI split reductions measured **`-19.7%` to `-22.1%`** (`-21.07%` on `arm64-v8a`, `-22.09%` on `armeabi-v7a`) without dropping required on-device ML or authentication features. Further major reduction would require removing TFLite C++ runtime (`4.32 MB` `.so`) or Firebase/Play Services.

---

## 4. TFLite Quantization & Categorisation Verification

- **Model (`assets/models/categorizer.tflite`):** Already exported cleanly with `tf.lite.Optimize.DEFAULT` dynamic range quantization and `TFLITE_BUILTINS` only (`0` Flex ops, `297,400 B`), per [export_tflite.py](file:///home/saurav/Documents/Attention_Lens/ml_training/export_tflite.py).
- **Python Evaluation (`ml_training/.venv/bin/python ml_training/evaluate.py`):**
  - `val_tflite` (`n=1863`): accuracy `0.6006`, macro-F1 `0.5543`.
  - `test_heldout_tflite_only` (`n=200`): accuracy `0.4750` (vs heuristic-only baseline `0.3100`), selective accuracy at confidence `>= 0.80` = `0.7857`.
- **Dart Categorisation Benchmark (`test/auto_categorization_test.dart`):**
  - `350/350 (100.00%)` overall and `70/70 (100.0%)` across every category on `test/data/app_category_eval.json` (`221/222`, `99.5%` precision without curated DB fallback).

---

## 5. Runtime, Battery, Allocation & Live Soak Verification

- **Kotlin Hot-Path Hardening:**
  - `NeverBlockCatalog`, `FinancialAppsCatalog`, and `SystemWindowSafetyGate` use compiled immutable `HashSet` / `object` lookups (`O(1)` per event, zero per-event regex compilation or JSON parsing).
  - `AttentionAccessibilityService.collectLiveWindows()` pre-sizes `ArrayList` and reuses one stack `Rect` per event while strictly skipping `flagIncludeNotImportantViews` and financial node traversal (`>= 10s` cool-down).
- **Hardware Baseline vs Pending Post-v1.7 Re-run:**
  - Pre-v1.7 `vivo I2515` baseline (`adb shell dumpsys meminfo`): `TOTAL PSS: 150,371 KB`, `TOTAL RSS: 149,152 KB`, `Views: 27`; `com.vivo.upslide`, `VivoDisplayOverlay`, `NotificationShade`, `InputMethod`, and `com.android.credentialmanager` verified in live window dump.
  - Automated soak harness created at [scripts/soak_test.sh](file:///home/saurav/Documents/Attention_Lens/scripts/soak_test.sh) (`--duration 1800` / `--smoke` modes); re-attach `vivo I2515` over USB ADB and execute `./scripts/soak_test.sh` to collect post-v1.7 `meminfo`, `batterystats`, StrictMode, LeakCanary, and 0-overlay soak logs.
