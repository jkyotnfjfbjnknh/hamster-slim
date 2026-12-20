#!/usr/bin/env python3
"""Build the English completion wordlist for the alphabetic layout.

3.2.18: the English (alphabetic) layout gets a frontend completion strip
that does NOT go through Rime. Its word source is the same pinned
rime-ice revision the schema builder uses: melt_eng's dictionaries
(en_dicts/en.dict.yaml -- the main list -- plus en_dicts/en_ext.dict.yaml
as a supplement). Verified against the pinned source: the entries carry
no usable weights (two columns, word + spelling; en_ext has a handful of
1/2 disambiguation weights) and the main list is ordered alphabetically,
NOT by frequency -- so the loader ranks completions by word length and
then alphabetically (shorter completions are the common words). The
output is a plain text file, one word per line in source order.
3.2.30 brick build: it is NOT bundled in the app; build-schema-fixed.sh
writes it into the external dict pack as build/english_words.txt (same
channel as nextword.tsv), and the keyboard reads it from the deployed
Rime build directory. Old packs without this file remain valid; English
completion simply stays empty.

Only single-token word forms are kept (letters with optional internal
apostrophes, e.g. "don't", "o'clock"); phrases, file names and other
non-word entries from en_ext are dropped. Duplicates are removed by
lowercased form, first occurrence wins (en before en_ext, matching
their frequency value). Lines starting with '#' are provenance header
and are skipped by the loader.

Usage: build-english-wordlist.py [OUTPUT_PATH] [--source-dir DIR]
  --source-dir DIR  read en_dicts from an already-extracted pinned
                    rime-ice tree instead of downloading it (used by
                    build-schema-fixed.sh, which has the same tree).
The pinned revision constants below MUST stay in sync with
ci_scripts/build-schema-fixed.sh (ICE_REF / ICE_SHA256).
"""

import hashlib
import io
import re
import sys
import tarfile
import urllib.request
from pathlib import Path

ICE_REPO = "iDvel/rime-ice"
ICE_REF = "927e1cf1d3eeb9bf4be85e3f684dba4dd485b6f6"
ICE_SHA256 = "3c78386c45eba9bada065300e3e2ffcbc267d50e839892a34fa3116eae9e1817"

WORD_RE = re.compile(r"^[A-Za-z][A-Za-z']*$")


def dict_entries(text: str):
    """Yield the word column of a rime .dict.yaml body (after the '...' line)."""
    lines = text.splitlines()
    try:
        start = lines.index("...") + 1
    except ValueError:
        raise SystemExit("dict file has no '...' header terminator")
    for line in lines[start:]:
        if not line or line.startswith("#"):
            continue
        word = line.split("\t")[0].strip()
        # Normalize the typographic apostrophe to ASCII so prefix
        # matching against typed text (ASCII ') works.
        word = word.replace("\u2019", "'")
        if word:
            yield word


def main() -> int:
    root = Path(__file__).resolve().parent.parent
    args = sys.argv[1:]
    source_dir = None
    positional: list[str] = []
    i = 0
    while i < len(args):
        if args[i] == "--source-dir":
            if i + 1 >= len(args):
                raise SystemExit("--source-dir needs a path")
            source_dir = Path(args[i + 1])
            i += 2
        else:
            positional.append(args[i])
            i += 1
    out = Path(positional[0]) if positional else (
        root / "ci_scripts/assets/english_words.txt")

    words: list[str] = []
    seen: set[str] = set()
    if source_dir is not None:
        for member_name in ("en_dicts/en.dict.yaml", "en_dicts/en_ext.dict.yaml"):
            path = source_dir / member_name
            if not path.is_file():
                raise SystemExit(f"missing source dict: {path}")
            text = path.read_text(encoding="utf-8")
            kept = 0
            for word in dict_entries(text):
                if not WORD_RE.search(word):
                    continue
                key = word.lower()
                if key in seen:
                    continue
                seen.add(key)
                words.append(word)
                kept += 1
            print(f"{member_name}: kept {kept} words")
    else:
        url = f"https://codeload.github.com/{ICE_REPO}/tar.gz/{ICE_REF}"
        print(f"downloading {url}")
        with urllib.request.urlopen(url, timeout=120) as resp:
            blob = resp.read()
        digest = hashlib.sha256(blob).hexdigest()
        if digest != ICE_SHA256:
            raise SystemExit(f"rime-ice source SHA-256 mismatch: {digest}")

        with tarfile.open(fileobj=io.BytesIO(blob), mode="r:gz") as tar:
            for member_name in ("en_dicts/en.dict.yaml", "en_dicts/en_ext.dict.yaml"):
                member = next(m for m in tar.getmembers()
                              if m.name.endswith("/" + member_name))
                text = tar.extractfile(member).read().decode("utf-8")
                kept = 0
                for word in dict_entries(text):
                    if not WORD_RE.search(word):
                        continue
                    key = word.lower()
                    if key in seen:
                        continue
                    seen.add(key)
                    words.append(word)
                    kept += 1
                print(f"{member_name}: kept {kept} words")

    header = [
        "# English completion wordlist for the Hamster alphabetic layout.",
        f"# Source: {ICE_REPO} @ {ICE_REF} (en_dicts/en.dict.yaml + en_ext.dict.yaml),",
        "# source order preserved (alphabetical in the source), deduplicated by lowercase form.",
        "# Regenerate with ci_scripts/build-english-wordlist.py; do not edit by hand.",
        f"# words: {len(words)}",
    ]
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text("\n".join(header + words) + "\n", encoding="utf-8")
    print(f"wrote {out} ({out.stat().st_size} bytes, {len(words)} words)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
