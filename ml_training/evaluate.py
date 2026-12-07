"""Evaluate quantized TFLite model vs heuristic-only baseline on held-out test set.

Generates:
  ml_training/results/metrics.json
  ml_training/results/confusion_matrix.png
"""

from __future__ import annotations

import json
import os

os.environ.setdefault("TF_CPP_MIN_LOG_LEVEL", "2")

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
import numpy as np
import pandas as pd
import tensorflow as tf
from sklearn.metrics import (
    accuracy_score,
    classification_report,
    confusion_matrix,
    f1_score,
)

from common import (
    ASSETS_MODELS_DIR,
    CATEGORY_LABELS,
    DATA_DIR,
    LABEL_TO_ID,
    MAX_SEQ_LEN,
    RESULTS_DIR,
    ensure_dirs,
    format_model_input,
    load_vocab,
    tokenize,
)

# Exact copy of _packagePrefixTable and _labelKeywordTable from
# lib/services/auto_categorization_service.dart for fair baseline comparison.
DART_PACKAGE_PREFIX_TABLE: dict[str, int] = {
    "com.instagram": 1, "com.facebook": 1, "com.twitter": 1, "com.snapchat": 1,
    "com.zhiliaoapp": 1, "com.ss.android.ugc": 1, "com.whatsapp": 1,
    "com.linkedin": 1, "com.bereal": 1, "com.discord": 1, "com.reddit": 3,
    "com.tumblr": 1, "com.pinterest": 1, "com.telegram": 1, "org.telegram": 1,
    "com.google.android.youtube": 3, "com.netflix": 3, "com.spotify": 3,
    "com.amazon.avod": 3, "com.hotstar": 3, "com.jio.media": 3, "com.mxtech": 3,
    "com.zhiliao": 3, "tv.twitch": 3, "com.soundcloud": 3,
    "com.apple.android": 3, "com.amazon.mp3": 3,
    "com.duolingo": 2, "com.coursera": 2, "com.udemy": 2, "org.khanacademy": 2,
    "com.quizlet": 2, "com.memrise": 2, "com.babbel": 2,
    "com.google.android.apps.classroom": 2, "de.linguee": 2,
    "notion.id": 0, "com.notion": 0, "com.microsoft.office": 0,
    "com.microsoft.teams": 0, "com.microsoft.todos": 0,
    "com.google.android.apps.docs": 0, "com.google.android.apps.sheets": 0,
    "com.google.android.apps.slides": 0, "com.todoist": 0, "com.anydo": 0,
    "com.obsidianmd": 0, "com.evernote": 0, "com.roamresearch": 0, "com.slack": 0,
    "com.google.android.gm": 4, "com.google.android.apps.maps": 4,
    "com.google.android.calendar": 4, "com.google.android.keep": 4,
    "com.google.android.contacts": 4, "com.android.settings": 4,
    "com.samsung.android": 4, "com.miui": 4, "com.oneplus": 4, "com.paypal": 4,
    "net.one97.paytm": 4, "com.phonepe": 4, "com.gpay": 4,
    "com.google.android.apps.messaging": 4, "com.samsung.android.messaging": 4,
    "com.android.chrome": 4, "org.mozilla.firefox": 4,
    "com.google.android.dialer": 4, "com.samsung.android.dialer": 4,
}

DART_KEYWORD_TABLE: dict[str, int] = {
    "game": 3, "play": 3, "video": 3, "movie": 3, "stream": 3, "music": 3,
    "podcast": 3, "radio": 3, "tv": 3,
    "chat": 1, "message": 1, "social": 1, "meet": 1, "talk": 1, "call": 1,
    "friend": 1, "community": 1,
    "learn": 2, "course": 2, "study": 2, "tutor": 2, "quiz": 2, "lesson": 2,
    "skill": 2, "edu": 2, "school": 2,
    "note": 0, "task": 0, "todo": 0, "work": 0, "code": 0, "write": 0,
    "plan": 0, "focus": 0, "project": 0, "office": 0,
    "bank": 4, "pay": 4, "wallet": 4, "finance": 4, "map": 4, "mail": 4,
    "email": 4, "file": 4, "scan": 4, "camera": 4, "clock": 4, "alarm": 4,
    "weather": 4, "calculator": 4,
}


