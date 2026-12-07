"""Build assets/models/vocab.txt from ml_training/data/train.csv.

Format (1-based line = 0-based token ID, 1 token per line):
  0: [PAD]
  1: [UNK]
  2: [CLS]
  3: [SEP]
  4+: tokens sorted by descending frequency in train.csv, ties broken lexicographically.
"""

from __future__ import annotations

import json
from collections import Counter

import pandas as pd

from common import (
    ASSETS_MODELS_DIR,
    DATA_DIR,
    RESULTS_DIR,
    SPECIAL_TOKENS,
    SPLIT_PATTERN,
    ensure_dirs,
)

MAX_VOCAB_SIZE = 6000
MIN_FREQ = 2

# Package-structure TLDs and generic OS/filler tokens that carry no category
# signal and cause spurious correlations between F-Droid and Play Store rows.
STOPWORDS = {
    "com", "org", "net", "io", "in", "de", "ch", "co", "uk", "eu", "au", "jp",
    "fr", "ru", "cn", "br", "kr", "us", "me", "tv", "cc", "xyz", "info",
    "android", "app", "apps", "mobile", "free", "lite", "pro", "plus", "hd",
    "the", "and", "for", "of", "to", "a", "an", "by", "on", "with", "my",
}


def main() -> None:
    ensure_dirs([ASSETS_MODELS_DIR, RESULTS_DIR])
    train_df = pd.read_csv(DATA_DIR / "train.csv")

    counts: Counter[str] = Counter()
    for text in train_df["input_text"].fillna(""):
        for tok in SPLIT_PATTERN.split(str(text).lower()):
            if tok and tok not in SPECIAL_TOKENS and tok not in STOPWORDS:
                counts[tok] += 1

    # Filter by MIN_FREQ and sort deterministically (freq desc, token asc)
    eligible = [(tok, freq) for tok, freq in counts.items() if freq >= MIN_FREQ]
    eligible.sort(key=lambda item: (-item[1], item[0]))

    max_regular = MAX_VOCAB_SIZE - len(SPECIAL_TOKENS)
    selected = [tok for tok, _ in eligible[:max_regular]]
    vocab = SPECIAL_TOKENS + selected

    vocab_path = ASSETS_MODELS_DIR / "vocab.txt"
    vocab_path.write_text("\n".join(vocab) + "\n", encoding="utf-8")

    vocab_stats = {
        "total_unique_tokens_in_train": len(counts),
        "tokens_with_freq_ge_min": len(eligible),
        "min_freq": MIN_FREQ,
        "max_vocab_size": MAX_VOCAB_SIZE,
        "final_vocab_size": len(vocab),
        "special_tokens": {tok: idx for idx, tok in enumerate(SPECIAL_TOKENS)},
        "top_20_tokens": eligible[:20],
    }
    (RESULTS_DIR / "vocab_stats.json").write_text(
        json.dumps(vocab_stats, indent=2), encoding="utf-8"
    )
    print(f"Wrote {len(vocab)} tokens to {vocab_path}")


if __name__ == "__main__":
    main()
