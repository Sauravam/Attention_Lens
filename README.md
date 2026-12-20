# Attention Lens

**A local-first Android digital wellbeing app that treats your daily attention like a budget.**

![Platform](https://img.shields.io/badge/Platform-Android-3DDC84?logo=android&logoColor=white)
![Flutter](https://img.shields.io/badge/Flutter-3.44-02569B?logo=flutter&logoColor=white)
![Dart](https://img.shields.io/badge/Dart-3.12-0175C2?logo=dart&logoColor=white)

---

## Screenshots

All screenshots below were captured on an Android emulator using demo data and neutral screens.

| | | | |
| :---: | :---: | :---: | :---: |
| <img src="docs/screenshots/01-onboarding.png" alt="Categorize Your Apps onboarding screen" width="220"><br>**1. App Categorisation** | <img src="docs/screenshots/02-permissions.png" alt="Permissions and Restricted Settings guide" width="220"><br>**2. Permissions Setup** | <img src="docs/screenshots/03-dashboard.png" alt="Dashboard with attention wallets and balance" width="220"><br>**3. Dashboard** | <img src="docs/screenshots/04-budget-planner.png" alt="Budget Planner with Tomorrow pre-commit" width="220"><br>**4. Budget Planner** |
| <img src="docs/screenshots/05-statement.png" alt="Bank-statement style usage ledger" width="220"><br>**5. Statement Ledger** | <img src="docs/screenshots/06-insights.png" alt="Weekly insights and guard interventions" width="220"><br>**6. Insights** | <img src="docs/screenshots/07-focus-timer.png" alt="Focus Timer with 25 minute preset" width="220"><br>**7. Focus Timer** | <img src="docs/screenshots/08-allowed-apps.png" alt="Allowed Apps manager with locked system essentials" width="220"><br>**8. Allowed Apps** |

| | |
| :---: | :---: |
| <img src="docs/screenshots/09-protection.png" alt="In-app protection feature toggles" width="220"><br>**9. Protection Controls** | <img src="docs/screenshots/10-overdrawn-overlay.png" alt="Budget Overdrawn native overlay over a neutral screen" width="220"><br>**10. Overdrawn Overlay** *(demo capture over neutral browser prompt)* |

---

## What It Is & Why

Most screen-time apps treat every minute on your phone the same and rely on blunt per-app timers. Watching a two-hour lecture on YouTube counts the same as two hours of Shorts, and disabling limits when you genuinely need a browser or payment app often leads people to uninstall the blocker altogether.

**Attention Lens** reframes daily screen time as **attention capital**:

- **Positive goals** (`Deep Work`, `Learning`, up to `10 h/day` each) — rewarded, never blocked.
- **Spending limits** (`Social`, `Entertainment`, up to `4 h/day` each) — guarded when your balance runs out.
- **Conditional limit** (`Utility`, up to `4 h/day`) — enforced only if you set a budget above `0 min`.
- Everything stays **on your device**: tracking, on-device ML classification, EMA risk prediction, blocking overlays, and exports run offline.

For complete architecture, database schemas, benchmarks, and ML evaluation details, read [DOCUMENTATION.md](DOCUMENTATION.md).

---

## Features

- **Budgeting & Commit Lock:** Two-phase Draft vs. Committed budgets capped at `1,440 min` (`24h`), midnight-locked Today protection, Tomorrow pre-commit, Weekend Mode toggle, and `0m`/`1m` fine steppers.
- **Tracking & AI Risk Prediction:** `UsageStatsManager` + live foreground tracking with split-screen overlap deduplication, outlier-day exclusion (`is_outlier`), per-weekday Exponential Moving Average (EMA, `λ = 0.85`) baselines, and burn-rate risk scoring.
- **Pre-Alerts, Nudges & Overdrawn Overlay:** 5-minute burn-rate pre-exhaustion warnings, 7-day habitual window prevention alerts, completion pace check-ins, and a system-safe edge-to-edge native overlay with three scrim styles (*Light dim*, *No dim*, *Dark*), optional transient audio-focus pause, *Go Home*, side-by-side Focus CTAs, and hold-to-pause (`5 min`, max `2/day`).
- **Focus Timer:** Distraction-free radial timer (`15/25/45/60 min`) tagged to `Deep Work` or `Learning`, timestamp-recovery across backgrounding, and `1 Hz` idle rendering.
- **Allowed Apps:** Complete launcher-visible app manager with `Always allowed`, `Focus Timer only`, and `Daily allowance` modes, `12` locked system essentials, editable Financial/UPI section, anti-bypass cool-downs (`15 min` unlocked, next midnight when committed), and `30-day` reinstall restoration.
- **Content-Aware Categorisation:** On-device splitting inside YouTube, YouTube Music, Chrome, Firefox, Brave, Edge, Vivaldi, Kiwi, Reddit, Spotify, and Kindle using `783` curated domains and EN/Hindi/Hinglish keywords (`99.55%` productive-vs-distraction benchmark accuracy), plus optional focus-music toggle and in-RAM-only search-query classification.
- **Statement & Insights:** Bank-statement ledger with app icons, expandable content splits, dual-scope recategorisation (*Always for domain/channel* or *This session only*), 7-day trends, top domains/apps, and Guard Interventions metrics.
- **Permissions, Protection & Diagnostics:** Event-driven permission status (`ContentObserver`), Android 13+ Restricted Settings helper, two-section OS/feature toggles with `3 s` hold + `10 min` cool-down, Overlay Doctor (`AttentionLensGate` 200-entry trace), and Banking/UPI Compatibility troubleshooter.
- **Export for Local AI:** Self-describing 18-key JSON v2.0.0 export (with optional compact mode and SAF backup restore) saved to `Downloads`. See [docs/export_schema_v2.json](docs/export_schema_v2.json) and [docs/sample_export_v2.json](docs/sample_export_v2.json).

---

## How It Works

```mermaid
flowchart LR
    A["Onboarding & Permissions"] --> B["Categorise Apps (7-Tier + TFLite)"]
    B --> C["Set & Commit Daily Budget"]
    C --> D["Background Tracking"]
    D --> E["EMA Risk Prediction"]
    E --> F["5-Min Pre-Alert"]
    F --> G["Overdrawn Overlay"]
    G --> H["Go Home / Start Focus"]
    H --> I["Statement & Insights"]
```

```mermaid
flowchart TD
    UI["Flutter UI (17 Screens, Riverpod, GoRouter)"] --> SVC["On-Device Services, SQLite v7 & TFLite (290 KB)"]
    UI --> AUTH["Firebase Auth (Sign-In Only)"]
    SVC <--> BRIDGE["MethodChannels & EventChannels"]
    BRIDGE <--> NAT["Native Kotlin: AccessibilityService & Monitor FGS"]
    NAT --> GATE["Positive Safety Gate & Never-Block / Financial Catalogs"]
    GATE --> OVL["Edge-to-Edge Native Overlay (WindowManager)"]
```

---

## Permissions & Operating Modes

| Permission | Why It Is Needed | What Stops Working Without It |
| :--- | :--- | :--- |
| `PACKAGE_USAGE_STATS` | Reads daily, hourly, and event usage totals | Core tracking, budgets, Statement, and Insights |
| `BIND_ACCESSIBILITY_SERVICE` | Optional Full-mode live window safety gate and YouTube/browser content detection | Instant blocking and content-level splitting (falls back to Basic mode) |
| `SYSTEM_ALERT_WINDOW` | Draws fallback overdrawn overlay when Accessibility is off | Overlay in Basic mode (falls back to overrun notifications) |
| `POST_NOTIFICATIONS` | Sends pre-exhaustion, habit, coach, and timer alerts | Push reminders and Payment Mode expiry notice |
| `USE_FULL_SCREEN_INTENT` | Last-resort overrun alert when both Accessibility and Overlay are off | Full-screen fallback alert |
| `SCHEDULE_EXACT_ALARM` | Fires 5-min pre-exhaustion and coaching alerts on time | Alerts use inexact timing |
| `REQUEST_IGNORE_BATTERY_OPTIMIZATIONS` | Prevents OEM battery savers from killing monitoring | Background enforcement may pause on aggressive OEM skins |
| `FOREGROUND_SERVICE` / `SPECIAL_USE` | Keeps `AttentionMonitorService` running reliably | Live burn-rate polling between unlocks |
| `RECEIVE_BOOT_COMPLETED` | Restores alarms and monitoring after reboot/time changes | Must reopen app after reboot to reschedule |
| `INTERNET` | Firebase Auth / Google Sign-In | Sign-in only (core tracking stays offline) |
| `WRITE_EXTERNAL_STORAGE` (`<= API 28`) | Saves exports on Android 9 and earlier | Legacy Android 9 export (`MediaStore` used on API 29+) |

### Three Operating Modes

| Mode | Accessibility Service | Blocking Overlay | Content Detection | Recommended When |
| :--- | :---: | :---: | :---: | :--- |
| **Full Protection** | On | `TYPE_ACCESSIBILITY_OVERLAY` | Active | Everyday use (auto-bypasses financial apps) |
| **Basic Mode** | Off | `TYPE_APPLICATION_OVERLAY` | Unavailable | Banking/UPI apps reject any enabled Accessibility service |
| **Payment / Minimal** | Off (`disableSelf()`) | None | Unavailable | Active payments or silent tracking only |

---

## Privacy & Data

- **Stays on your device:** App usage logs, hourly statistics, content sessions, category corrections, EMA baselines, risk scores, budgets, Focus Timer history, Allowed Apps rules, protection audit logs, and decision traces live strictly in local SQLite (`attention_lens.db`) and `SharedPreferences`.
- **Uses Firebase (verified from code):** Only `firebase_core`, `firebase_auth`, and `google_sign_in` are included — `cloud_firestore` is **not** used. Firebase handles Email/Password and Google Sign-In identity only.
- **Never collected or stored:** Raw URLs, search query strings (evaluated in RAM only), video titles, password/OTP fields, or incognito/private tabs. Exports omit account details and personal content overrides by default.

---

## Banking & UPI Compatibility

Some banking and UPI apps run their own security checks and refuse to open while **any** third-party Accessibility service is enabled or while an overlay window is attached. Attention Lens removes avoidable triggers (zero idle overlay windows, dynamic `upi://pay` and NFC HCE detection, zero node traversal + `10 s` cool-down on financial apps), and provides:

- **One-tap Payment Mode (`15 min`, max `6/day`)** from the Dashboard, Quick Settings tile, or notification action (`disableSelf()`).
- **Basic Mode (No Accessibility)** selectable during onboarding or anytime in Settings.
- **Banking & UPI Compatibility** troubleshooter with live status checklist and redacted diagnostic export.

See [DOCUMENTATION.md — Section 9](DOCUMENTATION.md#9-operating-modes--bankingupi-compatibility) for details.

---

## Install

1. Download the latest APK from the **GitHub Releases** page: `[RELEASE_LINK_PLACEHOLDER]` *(choose `arm64-v8a` for most modern phones, or the universal APK)*.
2. Enable **Install unknown apps** for your browser or file manager when prompted.
3. **Android 13+ sideloaded Accessibility unlock:** Before turning on Accessibility Guard, open **Settings → Apps → Attention Lens → ⋮ (top-right) → Allow restricted settings**, then return to **Permissions & Protection** and enable it. *(Or skip Accessibility and choose Basic Mode.)*

---

## Build from Source

### Prerequisites

- **Flutter `3.44.x`** (Dart SDK `^3.12.0`), Android SDK, **JDK 17**
- A Firebase project with **Email/Password** and **Google Sign-In** enabled

### Setup

```bash
git clone https://github.com/Sauravam/Attention_Lens.git
cd Attention_Lens
flutter pub get
```

1. **Firebase configuration** (gitignored; never commit real keys):
   - Either run `flutterfire configure` against your own Firebase project, **or**
   - Copy `android/app/google-services.json.example` → `android/app/google-services.json` and `lib/firebase_options.dart.example` → `lib/firebase_options.dart`, then fill in your project values.
2. **Release signing (optional):**
   - Copy `android/key.properties.example` → `android/key.properties` and set your keystore path/aliases/passwords (or set `ANDROID_KEYSTORE_PATH`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD`).
   - If `android/key.properties` is missing, Gradle falls back to debug signing so local release builds still succeed.

### Build Commands

```bash
flutter build apk --release --split-per-abi --obfuscate --split-debug-info=build/symbols
# Universal APK:
flutter build apk --release --obfuscate --split-debug-info=build/symbols
```

---

## Tests & Preflight Check

```bash
flutter analyze --fatal-infos
flutter test --no-pub
(cd android && ./gradlew :app:testDebugUnitTest :app:lintDebug)
dart run tool/preflight.dart   # Run before every push to check secrets, sizes & links
```

Current verified baseline: `144` Flutter tests (`25` suites), `79` Kotlin/Robolectric tests (`6` suites), `0` analyzer issues, `0` Android lint errors.

---

## Project Structure

```text
Attention_Lens/
├── android/app/src/main/kotlin/.../   # 28 Kotlin components (gate, overlay, FGS, catalogs)
├── assets/                            # Curated catalogs, TFLite model, vocab, SVG logo, fonts
├── docs/                              # Export schemas & privacy-safe README screenshots
├── lib/                               # Flutter app (17 screens, 14 providers, 29 services)
├── ml_training/                       # Reproducible TFLite training & evaluation scripts
├── scripts/soak_test.sh               # ADB soak/memory/overlay verification script
├── test/                              # Flutter unit, widget, contrast & golden tests
├── tool/preflight.dart                # Local secret, ignore, size & link safety check
├── DOCUMENTATION.md                   # Complete technical documentation
└── README.md                          # Project overview & quickstart
```

---

## Roadmap & Known Limitations

- **Paused videos & screen-off audio:** Android `AccessibilityService` cannot inspect external decoder/pause state directly; mitigated with a `5 s` debounce and `UsageStatsManager` reconciliation.
- **Re-enabling Accessibility after Payment Mode:** Android forbids apps from re-enabling their own Accessibility service programmatically; returning to Full mode requires a one-tap trip to Accessibility settings.
- **Account deletion:** In-app full Firebase account deletion + local DB wipe is not yet implemented.
- **Expanded multi-OEM lab testing:** Physical checks are strongest on Vivo (Android 16) and Pixel 7 emulator (Android 15); broader physical sweeps across Samsung, Xiaomi, OnePlus/Oppo, and Motorola are planned.

---

## Bugs & Security Reporting

- **Bug reports:** Open a GitHub Issue describing your Android version, device model/OEM, operating mode (*Full*, *Basic*, or *Payment-safe*), steps to reproduce, and (if relevant) an exported redacted report from **Overlay Doctor** or **Banking & UPI Compatibility**. Do **not** attach unredacted personal usage exports, emails, or screenshots containing other people.
- **Security vulnerabilities:** Please **do not** open a public issue for security bugs (such as secret leaks, gate bypasses, or privacy issues). Contact the maintainer privately via GitHub Security Advisories (`Security → Report a vulnerability`) or direct private channel once configured.

---

## Contributing

1. Fork the repository and create a feature branch.
2. Keep changes scoped; follow existing Riverpod/service patterns and the Neo-brutalist theme tokens.
3. Run `flutter analyze --fatal-infos`, `flutter test --no-pub`, `(cd android && ./gradlew :app:testDebugUnitTest)`, and `dart run tool/preflight.dart` before opening a pull request.
4. Never commit Firebase configs, keystores, `.env` files, personal databases, or unredacted screenshots.
