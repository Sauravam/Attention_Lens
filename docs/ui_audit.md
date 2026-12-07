# Attention Lens v1.4 — UI & Readability Audit (`Light & Dark`)

> Covers visual, contrast, layout, animation, and accessibility fixes across Screenshots **O, A, B, C, D** plus the new **Permissions & Protection** and upgraded **Categorize Apps** flows. Automated contrast assertions live in [`test/contrast_tokens_test.dart`](../test/contrast_tokens_test.dart), and cross-theme layout assertions live in [`test/ui_v1_4_golden_test.dart`](../test/ui_v1_4_golden_test.dart).

---

## 1. Screen-by-Screen Issue-to-Fix Summary

| Screen / Screenshot | Pre-v1.4 Issues Observed | v1.4 Fixes Implemented |
| --- | --- | --- |
| **O — Native "Budget Overdrawn" Overlay** ([before](screenshots/before/O_overdrawn_overlay.jpg)) | Dark opaque card with thick white dividers, left/right horizontally clipped headline & body copy, mismatched orange `"15 pages"` icon, unused empty black bottom slab, flat grey pause bar, missing Learning Focus CTA, ~46px buttons. | Redesigned via [`BlockOverlaySpec.kt`](../android/app/src/main/kotlin/com/attentionlens/attention_lens/BlockOverlaySpec.kt) & [`BlockOverlayManager.kt`](../android/app/src/main/kotlin/com/attentionlens/attention_lens/BlockOverlayManager.kt): `89%` dark scrim + single centered scrollable card (`min(92% width, 420dp)`), `WindowInsets` + `LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES`, present-tense `"You're X min over your Y min <Category> budget."`, dual `"Start 25-min Deep Work"` / `"Start 25-min Learning"` CTAs, `>= 48dp` buttons (`Go Home` `50dp`), integrated hold-fill pause button, 130ms fade-in + view reuse, Back-to-Home intercept, and real-device fix exempting `"android"` system dialogs / protecting fullscreen self windows. |
| **A — Focus Timer** ([before light](screenshots/before/A_focus_timer.jpg), [before dark crash](screenshots/before/A_dark_timer.png)) | Top-biased black outline ring with idle ~52 fps `ScaleTransition` pulse (`367` frames/7s), `SET DURATION` too close above chips, Unicode `▶` emoji on `Start` button, stretched full-width preset chips caught during initial emulator capture, dark mode hit `/nudge/hard` `GoException`. | Vertically balanced ring + preset cluster inside `Expanded -> LayoutBuilder -> ConstrainedBox -> Center`, single crisp `CustomPaint` ring (`_TimerRingPainter`) inside `RepaintBoundary` ticking at `1 Hz` (`9` frames/7s, `-97.5%`), uniform `48dp`-tall horizontal preset chips (`Center(widthFactor: 1.0)` inside `Wrap`), crisp Material vector icons (`Icons.play_arrow_rounded`, `Icons.pause_rounded`, `Icons.refresh_rounded`), tabular figures (`FontFeature.tabularFigures`), `syncClockFromTimestamp()`, and normalized `/nudge/hard` route. |
| **B — Dashboard & Banner** ([before light](screenshots/before/B_dashboard_banner.jpg), [before dark crash](screenshots/before/B_dark_dashboard.png)) | `"Accessibility Guard is off"` banner rendered near-black copy (`#451A03`/`#78350F` style or dark fill bleed) over dark muddy brown (`#3B2806`), raw `#FF90E8` `"EDIT →"` (`2.18:1` on white) and `#22C55E` (`2.28:1` on light), orange lightning emoji on `"Focus Now"`. | Paired opaque semantic warning surface tokens (`surfaceWarning` / `onSurfaceWarning` / `borderWarning`), high-contrast `AppColors.accentText` (`#9D174D` light / `#F9A8D4` dark) for `"EDIT →"` and bottom-nav labels, `AppColors.categoryTextColor` (`#15803D` light / `#4ADE80` dark) for `"128m"` & wallet limits, `StatusBanner` reusable component, `48dp` `"Re-enable"` pill linking directly to `/settings/permissions-protection`. |
| **D — Budget Planner (Top)** ([before light](screenshots/before/D_budget_tomorrow_top.jpg), [before dark crash](screenshots/before/D_dark_budget_top.png)) | Dark blue/navy smudge Tomorrow info banner hiding dark text, raw `#FF90E8` `"1080 min"` (`2.18:1` on white), inconsistent comma formatting (`1,440 min` vs `1080 min`), first Category card peeking awkwardly behind floating CTA without pinned bar. | Opaque `surfaceInfo` (`#DBEAFE` light / `#172554` dark) with crisp `onSurfaceInfo` (`>= 7:1` contrast), `NumberFormat('#,##0')` (`1,440 min (24h)` and `1,080 min` in `AppColors.accentText`), opaque pinned header & pinned CTA footer (`Container` with `top` border — zero card overlap/clipping!). |
| **C — Budget Planner (Bottom)** ([before light](screenshots/before/C_budget_tomorrow_bottom.jpg), [before dark crash](screenshots/before/C_dark_budget_bottom.png)) | Dark near-black `"WEEKEND MODE"` banner making black title unreadable in Light mode, translucent overlay clipping cards at bottom edge, text scale `1.5x` horizontal overflow on narrow split widths. | Opaque rose `surfaceAccent` / `onSurfaceAccent` / `borderAccent` Weekend Mode card (`>= 7:1` light & dark), `Wrap` on `catName` + `max Hh` cleanly supporting `1.5x` font scale & `240dp` narrow split-screen without overflow, opaque bottom CTA container cleanly separating list scroll viewport from button. |
| **Permissions & Categorize UX** | Scattered 3-second polling banners on multiple screens, no Restricted Settings unlock helper, cryptic OEM steps, small `11sp` labels and `AppColors.primary`/`warning` low-contrast icons on dialogs/account/export sheets. | Unified [`PermissionsProtectionScreen`](../lib/screens/settings/permissions_protection_screen.dart) (`RestrictedSettingsCard`, `CollapsibleOemHintCard`), `CategorizeAppsScreen` live unclassified queue + `"Confirm All Suggested"` bulk action, and WCAG pass on [`usage_permission_dialog.dart`](../lib/widgets/usage_permission_dialog.dart), [`export_import_dialogs.dart`](../lib/widgets/export_import_dialogs.dart), [`account_screen.dart`](../lib/screens/settings/account_screen.dart), and [`login_screen.dart`](../lib/screens/login/login_screen.dart) (`>= 12sp` captions, `AppColors.lightOnPrimary` on pink buttons). |