def predict_heuristic_only(app_name: str, package_id: str) -> tuple[int, str]:
    """Simulate the existing non-TFLite chain (heuristic -> keyword -> default utility=4)."""
    for prefix, cat_idx in DART_PACKAGE_PREFIX_TABLE.items():
        if package_id.startswith(prefix):
            return cat_idx, "heuristic"
    name_lower = app_name.lower()
    for kw, cat_idx in DART_KEYWORD_TABLE.items():
        if kw in name_lower:
            return cat_idx, "keyword"
    return 4, "default_utility"


def predict_tflite(interpreter: tf.lite.Interpreter, token_ids: list[int]) -> np.ndarray:
    in_idx = interpreter.get_input_details()[0]["index"]
    out_idx = interpreter.get_output_details()[0]["index"]
    interpreter.set_tensor(in_idx, np.array([token_ids], dtype=np.int32))
    interpreter.invoke()
    return interpreter.get_tensor(out_idx)[0].copy()


def save_confusion_matrix(cm: np.ndarray, out_path) -> None:
    fig, ax = plt.subplots(figsize=(7.2, 6.0), dpi=160)
    im = ax.imshow(cm, interpolation="nearest", cmap="Blues")
    ax.figure.colorbar(im, ax=ax, fraction=0.046, pad=0.04)

    display_names = ["Deep Work", "Social", "Learning", "Entertainment", "Utility"]
    ax.set(
        xticks=np.arange(len(display_names)),
        yticks=np.arange(len(display_names)),
        xticklabels=display_names,
        yticklabels=display_names,
        ylabel="True Label",
        xlabel="Predicted Label",
        title="Attention Lens TFLite Categorizer — Held-Out Test Confusion Matrix",
    )
    plt.setp(ax.get_xticklabels(), rotation=30, ha="right", rotation_mode="anchor")

    thresh = cm.max() / 2.0
    for i in range(cm.shape[0]):
        for j in range(cm.shape[1]):
            ax.text(
                j,
                i,
                format(cm[i, j], "d"),
                ha="center",
                va="center",
                color="white" if cm[i, j] > thresh else "black",
                fontsize=11,
                fontweight="bold",
            )
    fig.tight_layout()
    fig.savefig(out_path)
    plt.close(fig)


