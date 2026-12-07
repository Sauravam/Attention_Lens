# Model Card — Attention Lens On-Device App Categorizer (`categorizer.tflite`)

## 1. Model Overview
- **Task:** 5-class text classification mapping an Android app's display label and package identifier (`"$appName $packageId"`) to an Attention Lens budget category.
- **Taxonomy (fixed index order):**
  - `0`: `deep_work` (Deep Work)
  - `1`: `social` (Social)
  - `2`: `learning` (Learning)
  - `3`: `entertainment` (Entertainment)
  - `4`: `utility` (Utility)
- **Architecture:** Compact neural text classifier trained from scratch in TensorFlow/Keras:
  - `Input(shape=(16,), dtype=int32)`
  - `Embedding(vocab_size=5771, embed_dim=48, mask_zero=True)`
  - Parallel `GlobalAveragePooling1D` (masked) + `Conv1D(48, kernel_size=3, padding='same', activation='relu') → GlobalMaxPooling1D`
  - `Concatenate(96) → Dropout(0.35) → Dense(48, relu) → Dropout(0.25) → Dense(5)`
  - Post-hoc temperature scaling ($T = 1.1892$) baked into the final `Dense` weights before `Softmax`.
- **Total parameters:** `288,869`
- **TFLite binary size:** `297,400` bytes (`290.43 KB`) — quantized via `tf.lite.Optimize.DEFAULT` with `TFLITE_BUILTINS` only (`0` Select-TF / Flex ops).
- **On-device CPU latency (x86_64 verification):** `0.0098 ms` mean, `0.0199 ms` p95.

## 2. Training Data & Sources
All data splits are generated deterministically by `ml_training/build_dataset.py` (seed `42`):
1. **Google Play Store CSV** (`krishnaik06/playstore-Dataset`, GPL-3.0): `8,788` mapped unique apps across 27 Play Store categories (`FAMILY` disambiguated by `Genres`; ambiguous lifestyle/beauty/art/news/parenting categories excluded).
2. **F-Droid Open Index** (`f-droid.org/repo/index-v1.json`, AGPL/open repository metadata): `3,553` real Android apps with `packageName`, `name`, and unambiguous mapped `categories`.
3. **Rule seeds** (`dart_seed`): `81` entries derived from `AutoCategorizationService`'s 71 package prefixes and 48 keywords.
4. **Curated India & global domain apps** (`domain_india_global`): `92` popular apps (e.g., Paytm, PhonePe, CRED, Zerodha Kite, JioCinema, Unacademy, Physics Wallah, Notion, Slack, Signal).
5. **Train-only augmentation & class balancing:** Balanced training split (`11,195` rows: `2,200` `deep_work`, `2,200` `social`, `2,200` `learning`, `2,275` `entertainment`, `2,320` `utility`) plus 8% uniform `[UNK]` word-dropout during training to prevent rare-token class bias.
6. **Held-out test set (`test_heldout.csv`):** `200` hand-labeled real Android apps (`40` per class), strictly deduplicated by normalized app name and package ID (`27` overlapping rows automatically removed from the train/val pool).

## 3. Evaluation Results (`ml_training/results/metrics.json`)

| Evaluation Set / System | Accuracy | Macro-F1 | Notes |
|-------------------------|----------|----------|-------|
| **Validation (`val.csv`, n=1,863)** — TFLite | `0.6006` | `0.5543` | Real Play Store + F-Droid apps |
| **Held-Out Test (`test_heldout.csv`, n=200)** — Heuristic-only baseline | `0.3100` | `0.2692` | 153/200 defaulted to `utility` |
| **Held-Out Test (`test_heldout.csv`, n=200)** — TFLite only | `0.4750` | `0.4880` | +16.5 pp accuracy, +0.2188 macro-F1 over baseline |
| **Held-Out Test (`test_heldout.csv`, n=200)** — Hybrid chain (`tflite >= 0.60 → heuristic → keyword → default`) | `0.4200` | `0.4366` | Selective TFLite fires on 73/200 apps |

### Per-Class Held-Out Test Metrics (TFLite Only, n=200)

| Class | Precision | Recall | F1 | Support |
|-------|-----------|--------|----|---------|
| `deep_work` | `0.6333` | `0.4750` | `0.5429` | 40 |
| `social` | `0.6250` | `0.3750` | `0.4688` | 40 |
| `learning` | `0.7500` | `0.4500` | `0.5625` | 40 |
| `entertainment` | `0.5000` | `0.4250` | `0.4595` | 40 |
| `utility` | `0.2955` | `0.6500` | `0.4062` | 40 |

### Confidence Calibration (`test_heldout.csv`)
- **ECE (10 bins):** `0.1397`
- Threshold `0.40`: coverage `71.0%` (`142/200`), selective accuracy `56.34%`
- Threshold `0.50`: coverage `52.0%` (`104/200`), selective accuracy `61.54%`
- **Threshold `0.60` (deployed):** coverage `36.5%` (`73/200`), **selective accuracy `73.97%`**
- Threshold `0.80`: coverage `21.0%` (`42/200`), selective accuracy `78.57%`

This empirically justifies retaining `_tfliteConfidenceThreshold = 0.60`: predictions clearing `0.60` achieve `73.97%` selective accuracy on unseen apps, while low-confidence opaque brand names fall through to package/keyword heuristics and user onboarding.

## 4. Limitations & Intended Use
- Intended strictly for on-device categorization of installed Android apps without sending package lists to any cloud server.
- Opaque brand names lacking descriptive words or Play Store descriptions (e.g., `"MUBI"`, `"Zalo"`, `"Coda"`, `"Joplin"`) still produce `[UNK]` tokens and low confidence (`< 0.60`), relying on user confirmation in onboarding or manual overrides stored in SQLite `app_category_corrections`.
- Play Store's `COMMUNICATION` category mixes messaging apps and utilities (browsers/dialers), and `SPORTS`/`PHOTOGRAPHY` introduce label noise in public training data.
