#!/usr/bin/env python3
"""Build the English next-word bigram table for the alphabetic layout.

3.2.35: the alphabetic layout predicts the next word after a space / after
a candidate commit / at sentence start. The pinned rime-ice English wordlist
has no frequencies or bigram data, so this script derives a compact bigram
table from a fixed list of public-domain Project Gutenberg English books.

Source and license:
- All texts are from Project Gutenberg (https://www.gutenberg.org/) and are
  public domain in the United States. Each URL is pinned by SHA-256 below;
  a mismatch aborts the build. Only word-pair counts are emitted (facts,
  no source text is redistributed); Project Gutenberg headers/footers are
  stripped before counting.
- Output format: one line per head word, `head<TAB>next1,next2,...`.
  Both sides are lowercased ASCII word forms (`[a-z][a-z']*`, max 20 chars).
  Next words are sorted by descending count, ties alphabetical, capped at
  TOP_N per head; pairs with count < MIN_COUNT are dropped.
  The special head `<s>` holds sentence-start candidates.

Usage: build-english-bigrams.py [OUTPUT_PATH] [--source-dir DIR]
  --source-dir DIR  read pg<id>.txt files from an already-downloaded
                    directory instead of downloading them.
  OUTPUT_PATH       defaults to ci_scripts/assets/english_bigrams.tsv
"""

import collections
import hashlib
import re
import sys
import urllib.request
from pathlib import Path
from typing import Optional

# (Project Gutenberg ebook id, SHA-256 of cache/epub/<id>/pg<id>.txt)
BOOKS = [
    (1342, "3f6bb9d6f78e0293b56acd4714dd68cb7d6d1d293402031ce9d5a216bcaf9d75"),  # Pride and Prejudice
    (1661, "922e2a12ccb43a4c9544c260b2166c6ad2097aeb5957faeee113f173bb857cd0"),  # The Adventures of Sherlock Holmes
    (2701, "b5e88b71a1cda068e9ab1d94344c9d932338ba6da1a66def97a1aecd9cfcc87d"),  # Moby Dick
    (11, "01b38ea4c710a84bc18d0bd41271a5a1a92b94e97b2812f4dece97d4a694725e"),    # Alice's Adventures in Wonderland
    (74, "74d77384b123a6360db9ab58463cff8b38df8525fbdc6000c81ee388e1f3cf10"),    # The Adventures of Tom Sawyer
    (76, "d617a37aa7ae1e1a93dcde2634db2bccb86824e31e29a55230bdbf77d6872d59"),    # Adventures of Huckleberry Finn
    (345, "96cd16eacdbfebae8fdda5591f66e0cc8ee76be18e0cd1aca02bc00615782d28"),   # Dracula
    (84, "2b97b7f8aad508649481d8dd4f6b54f9b965ddb3ba634e9151c815f537b49e42"),    # Frankenstein
    (55, "969bffab7740d4d8a0bac332d78bd0152ad4a40a2efc52f06c74a9bb6120be75"),    # The Wonderful Wizard of Oz
    (120, "5bc08275eacea8640b1aa185c645283bb8c564d7b23df6b03437d229b4fc6ebd"),   # Treasure Island
    (113, "40709a2894f0816a97dd8a67d3082cfc4dac31e45b45ee55a908d62e1dd18c23"),   # The Secret Garden
    (2852, "aea75dfb3977a0a0222f838593c45dfbcb1af9fbb7bf5b60b1f13d5e452cbcf7"),  # The Hound of the Baskervilles
    (45, "89a5e9fb2e0bb44562a969785385366f94e1da736aebee7d9cdf459eb0b5f9f6"),    # Anne of Green Gables
    (16, "6b08714281fe38266a756741e4c62915cda7536c2f78cca501f7fd53f3f445ae"),    # Peter Pan
    (289, "98f6b6cda20087857cefe9121b71d6166c1b92423bb7645fdba3c45ff0c141e8"),   # The Wind in the Willows
    (215, "30f569c5671bba7bbc4a92ab6d8ee01a0d3be00f994819c77da62c28041eb8a2"),   # The Call of the Wild
    (236, "571353c4c69d127020fb16cd6a566f1d80101bc0fc3cf2b0c2ea5678bf4c769f"),   # The Jungle Book
    (64317, "ce760ec377accd352b41bb8f64504a72d7aa18ab3afb42ded2b56cecacf29e35"), # The Great Gatsby
    (46, "8c36b93723d454982df045ec0efdf2664e5a48e6b5e2f670e883575f75ad0cc8"),    # A Christmas Carol
    (1874, "8050f391661c1c45bd65c9584b4f93dec46cfc07cc7352e2169899f1e664b290"),  # The Railway Children
]

