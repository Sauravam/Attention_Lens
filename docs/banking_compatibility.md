# Banking, UPI & Security-Sensitive App Compatibility Guide

## How Attention Lens Protects Financial & System Flows

Attention Lens v1.7 separates distraction control from core OS, authentication, and financial workflows using a three-layer architecture:

1. **Positive Enforcement Gate (`SystemWindowSafetyGate.kt` + `OverdrawnDecisionEngine.kt`)**
   - Every enforcement check evaluates the **live window list** (`AccessibilityService.getWindows()`), never a stale cached package name.
   - An overlay can attach **only** when the top-most focused application window is explicitly categorized as `social` or `entertainment`, and **no** system dialog, Notification Shade, Quick Settings, Accessibility shortcut/menu, IME, Google Sign-In/Credential Manager, lock screen, Settings screen, or OEM sidebar (`com.vivo.upslide`, Samsung Edge Panels, MIUI/ColorOS/Motorola sidebars) is focused or above it.
   - Uncategorised or newly seen packages return `null` (no guessed `"utility"` overlay fallback).
   - Overlays use strict inset-clamped window bounds (`clampBoundsToSafeArea`) and never cover status bars, navigation/gesture areas, or keyboards.

2. **Automatic Financial & Payment App Protection (`assets/financial_apps.json` + `RuntimeSafetyResolver.kt`)**
   - Covers verified UPI apps (`BHIM`, `Google Pay`, `PhonePe`, `Paytm`, `CRED`, `MobiKwik`, `Freecharge`), major Indian banks (`YONO SBI`, `HDFC Bank`, `iMobile Pay`, `Axis Mobile`, `Kotak`, `BOI Mobile`, `bob World`, `Canara ai1`), brokers (`Angel One`, `Zerodha Kite`, `Groww`), NFC wallets (`Google Wallet`), `DigiLocker`, and 2FA authenticators (`Google Authenticator`).
   - Also queries Android dynamically at runtime for `upi://pay` intent handlers and NFC Host Card Emulation (`android.nfc.cardemulation.action.HOST_APDU_SERVICE`) payment services.
   - When any financial app is in the foreground (or a browser shows a payment/banking surface), `AttentionAccessibilityService` immediately clears overlays, skips **all** Accessibility node traversal, avoids requesting `TYPE_VIEW_FOCUSED` text content on password/PIN/OTP fields (`flagIncludeNotImportantViews` is disabled), and starts a **10-second post-foreground cool-down** during which Accessibility reading, overlays, and heads-up / `fullScreenIntent` alerts stay paused.

3. **Three Operating Modes & One-Tap Payment Mode (`PaymentModeManager.kt` + `ProtectionModeService`)**
   - **Full Protection**: Accessibility Guard + UsageStats + on-device content detection, with automatic financial cool-down and positive window safety gate.
   - **Basic Mode (No Accessibility)**: Disables Accessibility entirely and enforces daily limits via UsageStats + fallback alerts. Recommended if your bank refuses launch while *any* Accessibility service appears in `AccessibilityManager.getEnabledAccessibilityServiceList()`.
   - **Payment / Minimal Mode**: Pauses Accessibility cleanly (`disableSelf()`), dismisses all overlays, and suppresses heads-up notifications while continuing silent UsageStats accounting.
   - **One-Tap Payment Mode**: Available from Dashboard, Quick Settings (`Payment Mode` tile), Foreground Service notification action (`Payment mode 15m`), and Permissions & Protection. Auto-resumes after up to **15 minutes** (capped at **6 activations/day** and audited in SQLite `protection_events` & v2 JSON exports).

## Troubleshooting

1. Open **Settings → Banking & UPI Compatibility** (`"Trouble opening banking/UPI apps?"`) to inspect the live 5-point diagnostic checklist (`0` lingering overlays, safe insets, auto-bypass status, OEM sidebars, and current operating mode).
2. Tap **Payment Mode 15m** before initiating a transaction on strict apps such as YONO SBI or bank-specific authenticators, or switch permanently to **Basic Mode (No Accessibility)** with one tap.
3. Use **Export compatibility report** on that screen to save a redacted diagnostic JSON file (`attention_lens_compat_*.json` in `Downloads/`) containing OEM metadata, permission flags, mode history, and counts—never emails, UIDs, installed app lists, window titles, or URLs.
