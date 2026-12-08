# attention_lens

A new Flutter project.

## Getting Started

This project is a starting point for a Flutter application.

A few resources to get you started if this is your first Flutter project:

- [Learn Flutter](https://docs.flutter.dev/get-started/learn-flutter)
- [Write your first Flutter app](https://docs.flutter.dev/get-started/codelab)
- [Flutter learning resources](https://docs.flutter.dev/reference/learning-resources)

For help getting started with Flutter development, view the
[online documentation](https://docs.flutter.dev/), which offers tutorials,
samples, guidance on mobile development, and a full API reference.

## Banking / UPI Compatibility & Operating Modes

Attention Lens never blocks system UI, Settings, Accessibility shortcuts, OEM sidebars, Google Sign-In, keyboards, or banking/UPI/wallet/2FA apps.

- **Operating Modes**: Choose between **Full Protection** (Accessibility + UsageStats + content-aware detection), **Basic Mode (No Accessibility)** (UsageStats + fallback alerts, zero active Accessibility service for strict banking apps), or **Payment / Minimal Mode** (silent tracking, zero overlays/alerts). Accessibility is optional during onboarding and can be switched anytime in Settings.
- **One-Tap Payment Mode**: Available from the Dashboard, Quick Settings tile, Persistent Notification action, and Settings. Pauses Accessibility via `disableSelf()` and suppresses alerts for up to **15 minutes** (max **6/day**, logged to SQLite `protection_events`) with an auto-resume notification.
- **Diagnostics & FAQ**: Open **Settings → Banking & UPI Compatibility** for a live 5-point checklist, FAQ, and a redacted JSON compatibility report exporter. See [docs/banking_compatibility.md](docs/banking_compatibility.md) for architecture details.