def main() -> None:
    ensure_dirs([RESULTS_DIR])
    _, vocab_to_id = load_vocab()
    interpreter = tf.lite.Interpreter(model_path=str(ASSETS_MODELS_DIR / "categorizer.tflite"))
    interpreter.allocate_tensors()

    val_df = pd.read_csv(DATA_DIR / "val.csv")
    test_df = pd.read_csv(DATA_DIR / "test_heldout.csv")

    def eval_df(df: pd.DataFrame) -> tuple[np.ndarray, np.ndarray, np.ndarray]:
        y_true = np.array([LABEL_TO_ID[str(l)] for l in df["label"]], dtype=np.int32)
        probs = np.array([
            predict_tflite(
                interpreter,
                tokenize(
                    format_model_input(str(a), "" if pd.isna(p) else str(p)),
                    vocab_to_id,
                    MAX_SEQ_LEN,
                ),
            )
            for a, p in zip(df["app_name"], df["package_id"])
        ])
        y_pred = np.argmax(probs, axis=1)
        return y_true, y_pred, probs

    y_val_true, y_val_pred, val_probs = eval_df(val_df)
    y_test_true, y_test_pred, test_probs = eval_df(test_df)

    # Heuristic-only baseline & full fallback chain on test_heldout.csv
    heur_preds = []
    heur_sources = []
    hybrid_preds = []
    hybrid_sources = []
    threshold = 0.60

    for i, row in test_df.iterrows():
        app_name = str(row["app_name"])
        pkg = "" if pd.isna(row["package_id"]) else str(row["package_id"])
        h_pred, h_src = predict_heuristic_only(app_name, pkg)
        heur_preds.append(h_pred)
        heur_sources.append(h_src)

        p = test_probs[i]
        top_idx = int(np.argmax(p))
        top_conf = float(p[top_idx])
        if top_conf >= threshold:
            hybrid_preds.append(top_idx)
            hybrid_sources.append("tflite")
        else:
            hybrid_preds.append(h_pred)
            hybrid_sources.append(h_src)

    y_heur = np.array(heur_preds, dtype=np.int32)
    y_hybrid = np.array(hybrid_preds, dtype=np.int32)

    # Confidence calibration analysis across thresholds
    test_confs = np.max(test_probs, axis=1)
    calibration = {}
    for th in [0.40, 0.50, 0.60, 0.70, 0.80]:
        mask = test_confs >= th
        cov = float(np.mean(mask))
        acc = float(accuracy_score(y_test_true[mask], y_test_pred[mask])) if np.any(mask) else 0.0
        calibration[f"{th:.2f}"] = {
            "coverage": round(cov, 4),
            "count": int(np.sum(mask)),
            "selective_accuracy": round(acc, 4),
        }

    # Expected Calibration Error (10 bins) on held-out test set
    bins = np.linspace(0.0, 1.0, 11)
    ece = 0.0
    for b0, b1 in zip(bins[:-1], bins[1:]):
        mask = (test_confs > b0) & (test_confs <= b1)
        if np.any(mask):
            bin_acc = float(np.mean(y_test_pred[mask] == y_test_true[mask]))
            bin_conf = float(np.mean(test_confs[mask]))
            ece += float(np.mean(mask)) * abs(bin_acc - bin_conf)

    cm = confusion_matrix(y_test_true, y_test_pred, labels=list(range(len(CATEGORY_LABELS))))
    save_confusion_matrix(cm, RESULTS_DIR / "confusion_matrix.png")

    report_dict = classification_report(
        y_test_true,
        y_test_pred,
        target_names=CATEGORY_LABELS,
        output_dict=True,
        zero_division=0,
    )

    metrics = {
        "val_tflite": {
            "rows": int(len(y_val_true)),
            "accuracy": round(float(accuracy_score(y_val_true, y_val_pred)), 4),
            "macro_f1": round(float(f1_score(y_val_true, y_val_pred, average="macro")), 4),
        },
        "test_heldout_tflite_only": {
            "rows": int(len(y_test_true)),
            "accuracy": round(float(accuracy_score(y_test_true, y_test_pred)), 4),
            "macro_f1": round(float(f1_score(y_test_true, y_test_pred, average="macro")), 4),
            "ece_10_bins": round(float(ece), 4),
            "per_class": {
                lbl: {
                    "precision": round(float(report_dict[lbl]["precision"]), 4),
                    "recall": round(float(report_dict[lbl]["recall"]), 4),
                    "f1": round(float(report_dict[lbl]["f1-score"]), 4),
                    "support": int(report_dict[lbl]["support"]),
                }
                for lbl in CATEGORY_LABELS
            },
            "confusion_matrix": cm.tolist(),
        },
        "test_heldout_heuristic_only_baseline": {
            "accuracy": round(float(accuracy_score(y_test_true, y_heur)), 4),
            "macro_f1": round(float(f1_score(y_test_true, y_heur, average="macro")), 4),
            "source_counts": pd.Series(heur_sources).value_counts().to_dict(),
        },
        "test_heldout_hybrid_chain_threshold_0_60": {
            "accuracy": round(float(accuracy_score(y_test_true, y_hybrid)), 4),
            "macro_f1": round(float(f1_score(y_test_true, y_hybrid, average="macro")), 4),
            "source_counts": pd.Series(hybrid_sources).value_counts().to_dict(),
        },
        "confidence_calibration_heldout": calibration,
    }
    (RESULTS_DIR / "metrics.json").write_text(json.dumps(metrics, indent=2), encoding="utf-8")
    print(json.dumps(metrics, indent=2))


if __name__ == "__main__":
    main()
