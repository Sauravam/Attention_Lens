# Attention Lens — On-Device App Categorizer Training Pipeline

Reproducible pipeline to build the dataset, vocabulary, compact neural text classifier, quantized TFLite binary, evaluation metrics, and Dart/Python tokenizer parity test vectors for **Attention Lens**.

## 5-Class Taxonomy (Fixed Index Order)

| Index | ID | Display Name | Examples |
|---|---|---|---|
| `0` | `deep_work` | Deep Work | Notion, Slack, Docs, Todoist, Obsidian |
| `1` | `social` | Social | Instagram, WhatsApp, Snapchat, LinkedIn, Telegram |
| `2` | `learning` | Learning | Duolingo, Coursera, Khan Academy, Unacademy |
| `3` | `entertainment` | Entertainment | YouTube, Netflix, Spotify, Hotstar, mobile games |
| `4` | `utility` | Utility | Gmail, Maps, Chrome, PhonePe, Paytm, Settings |

## Architecture & Contract

Matches `lib/services/auto_categorization_service.dart`:
- **Input tensor:** `int32[1, 16]` token IDs (`[PAD]=0`, `[UNK]=1`, `[CLS]=2`, `[SEP]=3`)
- **Input text:** `"$appName $packageId"` lowercased and split on `[\s_\-\.]+` (non-empty tokens)
- **Model:** `Embedding(5771, 48, mask_zero=True)` → parallel masked `GlobalAveragePooling1D` and `SpatialDropout1D(0.25) → Conv1D(48, k=3, relu) → GlobalMaxPooling1D` → `Concatenate(96)` → `Dropout(0.35)` → `Dense(48, relu)` → `Dropout(0.25)` → `Dense(5)` + temperature-calibrated `Softmax` ($T \approx 1.19$)
- **Output tensor:** `float32[1, 5]` softmax probabilities
- **Ops constraint:** `TFLITE_BUILTINS` only (no Select-TF / Flex ops), dynamic-range quantized (`< 2 MB`)

## Reproducing End-to-End

```bash
cd ml_training
python3.12 -m venv .venv
.venv/bin/pip install -r requirements.txt

# 1. Build stratified train / val / held-out test splits
.venv/bin/python build_dataset.py

# 2. Build vocabulary (assets/models/vocab.txt)
.venv/bin/python build_vocab.py

# 3. Train classifier (saves best checkpoint to results/best_model.keras)
.venv/bin/python train.py

# 4. Export quantized TFLite (assets/models/categorizer.tflite) + golden parity vectors
.venv/bin/python export_tflite.py

# 5. Evaluate TFLite model vs heuristic-only baseline + calibration + confusion matrix
.venv/bin/python evaluate.py
```

Outputs:
- `../assets/models/categorizer.tflite` — quantized TFLite model
- `../assets/models/vocab.txt` — word/package-segment vocabulary
- `../test/assets/golden_parity.json` — 30+ shared tokenizer + inference parity cases
- `results/metrics.json` — full accuracy, macro-F1, per-class P/R/F1, calibration, baseline comparison
- `results/confusion_matrix.png` — confusion matrix plot
- `MODEL_CARD.md` — model card summarizing sources, methodology, metrics, and limitations
