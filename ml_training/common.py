"""Shared constants, taxonomy labels, and Dart-parity tokenizer for Attention Lens."""

from __future__ import annotations

import re
from pathlib import Path
from typing import Iterable

# Exact order from lib/services/auto_categorization_service.dart
CATEGORY_LABELS: list[str] = [
    "deep_work",      # 0
    "social",         # 1
    "learning",       # 2
    "entertainment",  # 3
    "utility",        # 4
]
LABEL_TO_ID: dict[str, int] = {label: i for i, label in enumerate(CATEGORY_LABELS)}

# Special tokens matching assets/models/vocab.txt header
SPECIAL_TOKENS: list[str] = ["[PAD]", "[UNK]", "[CLS]", "[SEP]"]
PAD_ID = 0
UNK_ID = 1
CLS_ID = 2
SEP_ID = 3

MAX_SEQ_LEN = 16
SPLIT_PATTERN = re.compile(r"[\s_\-\.]+")
CAMEL_PATTERN = re.compile(r"(?<=[a-z])(?=[A-Z])|(?<=[A-Z])(?=[A-Z][a-z])|(?<=[a-zA-Z])(?=[0-9])|(?<=[0-9])(?=[a-zA-Z])")

REPO_ROOT = Path(__file__).resolve().parent.parent
ML_DIR = Path(__file__).resolve().parent
DATA_DIR = ML_DIR / "data"
RAW_DATA_DIR = DATA_DIR / "raw"
RESULTS_DIR = ML_DIR / "results"
ASSETS_MODELS_DIR = REPO_ROOT / "assets" / "models"
TEST_ASSETS_DIR = REPO_ROOT / "test" / "assets"


def format_model_input(app_name: str, package_id: str = "") -> str:
    """Format app display name and package identifier into a single input string.

    Must match AutoCategorizationService.formatModelInput(appName, packageId) in Dart.
    """
    a = (app_name or "").strip()
    p = (package_id or "").strip()
    if a and p:
        return f"{a} {p}"
    return a or p


DOMAIN_SUFFIXES = {"vpn", "app", "sms", "cam", "gps", "pdf", "msg", "bot", "doc", "edu"}


def _split_compound_word(word: str, vocab_to_id: dict[str, int]) -> list[int]:
    """Fallback subword decomposition for unseen compound app names/packages.

    For an OOV lowercase token:
      1. Prefer a clean 2-way split where both left and right halves are >= 4 chars
         (or right is a known 3-char domain suffix) and both exist in vocab_to_id.
      2. Otherwise check if a >= 4-char prefix or >= 4-char suffix (or known 3-char
         domain suffix) exists in vocab_to_id.
      3. Otherwise return [UNK_ID].
    """
    n = len(word)
    if n >= 7:
        best_split: tuple[int, int] | None = None
        best_score = -1
        for i in range(3, n - 2):
            left = word[:i]
            right = word[i:]
            left_ok = len(left) >= 4 or (len(left) >= 3 and len(right) >= 4)
            right_ok = len(right) >= 4 or right in DOMAIN_SUFFIXES
            if left_ok and right_ok and left in vocab_to_id and right in vocab_to_id:
                score = min(len(left), len(right))
                if score > best_score:
                    best_score = score
                    best_split = (vocab_to_id[left], vocab_to_id[right])
        if best_split is not None:
            return [best_split[0], best_split[1]]

    if n >= 6:
        for length in range(n - 1, 2, -1):
            suffix = word[n - length:]
            if (len(suffix) >= 4 or suffix in DOMAIN_SUFFIXES) and suffix in vocab_to_id:
                return [vocab_to_id[suffix]]
            prefix = word[:length]
            if len(prefix) >= 4 and prefix in vocab_to_id:
                return [vocab_to_id[prefix]]

    return [UNK_ID]


def tokenize(text: str, vocab_to_id: dict[str, int], max_len: int = MAX_SEQ_LEN) -> list[int]:
    """Tokenize text into a fixed-length list of integer IDs.

    Parity rules with Dart AutoCategorizationService.tokenize():
      1. Split on r'[\\s_\\-\\.]+' preserving case first.
      2. For each raw segment:
         - Lowercase it; if directly in vocab_to_id -> emit that ID.
         - Else split CamelCase / digit boundaries; if >1 sub-parts, resolve each
           via vocab_to_id or _split_compound_word.
         - Else run _split_compound_word on the lowercase token.
      3. Truncate to max_len and zero-pad with 0 [PAD].
    """
    raw_segments = [s for s in SPLIT_PATTERN.split(text.strip()) if s]
    ids: list[int] = []

    for seg in raw_segments:
        low = seg.lower()
        if low in vocab_to_id:
            ids.append(vocab_to_id[low])
        else:
            camel_parts = [p.lower() for p in CAMEL_PATTERN.split(seg) if p]
            if len(camel_parts) > 1:
                for part in camel_parts:
                    if part in vocab_to_id:
                        ids.append(vocab_to_id[part])
                    else:
                        ids.extend(_split_compound_word(part, vocab_to_id))
                    if len(ids) >= max_len:
                        break
            else:
                ids.extend(_split_compound_word(low, vocab_to_id))
        if len(ids) >= max_len:
            ids = ids[:max_len]
            break

    while len(ids) < max_len:
        ids.append(PAD_ID)
    return ids


def load_vocab(vocab_path: Path | None = None) -> tuple[list[str], dict[str, int]]:
    """Load vocab.txt where line index == token ID."""
    path = vocab_path or (ASSETS_MODELS_DIR / "vocab.txt")
    lines = [line.strip() for line in path.read_text(encoding="utf-8").splitlines()]
    if lines and lines[-1] == "":
        lines = lines[:-1]
    vocab_to_id = {tok: idx for idx, tok in enumerate(lines)}
    return lines, vocab_to_id


def normalize_name(name: str) -> str:
    """Normalize app name for deduplication across splits."""
    return re.sub(r"[^a-z0-9]+", "", (name or "").lower())


def normalize_package(pkg: str) -> str:
    """Normalize package ID for deduplication across splits."""
    return (pkg or "").strip().lower()


def ensure_dirs(paths: Iterable[Path]) -> None:
    for p in paths:
        p.mkdir(parents=True, exist_ok=True)
