"""Train the compact on-device App Categorizer neural network.

Architecture:
  Input: int32[None, 16] token IDs
  -> Embedding(vocab_size, 48)
  -> Parallel branches:
       (a) Conv1D(48, kernel_size=3, padding='same', activation='relu') -> GlobalMaxPooling1D
       (b) GlobalAveragePooling1D (over non-padding / full sequence)
  -> Concatenate(96) -> Dropout(0.4) -> Dense(48, relu) -> Dropout(0.3) -> Dense(5 logits)
  -> Temperature-calibrated Softmax(5)

All layers map to standard TFLITE_BUILTINS ops (no Select-TF / Flex ops).
"""

from __future__ import annotations

import json
import os

os.environ.setdefault("TF_CPP_MIN_LOG_LEVEL", "2")

import numpy as np
import pandas as pd
import tensorflow as tf
from scipy.optimize import minimize_scalar
from sklearn.utils.class_weight import compute_class_weight

from common import (
    CATEGORY_LABELS,
    DATA_DIR,
    LABEL_TO_ID,
    MAX_SEQ_LEN,
    RESULTS_DIR,
    ensure_dirs,
    load_vocab,
    tokenize,
)

SEED = 42
EMBED_DIM = 48
BATCH_SIZE = 128
EPOCHS = 30


def encode_split(df: pd.DataFrame, vocab_to_id: dict[str, int]) -> tuple[np.ndarray, np.ndarray]:
    x = np.array(
        [tokenize(str(t), vocab_to_id, MAX_SEQ_LEN) for t in df["input_text"].fillna("")],
        dtype=np.int32,
    )
    y = np.array([LABEL_TO_ID[str(lbl)] for lbl in df["label"]], dtype=np.int32)
    return x, y


def build_logits_model(vocab_size: int) -> tf.keras.Model:
    inputs = tf.keras.Input(shape=(MAX_SEQ_LEN,), dtype=tf.int32, name="token_ids")
    # Masked average pooling ignores [PAD]=0 tokens so short 2-3 word app names
    # are not diluted by 13 zeros. Parallel Conv1D captures multi-word phrases.
    x_masked = tf.keras.layers.Embedding(
        input_dim=vocab_size,
        output_dim=EMBED_DIM,
        mask_zero=True,
        embeddings_regularizer=tf.keras.regularizers.l2(5e-5),
        name="token_embedding",
    )(inputs)
    avg_pool = tf.keras.layers.GlobalAveragePooling1D(name="pool_avg")(x_masked)

    x_dropped = tf.keras.layers.SpatialDropout1D(0.25)(x_masked)
    conv3 = tf.keras.layers.Conv1D(
        48,
        kernel_size=3,
        padding="same",
        activation="relu",
        kernel_regularizer=tf.keras.regularizers.l2(1e-4),
        name="conv3",
    )(x_dropped)
    pool3 = tf.keras.layers.GlobalMaxPooling1D(name="pool_conv3")(conv3)

    feat = tf.keras.layers.Concatenate(name="concat_features")([pool3, avg_pool])
    feat = tf.keras.layers.Dropout(0.35)(feat)
    feat = tf.keras.layers.Dense(
        48,
        activation="relu",
        kernel_regularizer=tf.keras.regularizers.l2(2e-4),
        name="dense_hidden",
    )(feat)
    feat = tf.keras.layers.Dropout(0.25)(feat)
    logits = tf.keras.layers.Dense(len(CATEGORY_LABELS), name="logits")(feat)
    return tf.keras.Model(inputs=inputs, outputs=logits, name="attention_lens_categorizer_logits")


def fit_temperature(logits: np.ndarray, y_true: np.ndarray) -> float:
    """Fit post-hoc temperature scaling T > 0 on validation NLL."""
    def nll(temp: float) -> float:
        scaled = logits / temp
        scaled = scaled - np.max(scaled, axis=1, keepdims=True)
        log_probs = scaled - np.log(np.sum(np.exp(scaled), axis=1, keepdims=True))
        return float(-np.mean(log_probs[np.arange(len(y_true)), y_true]))

    res = minimize_scalar(nll, bounds=(0.3, 5.0), method="bounded")
    return float(res.x)


