# Content Classification Evaluation Report (Attention Lens v1.6)

Evaluated locally on-device using `ContentClassifier` (`lib/services/content_classifier.dart`) with `assets/content_keywords.json` (`version: 2`), `assets/domain_categories.json` (`783` curated domains), and `assets/content_rules.json` against the labeled benchmark dataset `test/data/content_eval.json` (`228` cases).

---

## 1. Benchmark Summary (`test/content_eval` / `test/content_classifier_test.dart`)

| Metric | Value | Notes |
| --- | --- | --- |
| Total labeled cases (`test/data/content_eval.json`) | **228** | Covers YouTube app, YouTube-in-browser, Chrome, Firefox, Brave, Edge, Vivaldi, Kiwi, Reddit, Spotify, YouTube Music, Kindle, search engines |
| Non-neutral cases evaluated for productive vs entertainment | **223** | Excludes 5 `utility` cases (`Gmail`, `Google Calendar`, `Google Drive`, `Amazon`, `IRCTC`) |
| **Productive (`learning`/`deep_work`) vs Distraction (`entertainment`/`social`) Accuracy** | **99.55%** (`222 / 223`) | Target >= 90% enforced as a failing CI assertion in `test/content_classifier_test.dart` |
| **5-Category Exact Match Accuracy** | **94.74%** (`216 / 228`) | Classes: `learning`, `deep_work`, `entertainment`, `social`, `utility` |
| Unresolved (`null`) predictions on labeled cases | **0** | Unknown generic sites such as `example.org/about` remain `null` and fall back safely to app default category |

### Confusion Matrix (Observed Output)

Rows = Expected label, Columns = Predicted label:

| Expected \ Predicted | `learning` | `deep_work` | `entertainment` | `social` | `utility` | Unresolved |
| --- | :---: | :---: | :---: | :---: | :---: | :---: |
| **`learning`** (114) | **109** | 4 | 1 | 0 | 0 | 0 |
| **`deep_work`** (21) | 2 | **19** | 0 | 0 | 0 | 0 |
| **`entertainment`** (79) | 0 | 0 | **78** | 1 | 0 | 0 |
| **`social`** (9) | 0 | 0 | 2 | **7** | 0 | 0 |
| **`utility`** (5) | 0 | 2 | 0 | 0 | **3** | 0 |

---

## 2. Tricky Disambiguation & Feature Coverage

- **Lofi / focus music toggle (`treatFocusMusicAsDeepWork`, default `false`):**
  - Default OFF: *"lofi hip hop radio - beats to relax/study to"* (Channel: *Lofi Girl*) -> **`entertainment`** (`contentType: music`).
  - When toggled ON in Settings: promotes focus/study music keywords (`lofi`, `study beats`, `focus music`, `binaural beats`) to **`deep_work`**.
- **Beginner & University Lectures (EN + Hindi + Hinglish):**
  - *"Python Tutorial for Beginners - Full Course in 4 Hours"* -> **`learning`**.
  - *"Mod-01 Lec-01 Introduction to Operating Systems"* (*NPTEL IIT Madras*) -> **`learning`** (`playlist` + `nptel` + `30m+` long-form duration boost).
  - *"Electrostatics One Shot Revision | Class 12 Padhai & PYQ"* (*Physics Wallah*) -> **`learning`**.
- **Comedy Channels & Celebrity News Clips:**
  - *"That One Uncle at Weddings | Standup Sketch"* (*Zakir Khan Comedy*) -> **`entertainment`**.
  - *"Celebrity Airport Fight Viral Highlights | Breaking Bollywood Gossip Clip"* (*FilmiBeat*) -> **`entertainment`**.
- **Shorts & Reels:**
  - Both in-app Shorts view cues and browser `/shorts/...` URLs classify cleanly as **`entertainment`** (`contentType: shorts`) unless an explicit user channel/domain override is configured.
- **GitHub vs `*.github.io` Blogs:**
  - `github.com/flutter/flutter/pull/154320` -> **`deep_work`** (`contentType: coding`).
  - `alexdoe.github.io/posts/my-europe-travel-vlog-memes` -> **`entertainment`**.
  - `janelab.github.io/notes/system-design-primer-explained` -> **`learning`**.
- **Reddit Subreddit Context & Educational Podcasts:**
  - `r/MachineLearning` (`reddit.com` or Reddit app) -> **`learning`**.
  - `r/memes` -> **`entertainment`** (`macroGroup: leisure`).
  - *"AI Engineering Podcast Episode 42 Distributed Systems"* -> **`learning`** (`contentType: podcast`).
- **Search Queries (In-RAM Only):**
  - `google.com/search?q=flutter+state+management+tutorial` -> **`learning`** (`contentType: search`). Query text is evaluated purely in RAM and never written to SQLite, `SharedPreferences`, or export files.

---

## 3. Known Misses & Intentional Trade-Offs

1. **`c_228`: *"How Binary Search Works in 50 Seconds #Shorts"* (Expected `learning`, Predicted `entertainment`):**
   - YouTube Shorts intentionally default to `entertainment` unless a user explicitly sets a channel override (`Always classify as Learning`). Short-form vertical video feeds frequently auto-advance directly into entertainment clips on swipe, so conservative classification protects daily entertainment budgets from silent Shorts bingeing.
2. **Sibling Category Confusion (`learning` vs `deep_work`, `social` vs `entertainment`, `utility` vs `deep_work`):**
   - Workspace tools like `Google Docs` / `Google Drive` sometimes straddle `utility` and `deep_work` depending on title tokens. Macro-group accuracy (productive vs entertainment/social) remains **99.55%**.

---

## 4. Known Android OS Constraints (Paused Videos & Background Audio)

- **Paused video / background browser tabs:** Android `AccessibilityService` can observe foreground window UI trees and navigation events (`TYPE_WINDOW_STATE_CHANGED`, `TYPE_WINDOW_CONTENT_CHANGED`), plus playback timer ticks when controls are visible on screen, **not** an external app's internal player decode/pause state when controls auto-hide or when media plays with the screen locked.
- **Mitigation implemented in Attention Lens v1.6:** `ContentSessionTracker` debounces fast scroll/flicker changes (`< 5s` stability window stays on the previous segment), closes active `content_sessions` cleanly on `app_switch`, `screen_off`, and Accessibility service disable, and cross-checks total active wall-clock time via Android `UsageStatsManager` (`UsageOverlapCalculator`) so attribution never inflates total app foreground duration.