WORD_RE = re.compile(r"[A-Za-z]+(?:'[A-Za-z]+)*")
WORD_FILTER_RE = re.compile(r"^[a-z][a-z']*$")
MAX_WORD_LENGTH = 20
TOP_N = 12
MIN_COUNT = 2


def load_book(book_id: int, expected_sha256: str, source_dir: Optional[Path]) -> str:
    if source_dir is not None:
        path = source_dir / f"pg{book_id}.txt"
        if not path.is_file():
            raise SystemExit(f"missing source text: {path}")
        blob = path.read_bytes()
    else:
        url = f"https://www.gutenberg.org/cache/epub/{book_id}/pg{book_id}.txt"
        print(f"downloading {url}")
        with urllib.request.urlopen(url, timeout=120) as resp:
            blob = resp.read()
    digest = hashlib.sha256(blob).hexdigest()
    if digest != expected_sha256:
        raise SystemExit(f"Gutenberg pg{book_id} SHA-256 mismatch: {digest}")
    return blob.decode("utf-8-sig", errors="ignore")


def strip_gutenberg(text: str) -> str:
    start = re.search(
        r"\*\*\* START OF (?:THE|THIS) PROJECT GUTENBERG EBOOK.*?\*\*\*", text, re.S)
    if start:
        text = text[start.end():]
    end = re.search(r"\*\*\* END OF (?:THE|THIS) PROJECT GUTENBERG EBOOK", text)
    if end:
        text = text[:end.start()]
    return text


def collect_bigrams(source_dir: Optional[Path]) -> collections.Counter:
    bigrams: collections.Counter = collections.Counter()
    for book_id, expected_sha256 in BOOKS:
        text = load_book(book_id, expected_sha256, source_dir)
        text = strip_gutenberg(text)
        text = text.replace("\u2019", "'").replace("\u2018", "'")
        sentences = re.split(r"(?<=[.!?])\s+|\n+", text)
        kept = 0
        for sentence in sentences:
            words = [word.lower() for word in WORD_RE.findall(sentence)]
            words = [word for word in words
                     if WORD_FILTER_RE.match(word) and len(word) <= MAX_WORD_LENGTH]
            if not words:
                continue
            bigrams[("<s>", words[0])] += 1
            for first, second in zip(words, words[1:]):
                if first == second:
                    continue
                bigrams[(first, second)] += 1
            kept += 1
        print(f"pg{book_id}: {kept} sentences")
    return bigrams


def build_table(bigrams: collections.Counter) -> dict[str, list[str]]:
    heads: dict[str, list[tuple[str, int]]] = collections.defaultdict(list)
    for (head, next_word), count in bigrams.items():
        if count >= MIN_COUNT:
            heads[head].append((next_word, count))
    table: dict[str, list[str]] = {}
    for head, entries in heads.items():
        entries.sort(key=lambda item: (-item[1], item[0]))
        table[head] = [word for word, _ in entries[:TOP_N]]
    return table


def main() -> int:
    root = Path(__file__).resolve().parent.parent
    args = sys.argv[1:]
    source_dir = None
    positional: list[str] = []
    index = 0
    while index < len(args):
        if args[index] == "--source-dir":
            if index + 1 >= len(args):
                raise SystemExit("--source-dir needs a path")
            source_dir = Path(args[index + 1])
            index += 2
        else:
            positional.append(args[index])
            index += 1
    out = Path(positional[0]) if positional else (
        root / "ci_scripts/assets/english_bigrams.tsv")

    bigrams = collect_bigrams(source_dir)
    table = build_table(bigrams)
    lines = [
        "# English next-word bigram table for the Hamster alphabetic layout.",
        "# Source: Project Gutenberg public-domain texts (US), pinned by SHA-256 in",
        "# ci_scripts/build-english-bigrams.py; word-pair counts only, no source text.",
        "# Format: head<TAB>next1,next2,... (lowercase, frequency desc); <s> = sentence start.",
        "# Regenerate with ci_scripts/build-english-bigrams.py; do not edit by hand.",
        f"# heads: {len(table)}",
    ]
    for head in sorted(table):
        lines.append(head + "\t" + ",".join(table[head]))
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text("\n".join(lines) + "\n", encoding="utf-8")
    entry_count = sum(len(values) for values in table.values())
    print(f"wrote {out} ({out.stat().st_size} bytes, {len(table)} heads, {entry_count} entries)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