def wrap_calibrated_softmax(logits_model: tf.keras.Model, temperature: float) -> tf.keras.Model:
    """Create final softmax model with temperature baked into final Dense weights."""
    inputs = logits_model.input
    penultimate = logits_model.get_layer("logits").input
    w, b = logits_model.get_layer("logits").get_weights()
    scaled_layer = tf.keras.layers.Dense(
        len(CATEGORY_LABELS),
        activation="softmax",
        name="probabilities",
    )
    outputs = scaled_layer(penultimate)
    scaled_layer.set_weights([w / temperature, b / temperature])
    return tf.keras.Model(inputs=inputs, outputs=outputs, name="attention_lens_categorizer")


def main() -> None:
    tf.keras.utils.set_random_seed(SEED)
    ensure_dirs([RESULTS_DIR])

    vocab, vocab_to_id = load_vocab()
    train_df = pd.read_csv(DATA_DIR / "train.csv")
    val_df = pd.read_csv(DATA_DIR / "val.csv")

    x_train, y_train = encode_split(train_df, vocab_to_id)
    x_val, y_val = encode_split(val_df, vocab_to_id)

    # Word-dropout augmentation on training batches: randomly mask 8% of non-pad
    # tokens to [UNK]=1 uniformly across all classes so [UNK] learns a neutral
    # prior rather than latching onto whichever class had more rare brand names.
    rng = np.random.default_rng(SEED)
    x_train_aug = x_train.copy()
    non_pad = x_train_aug > 3
    drop_mask = non_pad & (rng.random(x_train_aug.shape) < 0.08)
    x_train_aug[drop_mask] = 1
    # Also add 2% pure-[UNK] examples balanced across all 5 classes
    n_unk = max(50, len(x_train) // 50)
    unk_rows = np.zeros((n_unk, MAX_SEQ_LEN), dtype=np.int32)
    unk_rows[:, 0] = 1
    unk_rows[:, 1] = 1
    unk_labels = np.array([i % len(CATEGORY_LABELS) for i in range(n_unk)], dtype=np.int32)
    x_train_fit = np.vstack([x_train_aug, unk_rows])
    y_train_fit = np.concatenate([y_train, unk_labels])

    # Balanced dataset: mild/unit weights keep priors unbiased across classes
    raw_weights = compute_class_weight(
        class_weight="balanced",
        classes=np.arange(len(CATEGORY_LABELS)),
        y=y_train,
    )
    class_weight = {i: float(np.power(w, 0.25)) for i, w in enumerate(raw_weights)}

    logits_model = build_logits_model(len(vocab))
    logits_model.compile(
        optimizer=tf.keras.optimizers.Adam(learning_rate=6e-4),
        loss=tf.keras.losses.SparseCategoricalCrossentropy(from_logits=True),
        metrics=["accuracy"],
    )

    callbacks = [
        tf.keras.callbacks.EarlyStopping(
            monitor="val_loss", patience=5, restore_best_weights=True
        ),
        tf.keras.callbacks.ReduceLROnPlateau(
            monitor="val_loss", factor=0.5, patience=2, min_lr=1e-4
        ),
    ]

    history = logits_model.fit(
        x_train_fit,
        y_train_fit,
        validation_data=(x_val, y_val),
        epochs=EPOCHS,
        batch_size=BATCH_SIZE,
        class_weight=class_weight,
        callbacks=callbacks,
        verbose=2,
    )

    val_logits = logits_model.predict(x_val, verbose=0)
    temperature = fit_temperature(val_logits, y_val)
    final_model = wrap_calibrated_softmax(logits_model, temperature)

    model_path = RESULTS_DIR / "categorizer_keras.keras"
    final_model.save(model_path)

    train_meta = {
        "seed": SEED,
        "vocab_size": len(vocab),
        "embed_dim": EMBED_DIM,
        "max_seq_len": MAX_SEQ_LEN,
        "epochs_ran": len(history.history["loss"]),
        "best_val_loss": float(min(history.history["val_loss"])),
        "best_val_accuracy": float(max(history.history["val_accuracy"])),
        "class_weight": class_weight,
        "calibrated_temperature": temperature,
        "total_params": int(final_model.count_params()),
    }
    (RESULTS_DIR / "train_summary.json").write_text(
        json.dumps(train_meta, indent=2), encoding="utf-8"
    )
    print(json.dumps(train_meta, indent=2))


if __name__ == "__main__":
    main()
