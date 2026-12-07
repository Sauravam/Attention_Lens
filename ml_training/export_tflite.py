"""Export quantized TFLite model and generate Dart/Python golden parity test cases."""

from __future__ import annotations

import json
import os
import time

os.environ.setdefault("TF_CPP_MIN_LOG_LEVEL", "2")

import numpy as np
import tensorflow as tf

from common import (
    ASSETS_MODELS_DIR,
    CATEGORY_LABELS,
    MAX_SEQ_LEN,
    RESULTS_DIR,
    TEST_ASSETS_DIR,
    ensure_dirs,
    format_model_input,
    load_vocab,
    tokenize,
)

# 36 diverse golden cases covering:
# - all 5 categories
# - appName + packageId formatting
# - edge cases (empty tokens, punctuation, hyphens, underscores, >16 tokens, unknown words)
GOLDEN_CASES: list[tuple[str, str, str]] = [
    ("Instagram", "com.instagram.android", "social"),
    ("WhatsApp", "com.whatsapp", "social"),
    ("Mastodon", "org.joinmastodon.android", "social"),
    ("Signal", "org.thoughtcrime.securesms", "social"),
    ("Discord", "com.discord", "social"),
    ("ShareChat", "in.mohalla.sharechat", "social"),
    ("Notion", "notion.id", "deep_work"),
    ("Obsidian", "com.obsidianmd.obsidian", "deep_work"),
    ("Slack", "com.slack", "deep_work"),
    ("Todoist", "com.todoist", "deep_work"),
    ("Google Docs", "com.google.android.apps.docs", "deep_work"),
    ("Airtable", "com.airtable.airtable", "deep_work"),
    ("GitHub", "com.github.android", "deep_work"),
    ("Duolingo", "com.duolingo", "learning"),
    ("Coursera", "com.coursera.android", "learning"),
    ("Khan Academy", "org.khanacademy.android", "learning"),
    ("Unacademy", "com.unacademyapp", "learning"),
    ("LeetCode", "com.leetcode.android", "learning"),
    ("AnkiDroid", "com.ichi2.anki", "learning"),
    ("YouTube", "com.google.android.youtube", "entertainment"),
    ("Netflix", "com.netflix.mediaclient", "entertainment"),
    ("Spotify", "com.spotify.music", "entertainment"),
    ("Hotstar", "com.hotstar.android", "entertainment"),
    ("Minecraft", "com.mojang.minecraftpe", "entertainment"),
    ("Chess.com", "com.chess", "entertainment"),
    ("Gmail", "com.google.android.gm", "utility"),
    ("Google Maps", "com.google.android.apps.maps", "utility"),
    ("PhonePe", "com.phonepe.app", "utility"),
    ("Paytm", "net.one97.paytm", "utility"),
    ("ProtonVPN", "ch.protonvpn.android", "utility"),
    ("Google Clock", "com.google.android.deskclock", "utility"),
    ("Adobe Acrobat Reader", "com.adobe.reader", "utility"),
    # Tokenizer edge cases (leading/trailing delimiters, underscores, >16 tokens, all unknown)
    ("  Focus_To-Do..App ", "com.example.focus_task", "deep_work"),
    ("Super Long Photo Video Music Movie Game Stream Player Editor Pro Plus Max Edition", "com.long.pkg.name.extra.tokens", "entertainment"),
    ("zxqvbnm_unknown_app", "com.zxqvbnm.unknown", "utility"),
    ("", "com.google.android.calculator", "utility"),
]


def main() -> None:
    ensure_dirs([ASSETS_MODELS_DIR, TEST_ASSETS_DIR, RESULTS_DIR])
    keras_model = tf.keras.models.load_model(RESULTS_DIR / "categorizer_keras.keras")

    # Export concrete function with fixed [1, 16] or [None, 16] int32 signature
    converter = tf.lite.TFLiteConverter.from_keras_model(keras_model)
    converter.optimizations = [tf.lite.Optimize.DEFAULT]
    converter.target_spec.supported_ops = [tf.lite.OpsSet.TFLITE_BUILTINS]
    tflite_bytes = converter.convert()

    tflite_path = ASSETS_MODELS_DIR / "categorizer.tflite"
    tflite_path.write_bytes(tflite_bytes)

    # Verify TFLite interpreter, tensor shapes/dtypes, ops, and latency
    interpreter = tf.lite.Interpreter(model_path=str(tflite_path))
    interpreter.allocate_tensors()

    input_details = interpreter.get_input_details()
    output_details = interpreter.get_output_details()
    assert list(input_details[0]["shape"]) == [1, MAX_SEQ_LEN], input_details
    assert input_details[0]["dtype"] == np.int32, input_details
    assert list(output_details[0]["shape"]) == [1, len(CATEGORY_LABELS)], output_details
    assert output_details[0]["dtype"] == np.float32, output_details

    # Inspect ops to ensure zero Flex/Select-TF ops
    op_names = sorted({op["op_name"] for op in interpreter._get_ops_details()})
    flex_ops = [op for op in op_names if op.startswith("Flex")]
    assert not flex_ops, f"Unexpected Select-TF ops found: {flex_ops}"

    _, vocab_to_id = load_vocab()
    golden_records = []
    latencies_ms = []

    for app_name, package_id, expected_label in GOLDEN_CASES:
        combined = format_model_input(app_name, package_id)
        token_ids = tokenize(combined, vocab_to_id, MAX_SEQ_LEN)
        inp = np.array([token_ids], dtype=np.int32)

        t0 = time.perf_counter()
        interpreter.set_tensor(input_details[0]["index"], inp)
        interpreter.invoke()
        probs = interpreter.get_tensor(output_details[0]["index"])[0]
        latencies_ms.append((time.perf_counter() - t0) * 1000.0)

        top_idx = int(np.argmax(probs))
        golden_records.append({
            "appName": app_name,
            "packageId": package_id,
            "inputText": combined,
            "expectedTokenIds": token_ids,
            "expectedTopIndex": top_idx,
            "expectedTopCategory": CATEGORY_LABELS[top_idx],
            "expectedConfidence": round(float(probs[top_idx]), 6),
            "expectedLabel": expected_label,
        })

    golden_payload = {
        "maxSeqLen": MAX_SEQ_LEN,
        "categoryLabels": CATEGORY_LABELS,
        "tfliteSizeBytes": len(tflite_bytes),
        "cases": golden_records,
    }
    golden_path = TEST_ASSETS_DIR / "golden_parity.json"
    golden_path.write_text(json.dumps(golden_payload, indent=2), encoding="utf-8")

    export_info = {
        "tflite_path": str(tflite_path),
        "tflite_size_bytes": len(tflite_bytes),
        "tflite_size_kb": round(len(tflite_bytes) / 1024.0, 2),
        "input_shape": [int(x) for x in input_details[0]["shape"]],
        "input_dtype": str(input_details[0]["dtype"]),
        "output_shape": [int(x) for x in output_details[0]["shape"]],
        "output_dtype": str(output_details[0]["dtype"]),
        "tflite_ops": op_names,
        "has_select_tf_ops": bool(flex_ops),
        "mean_inference_ms_cpu": round(float(np.mean(latencies_ms)), 4),
        "p95_inference_ms_cpu": round(float(np.percentile(latencies_ms, 95)), 4),
        "golden_cases_count": len(golden_records),
    }
    (RESULTS_DIR / "export_summary.json").write_text(
        json.dumps(export_info, indent=2), encoding="utf-8"
    )
    print(json.dumps(export_info, indent=2))


if __name__ == "__main__":
    main()
