# Attention Lens v1.7 — Performance, Size & Battery Report

> Baseline metrics captured cleanly prior to v1.7 optimization changes. Post-v1.7 numbers will be populated after Part 1–4 implementation and hardware verification on connected device `vivo I2515` (`10BG8T0ZQS001M5`, Android 16 / SDK 36).

---

## 1. Environment & Methodology

- **Physical Device**: `vivo I2515` (`10BG8T0ZQS001M5`), Android 16 (SDK 36), Impeller Vulkan.
- **APK Measurement**: `flutter build apk --release --split-per-abi` (and `--target-platform android-arm64 --analyze-size` for binary tree attribution).
- **Window & Battery Verification**: `adb shell dumpsys window windows`, `adb shell dumpsys meminfo com.attentionlens.attention_lens`, `adb shell dumpsys batterystats com.attentionlens.attention_lens`.

---

## 2. Recorded Baselines vs Post-v1.7 Targets

| Metric | v1.6 Baseline (Pre-v1.7) | v1.7 Post-Optimization | Delta |
| --- | --- | --- | --- |
| `app-arm64-v8a-release.apk` | `33,409,862 B` (`31.86 MiB`) | _Pending Part 3_ | — |
| `app-armeabi-v7a-release.apk` | `28,680,130 B` (`27.35 MiB`) | _Pending Part 3_ | — |
| `app-x86_64-release.apk` | `36,814,060 B` (`35.11 MiB`) | _Pending Part 3_ | — |
| `app-release.apk` (universal) | `86,327,470 B` (`82.33 MiB`) | _Pending Part 3_ | — |
| `classes.dex` (arm64 release APK, uncompressed) | `6,940,008 B` (+ `classes2.dex` `453,136 B`) | _Pending Part 3_ | — |
| `resources.arsc` (arm64 release APK) | `812,980 B` | _Pending Part 3_ | — |
| `lib/arm64-v8a/` total (arm64 release APK) | `27,060,504 B` (`libflutter` 11.58 MB, `libapp` 8.52 MB, `libtensorflowlite_jni` 4.32 MB, `libtensorflowlite_gpu_jni` 2.50 MB, `libdartjni` 131 KB) | _Pending Part 3_ | — |
| `assets/flutter_assets/` total (`--analyze-size`) | `877,703 B` (`assets/images` 221 KB, `assets/fonts` 142 KB, `assets/models` 321 KB) | _Pending Part 3_ | — |
| Repo total footprint (`du -sh .`) | `5.4 GB` | _Pending Part 4_ | — |
| `vivo I2515` `dumpsys meminfo` (`TOTAL PSS`) | `150,371 KB` (`TOTAL RSS`: `149,152 KB`, `Views`: 27) | _Pending Part 3_ | — |
| Idle overlay windows (`dumpsys window windows`) | Not yet gated across all system/sidebar types | `0` when idle (target) | — |
| `flutter analyze --fatal-infos` | `0` issues | Target `0` issues | — |
| `flutter test --no-pub` | `129` passing | Target all passing | — |
| Gradle `:app:testDebugUnitTest` | Pass (`BUILD SUCCESSFUL`) | Target all passing | — |