---

## 2. Semantic WCAG Contrast Verification

Automated checks in [`test/contrast_tokens_test.dart`](../test/contrast_tokens_test.dart) assert every foreground/surface token pair meets WCAG AA (`>= 4.5:1` normal text, `>= 3.0:1` UI borders/large text) and `a == 1.0` (`0xFF` opacity) on banner/chip surfaces across Light and Dark themes:
- `AppColors.lightAccentText` (`#9D174D`) on `lightSurface` (`#FFFFFF`): `~7.7:1` (passes `>= 4.5:1` on both `lightSurface` and `lightBackground`)
- `AppColors.darkAccentText` (`#F9A8D4`) on `darkSurface` (`#1E1E1E`): `~8.6:1` (passes `>= 4.5:1` on both `darkSurface` and `darkBackground`)
- `AppColors.lightSubtext` (`#4B5563` on light, `~6.9:1` on `#F4F4F0`) and `AppColors.darkSubtext` (`#B3B8C2` on dark, `~8.3:1` on `#1E1E1E`): pass `>= 4.5:1`
- `onSurfaceInfo` / `onSurfaceWarning` / `onSurfaceSuccess` / `onSurfaceDanger` / `onSurfaceAccent` + `categoryTextColor` (`deep_work`, `social`, `learning`, `entertainment`, `utility`): verified **`>= 4.5:1`** text contrast and **`>= 3.0:1`** border contrast with `alpha == 1.0` in both themes
- `SystemUiOverlayStyle`: paired explicitly to theme brightness in `AppTheme.lightTheme()` (`statusBarIconBrightness: Brightness.dark`) and `AppTheme.darkTheme()` (`statusBarIconBrightness: Brightness.light`).

---

## 3. Before vs. After Visual Gallery (`Light & Dark`)

> Pre-fix Dark-theme captures on `v1.3` (`before/*_dark_*.png`) all landed on `Page Not Found (GoException: no routes for location: /nudge/hard)` before Problem 3 was resolved; post-fix v1.4 Light & Dark captures below verify full rendering across both themes.

| Screen | Before (v1.3 Light) | After (v1.4 Light) | After (v1.4 Dark) |
| --- | --- | --- | --- |
| **O: Native Overlay** | ![Before Overlay](screenshots/before/O_overdrawn_overlay.jpg) | ![After Overlay Light](screenshots/after/O_overdrawn_overlay_light.png) | ![After Overlay Dark](screenshots/after/O_overdrawn_overlay_dark.png) |
| **A: Focus Timer** | ![Before Timer](screenshots/before/A_focus_timer.jpg) | ![After Timer Light](screenshots/after/A_focus_timer_light.png) | ![After Timer Dark](screenshots/after/A_focus_timer_dark.png) |
| **B: Dashboard Banner** | ![Before Dashboard](screenshots/before/B_dashboard_banner.jpg) | ![After Dashboard Light](screenshots/after/B_dashboard_banner_light.png) | ![After Dashboard Dark](screenshots/after/B_dashboard_banner_dark.png) |
| **D: Budget Tomorrow Top** | ![Before Budget Top](screenshots/before/D_budget_tomorrow_top.jpg) | ![After Budget Top Light](screenshots/after/D_budget_tomorrow_top_light.png) | ![After Budget Top Dark](screenshots/after/D_budget_tomorrow_top_dark.png) |
| **C: Budget Tomorrow Bottom** | ![Before Budget Bottom](screenshots/before/C_budget_tomorrow_bottom.jpg) | ![After Budget Bottom Light](screenshots/after/C_budget_tomorrow_bottom_light.png) | ![After Budget Bottom Dark](screenshots/after/C_budget_tomorrow_bottom_dark.png) |

Additional v1.4 screen verifications:
- **Unified Permissions & Protection**: [Light](screenshots/after/permissions_protection_light.png) | [Dark](screenshots/after/permissions_protection_dark.png)
- **Live Categorization Queue**: [Categorize Apps (Light)](screenshots/after/categorize_apps_light.png)
- **In-App Overdrawn Modal**: [BudgetAlertOverlay (Light)](screenshots/after/in_app_overdrawn_dialog_light.png)
- **Pre-v1.4 Dark Route Crash**: [A_dark_timer.png](screenshots/before/A_dark_timer.png) (`GoException: no routes for location: /nudge/hard`)
