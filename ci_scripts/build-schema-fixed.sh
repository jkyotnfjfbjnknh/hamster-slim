#!/usr/bin/env bash
# Build the offline Rime schema resources from immutable source revisions.
#
# This file is intentionally separate from InputSchemaBuild.sh: it does not
# modify the existing builder or Xcode project. Without --deployer it produces
# a SOURCE-ONLY fallback; source YAML/dictionaries are not precompiled binaries.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
OUT=""
WORK=""
KEEP_WORK=0
DEPLOYER=""
THIRD_PARTY_NOTICES=""
# Dictionary profile (3.2.17): "none" (3.2.26) ships zero dictionary
# data — no dict sources, no prebuilt .bin; the app is a brick until a
# dict pack is downloaded through the dict-update channel. Schema/config/
# lua/opencc/symbols stay so the downloaded pack (build/ only) completes
# a working setup. "core" ships the slim build — rime_ice
# compiles only the core subset (8105 + base + others) and the big dict
# sources stay out of the package; the full dictionary is delivered by
# the dict-update channel instead. "full" keeps every dictionary (used
# by CI to build the full-dictionary test data / packs). Default is
# "full" so direct invocations keep the historical behaviour; the CI
# shipping step passes --dict-profile core explicitly.
DICT_PROFILE="full"

ICE_REPO="iDvel/rime-ice"
ICE_REF="927e1cf1d3eeb9bf4be85e3f684dba4dd485b6f6"
ICE_SHA256="3c78386c45eba9bada065300e3e2ffcbc267d50e839892a34fa3116eae9e1817"
PRELUDE_REPO="rime/rime-prelude"
PRELUDE_REF="082425ea0684bca36474415d4a0e8db9b016487e"
PRELUDE_SHA256="66239ba4745d54471e5ce5540b45e86ec663ff5dba004cb23c95531a3bdec00f"

usage() {
  cat <<'USAGE'
Usage: build-schema-fixed.sh [options]

Creates Resources/SharedSupport/SharedSupport.zip and rime-ice.zip.
Default mode is a reproducible SOURCE-ONLY fallback: deployment happens on
first app launch and no .bin file is claimed to be precompiled.

Options:
  --deployer FILE              macOS rime_deployer compatible with librime 1.17
  --third-party-notices FILE   copy release third-party-notices.zip into archive
  --dict-profile core|full|none  dictionary subset to compile/ship (default full)
  --out DIR                    output directory (default Resources/SharedSupport)
  --keep-work                  retain the temporary source/deploy tree
  -h, --help                   show this help

The deployer is never downloaded or guessed. It must be supplied by CI and
must be built from the same librime 1.17 ABI as the app's framework. A 1.17
XCFramework alone is not a deployer and cannot be used for this option.
USAGE
}
die() { echo "build-schema-fixed: $*" >&2; exit 1; }
need_cmd() { command -v "$1" >/dev/null 2>&1 || die "missing command: $1"; }
sha256() { shasum -a 256 "$1" 2>/dev/null | awk '{print $1}' || sha256sum "$1" | awk '{print $1}'; }

while [ "$#" -gt 0 ]; do
  case "$1" in
    --deployer) [ "$#" -ge 2 ] || die "--deployer needs a path"; DEPLOYER=$2; shift 2 ;;
    --third-party-notices) [ "$#" -ge 2 ] || die "--third-party-notices needs a path"; THIRD_PARTY_NOTICES=$2; shift 2 ;;
    --dict-profile) [ "$#" -ge 2 ] || die "--dict-profile needs a value"; DICT_PROFILE=$2; shift 2 ;;
    --out) [ "$#" -ge 2 ] || die "--out needs a path"; OUT=$2; shift 2 ;;
    --keep-work) KEEP_WORK=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) die "unknown option: $1" ;;
  esac
done
case "$DICT_PROFILE" in
  core|full|none) ;;
  *) die "unknown --dict-profile: $DICT_PROFILE (expected core, full or none)" ;;
esac
# Brick profile never runs the deployer: there is nothing to compile and
# no .bin may ship. A supplied deployer is ignored, not an error, so CI
# can switch profiles without changing its invocation.
if [ "$DICT_PROFILE" = "none" ] && [ -n "$DEPLOYER" ]; then
  echo "none profile: ignoring supplied deployer (no dictionary to compile)"
  DEPLOYER=""
fi
[ -n "$OUT" ] || OUT="${ROOT}/Resources/SharedSupport"

for c in curl tar unzip zip python3; do need_cmd "$c"; done
[ -z "$DEPLOYER" ] || { [ -x "$DEPLOYER" ] || die "deployer is not executable: $DEPLOYER"; [ "$(uname -s)" = Darwin ] || die "rime_deployer execution requires macOS"; }
[ -z "$THIRD_PARTY_NOTICES" ] || [ -f "$THIRD_PARTY_NOTICES" ] || die "notices archive not found: $THIRD_PARTY_NOTICES"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/hamster-schema.XXXXXXXX")"
cleanup() { [ "$KEEP_WORK" -eq 1 ] || rm -rf "$WORK"; }
trap cleanup EXIT
mkdir -p "$WORK/src" "$WORK/shared" "$WORK/user" "$WORK/downloads"

download() {
  local name=$1 repo=$2 ref=$3 expected=$4 archive="$WORK/downloads/$1.tar.gz"
  curl --fail --location --silent --show-error --retry 3 --connect-timeout 30 \
    "https://codeload.github.com/${repo}/tar.gz/${ref}" -o "$archive"
  local actual; actual=$(sha256 "$archive")
  [ "$actual" = "$expected" ] || die "$name source SHA-256 mismatch: $actual"
  mkdir -p "$WORK/src/$name"
  tar -xzf "$archive" -C "$WORK/src/$name" --strip-components=1
}

download ice "$ICE_REPO" "$ICE_REF" "$ICE_SHA256"
download prelude "$PRELUDE_REPO" "$PRELUDE_REF" "$PRELUDE_SHA256"

# HamsterSlim English layout policy (3.2.18): suggestions are split by
# layout -- the 9-key (t9) schema is Chinese-only, the 26-key (rime_ice)
# schema keeps its English association, and the alphabetic layout has its
# own frontend completion (not Rime-based).
# History: v3.2.7-v3.2.9 enabled English on t9 via the Hamster recipe
# (uncomment the melt_eng translator in t9.schema.yaml + install
# others/Hamster/melt_eng.custom.yaml, whose xlit rule is a *replacing*
# letters->digits projection) and broke 26-key English, because the
# shared melt_eng prism was compiled with digit-only spellings ("the"
# -> "843") and letter input could never match it again. v3.2.10 split
# the prisms (letter melt_eng for rime_ice + digit melt_eng_t9 for t9).
# 3.2.18 removes t9 English entirely by the user's decision: t9 keeps
# the upstream commented-out translator, the melt_eng_t9 derivation is
# gone, and melt_eng stays letter-based serving rime_ice only.
# The melt_eng.custom.yaml guard stays: installing that patch would
# digit-project the shared letter prism and break 26-key English.
grep -Fq '    # - table_translator@melt_eng' "$WORK/src/ice/t9.schema.yaml" \
  || die "t9 melt_eng translator is not in its upstream commented-out state"
if grep -Eq '^    - table_translator@melt_eng' "$WORK/src/ice/t9.schema.yaml"; then
  die "t9 melt_eng translator must stay commented out (3.2.18: 9-key is Chinese-only)"
fi
[ ! -f "$WORK/src/ice/melt_eng.custom.yaml" ] || die "melt_eng.custom.yaml must not be installed (it digit-projects the shared letter prism)"

# The application expects a flat Rime shared-data directory. Copy the actual
# source inputs, not the repository's docs or CI metadata.
cp -a "$WORK/src/ice"/. "$WORK/shared/"
cp -a "$WORK/src/prelude"/{key_bindings.yaml,punctuation.yaml,symbols.yaml} "$WORK/shared/" 2>/dev/null || true
cp -a "$ROOT/Resources/SharedSupport/hamster.yaml" "$WORK/shared/hamster.yaml"
mkdir -p "$WORK/shared/Licenses"
cp -a "$WORK/src/ice/LICENSE" "$WORK/shared/Licenses/rime-ice-GPL-3.0"
cp -a "$WORK/src/prelude/LICENSE" "$WORK/shared/Licenses/rime-prelude"
cp -a "$WORK/src/ice/others/docs/Credits.md" "$WORK/shared/Licenses/rime-ice-Credits.md"

# Slim-down (2026-11-25, step 2): the app runs only rime_ice (full pinyin).
# Drop everything the engine never loads, from both the shared-data tree and
# the user-data source tree, so both zips stay slim.
# - double_pinyin*.schema.yaml: double-pinyin schemas (schema_list is rime_ice only)
# - t9.schema.yaml is KEPT since 3.2.7: the 9-key keyboard sends digit key
#   codes 2-9 and auto-selects the t9 schema (rime_ice's "中文九键", which
#   __includes rime_ice.schema.yaml and maps pinyin spellings to digits).
#   Without it 9-key typing committed bare digits.
# - cn_dicts/41448.dict.yaml: commented out of rime_ice.dict.yaml's import_tables
# - others/: repo extras (README images, docs, iRime themes, no_lua_schema
#   variants, patch examples, plum recipes, Go build tools) — never loaded
# - recipe.yaml: plum package manifest for the repo, not read by the deployer
# - en_dicts/cn_en_*.txt (except cn_en.txt): per-double-pinyin variants of the
#   cn_en user dict; only the full-pinyin cn_en.txt is deployed
# - lua spacers/is_in_user_dict/t9_preedit/debuger/cold_word_drop: not
#   referenced by rime_ice, melt_eng or radical_pinyin (cold_word_drop only
#   appears in a plum recipe); convert_ar_num_to_zh.lua stays because
#   date_translator.lua requires it. essay.txt went with the rime-essay
#   download, which no schema imports (it is luna_pinyin's corpus).
for d in "$WORK/shared" "$WORK/src/ice"; do
  rm -f "$d"/double_pinyin.schema.yaml "$d"/double_pinyin_*.schema.yaml \
    "$d"/cn_dicts/41448.dict.yaml "$d"/recipe.yaml \
    "$d"/en_dicts/cn_en_abc.txt "$d"/en_dicts/cn_en_double_pinyin.txt \
    "$d"/en_dicts/cn_en_flypy.txt "$d"/en_dicts/cn_en_jiajia.txt \
    "$d"/en_dicts/cn_en_mspy.txt "$d"/en_dicts/cn_en_sogou.txt \
    "$d"/en_dicts/cn_en_ziguang.txt \
    "$d"/lua/cn_en_spacer.lua "$d"/lua/en_spacer.lua \
    "$d"/lua/is_in_user_dict.lua "$d"/lua/t9_preedit.lua "$d"/lua/debuger.lua
  rm -rf "$d"/others "$d"/lua/cold_word_drop
  # HamsterSlim: desktop-frontend configs (Squirrel/Weasel) are never read by
  # this app, and default.yaml's schema_list keeps only rime_ice + t9 (the
  # double-pinyin schema files are already deleted above; the app also prunes
  # schema_list to rime_ice+t9 at deployment time).
  rm -f "$d"/squirrel.yaml "$d"/weasel.yaml
  if [ -f "$d/default.yaml" ]; then
    sed -i.bak '/- schema: double_pinyin/d' "$d/default.yaml"
    rm -f "$d/default.yaml.bak"
  fi
done

# HamsterSlim: slim the user-data zip (rime-ice.zip) only. It is expanded into
# the Rime user_data_dir, whose dictionary sources duplicate SharedSupport
# (shared_data_dir) byte for byte (~46 MB raw). librime resolves dictionary
# source files across user_data_dir -> shared_data_dir, and deployment in the
# main app builds tables with shared_data_dir = SharedSupport, so the three
# large cn_dicts sources are dropped from the user tree only. Small tables
# (8105, others) and every schema/config/lua file stay, so the user tree
# remains a complete editable config set.
rm -f "$WORK/src/ice"/cn_dicts/base.dict.yaml \
  "$WORK/src/ice"/cn_dicts/ext.dict.yaml \
  "$WORK/src/ice"/cn_dicts/tencent.dict.yaml
rm -rf "$WORK/src/ice"/.github

# Pack verification marker (2026-12-07, full profile only): one coined
# entry appended to others.dict.yaml in both trees, so a downloaded dict
# pack can be proven live on device — type its full code and the marker
# phrase must surface (it exists in no other dictionary, and the core
# profile / bundled payload never carries it, so its appearance can only
# come from the downloaded pack). The phrase is a made-up joke name the
# user picked as the marker; weight is huge but the code path is unique,
# so it cannot distort any real ranking.
if [ "$DICT_PROFILE" = "full" ]; then
  for d in "$WORK/shared" "$WORK/src/ice"; do
    printf '唐东明是大傻逼\ttang dong ming shi da sha bi\t999999\n' >> "$d/cn_dicts/others.dict.yaml"
    grep -Fq '唐东明是大傻逼' "$d/cn_dicts/others.dict.yaml" \
      || die "marker entry append failed: $d/cn_dicts/others.dict.yaml"
  done
  echo "pack verification marker appended to others.dict.yaml (full profile only)"
fi

# Core-dictionary cut (3.2.17, --dict-profile core): rime_ice compiles
# only the core subset — 8105 (chars) + base (the high-frequency base
# vocabulary) + others. The tencent word-vector dictionary and the ext
# dictionary leave import_tables entirely, and their sources leave both
# trees, so neither the compiled table nor the package carries them;
# the full dictionary is a downloadable dict pack (3.2.15 channel).
# This runs BEFORE the deployer: the imports define what gets compiled.
# base.dict.yaml's source is only removed from the shared tree AFTER
# deployment (see below) — the deployer still needs it as compile input.
if [ "$DICT_PROFILE" = "core" ]; then
  for d in "$WORK/shared" "$WORK/src/ice"; do
    python3 - "$d/rime_ice.dict.yaml" <<'PY'
import re, sys
path = sys.argv[1]
text = open(path, encoding="utf-8-sig").read()
lines = text.splitlines(keepends=True)
kept = [ln for ln in lines
        if not re.match(r"\s*-\s*cn_dicts/(ext|tencent)\b", ln)]
removed = len(lines) - len(kept)
assert removed == 2, f"{path}: expected to drop ext+tencent imports, dropped {removed}"
open(path, "w", encoding="utf-8").write("".join(kept))
print(f"core profile: dropped ext/tencent imports from {path}")
PY
    rm -f "$d/cn_dicts/ext.dict.yaml" "$d/cn_dicts/tencent.dict.yaml"
  done
fi

# Brick cut (3.2.26, --dict-profile none): every dictionary source
# leaves both trees. What stays is the non-dictionary scaffolding the
# downloaded dict pack needs around its build/ artifacts: schema and
# config YAML, lua translators, opencc tables, symbol tables. The
# English wordlist resource is removed from the app bundle separately
# (Packages/HamsterKeyboardKit english_words.txt).
if [ "$DICT_PROFILE" = "none" ]; then
  for d in "$WORK/shared" "$WORK/src/ice"; do
    rm -rf "$d/cn_dicts" "$d/en_dicts"
    rm -f "$d/rime_ice.dict.yaml" "$d/melt_eng.dict.yaml" \
      "$d/radical_pinyin.dict.yaml" "$d/custom_phrase.txt" \
      "$d/custom_phrase_t9.txt"
  done
  echo "none profile: stripped all dictionary sources from both trees"
fi

# Optional binary deployment. This is deliberately an explicit input because
# vtable/module registration and generated table formats must match librime.
MODE="source-only"
if [ -n "$DEPLOYER" ]; then
  MODE="deployed-by-supplied-1.17-deployer"
  "$DEPLOYER" --build "$WORK/user" "$WORK/shared" "$WORK/shared/build"
  # The whole point of deployer mode: prebuilt binaries the keyboard can
  # load at runtime without compiling anything on device (extension
  # memory limits make on-device deployment crash; see v3.2.9 notes).
  # Fail loudly if the deployer did not produce the core artifacts.
  # librime 1.17 compiled configs are flattened YAML under build/, named
  # like their sources (default.yaml, <schema>.schema.yaml); only the
  # dictionary tables are binary (.table.bin/.prism.bin).
  for f in default.yaml rime_ice.schema.yaml t9.schema.yaml \
           rime_ice.table.bin rime_ice.prism.bin; do
    [ -s "$WORK/shared/build/$f" ] || die "deployer did not produce build/$f"
  done
  # English layout policy (3.2.18): the letter prism melt_eng must be
  # built for rime_ice and must NOT carry the nine-grid digit
  # transliteration; the digit prism melt_eng_t9 must NOT be built at
  # all, and the compiled t9 schema must NOT activate the melt_eng
  # translator (9-key is Chinese-only now).
  [ -s "$WORK/shared/build/melt_eng.prism.bin" ] || die "deployer did not produce build/melt_eng.prism.bin"
  if grep -Fq 'xlit/abcdefghijklmnopqrstuvwxyz/22233344455566677778889999/' "$WORK/shared/build/melt_eng.schema.yaml"; then
    die "build/melt_eng.schema.yaml unexpectedly contains the nine-grid xlit rule (letter prism polluted)"
  fi
  for f in melt_eng_t9.prism.bin melt_eng_t9.table.bin melt_eng_t9.schema.yaml; do
    [ ! -e "$WORK/shared/build/$f" ] || die "build/$f unexpectedly exists (3.2.18 removed melt_eng_t9)"
  done
  if grep -Eq '^[[:space:]]*- table_translator@melt_eng' "$WORK/shared/build/t9.schema.yaml"; then
    die "compiled t9.schema.yaml activates the melt_eng translator (3.2.18: 9-key is Chinese-only)"
  fi
  echo "verified: melt_eng letter prism built clean; no melt_eng_t9; t9 has no English translator"
fi
# Next-word corpus table (3.2.21, full profile only): bigram statistics
# counted offline from conversational corpora (xiaohuangji + subtitle
# chats, segmented with the rime-ice dictionary itself). It ships inside
# build/ so the dict-pack installer — which only carries build/ — takes
# it to the device, where the keyboard predictor reads it from the Rime
# build directory. The bundled core profile intentionally has no table:
# the predictor falls back to its baked-in seed table until a full pack
# has been downloaded.
if [ "$DICT_PROFILE" = "full" ] && [ -n "$DEPLOYER" ]; then
  cp "$ROOT/ci_scripts/assets/nextword.tsv" "$WORK/shared/build/nextword.tsv" \
    || die "nextword.tsv asset copy failed"
  [ -s "$WORK/shared/build/nextword.tsv" ] || die "nextword.tsv missing in build/"
  # 3.2.41: Pi 版中文预测词库（新版），运行时优先读它；旧表同包保留作备用。
  cp "$ROOT/ci_scripts/assets/nextword_pi.tsv" "$WORK/shared/build/nextword_pi.tsv" \
    || die "nextword_pi.tsv asset copy failed"
  [ -s "$WORK/shared/build/nextword_pi.tsv" ] || die "nextword_pi.tsv missing in build/"
  echo "nextword corpus tables copied into build/ (full profile: pi + legacy)"
  # English completion wordlist (3.2.30): brick build ships zero bundled
  # lexicon; the external dict pack carries build/english_words.txt (same
  # channel as nextword.tsv). Generated from the already-extracted pinned
  # rime-ice tree so no extra download is needed. Old packs without this
  # file remain valid (English suggestions stay empty).
  python3 "$ROOT/ci_scripts/build-english-wordlist.py" \
    "$WORK/shared/build/english_words.txt" --source-dir "$WORK/src/ice" \
    || die "english wordlist generation failed"
  [ -s "$WORK/shared/build/english_words.txt" ] || die "english_words.txt missing in build/"
  echo "english completion wordlist generated into build/ (full profile)"
  # English next-word bigram table (3.2.35): same external-pack channel.
  # The asset is generated offline by build-english-bigrams.py from pinned
  # public-domain Project Gutenberg texts; old packs without this file keep
  # working with empty next-word predictions and unaffected completions.
  cp "$ROOT/ci_scripts/assets/english_bigrams.tsv" \
    "$WORK/shared/build/english_bigrams.tsv" \
    || die "english_bigrams.tsv asset copy failed"
  [ -s "$WORK/shared/build/english_bigrams.tsv" ] \
    || die "english_bigrams.tsv missing in build/"
  echo "english next-word bigram table copied into build/ (full profile)"
fi
# Core profile, part 2 (after deployment): the compiled core table is
# already in shared/build, so the base dictionary SOURCE (16.6 MB of
# text) no longer ships in SharedSupport.zip — on device the table is
# always consumed from prebuilt build/ products (bundled or a downloaded
# dict pack), never recompiled from sources; the user tree has omitted
# this source since the v1 slim-down for the same reason. The small
# 8105/others sources stay. In source-only mode there is no compiled
# table to fall back to, so the base source must stay — only drop it
# when a deployer actually produced the table.
if [ "$DICT_PROFILE" = "core" ] && [ -n "$DEPLOYER" ]; then
  rm -f "$WORK/shared/cn_dicts/base.dict.yaml"
  echo "core profile: dropped base.dict.yaml source from shared tree (table already compiled)"
fi

if [ -n "$THIRD_PARTY_NOTICES" ]; then
  mkdir -p "$WORK/shared/Licenses"
  cp -a "$THIRD_PARTY_NOTICES" "$WORK/shared/Licenses/third-party-notices.zip"
fi

cat > "$WORK/shared/Licenses/BUILD-METADATA.txt" <<META
schema-source-mode=${MODE}
dict-profile=${DICT_PROFILE}
rime-ice-repository=https://github.com/${ICE_REPO}
rime-ice-commit=${ICE_REF}
rime-ice-source-sha256=${ICE_SHA256}
rime-prelude-repository=https://github.com/${PRELUDE_REPO}
rime-prelude-commit=${PRELUDE_REF}
rime-prelude-source-sha256=${PRELUDE_SHA256}
META
# The bundled core dictionary's version baseline. Must match
# DictUpdateStore.bundledDictVersion in HamsterKit and stay below every
# published dict pack version, or slim installs would never be offered
# the full dictionary.
if [ "$DICT_PROFILE" = "core" ]; then
  echo "dict-builtin-version=20261207.0" >> "$WORK/shared/Licenses/BUILD-METADATA.txt"
fi
if [ "$DICT_PROFILE" = "none" ]; then
  echo "dict-builtin-version=0" >> "$WORK/shared/Licenses/BUILD-METADATA.txt"
fi

mkdir -p "$OUT"
rm -f "$OUT/SharedSupport.zip" "$OUT/rime-ice.zip"
# SharedSupport.zip is what the app expands into its sandbox shared directory.
(cd "$WORK/shared" && zip -qr -X "$OUT/SharedSupport.zip" .)
# Keep the complete fixed rime-ice source/config payload as the user-data zip.
(cd "$WORK/src/ice" && zip -qr -X "$OUT/rime-ice.zip" .)

python3 - "$OUT/SharedSupport.zip" "$OUT/rime-ice.zip" "$MODE" "$DICT_PROFILE" <<'PY'
import re, sys, zipfile
shared, ice, mode, profile = sys.argv[1:]
for path in (shared, ice):
    with zipfile.ZipFile(path) as z:
        bad = z.testzip()
        if bad: raise SystemExit(f'corrupt ZIP member: {bad}')
with zipfile.ZipFile(shared) as z:
    names = set(z.namelist())
    required = {'default.yaml', 'hamster.yaml', 'rime_ice.schema.yaml', 't9.schema.yaml'}
    if profile != 'none':
        required.add('rime_ice.dict.yaml')
    missing = sorted(required - names)
    if missing: raise SystemExit('SharedSupport missing: ' + ', '.join(missing))
    if 'melt_eng.custom.yaml' in names: raise SystemExit('SharedSupport must not contain melt_eng.custom.yaml (digit-projects the shared letter prism)')
    # 3.2.18: the melt_eng_t9 derivation is gone with t9 English.
    for gone in ('melt_eng_t9.schema.yaml', 'melt_eng_t9.dict.yaml', 'melt_eng_t9.custom.yaml'):
        if gone in names: raise SystemExit(f'SharedSupport must not contain {gone} (3.2.18: 9-key is Chinese-only)')
    if not any(n.startswith('Licenses/') for n in names): raise SystemExit('license payload missing')
    has_bin = any(n.endswith(('.bin', '.prism.bin', '.table.bin')) for n in names)
    if mode == 'source-only' and has_bin: raise SystemExit('source-only archive unexpectedly contains generated binaries')
    if mode != 'source-only' and not has_bin: raise SystemExit('deployed archive is missing generated binaries')
    # Dictionary profile invariants (3.2.17): core ships no big dict
    # sources and its rime_ice.dict.yaml must not import them; full
    # keeps every dictionary source.
    if profile == 'none':
        # Brick invariants: no dictionary source, no prebuilt table,
        # in either zip (checked again for the user zip below).
        bad = [n for n in names if n.endswith('.dict.yaml') or n.endswith('.bin')
               or n.startswith(('cn_dicts/', 'en_dicts/'))]
        if bad: raise SystemExit(f'none profile ships dictionary data: {sorted(bad)}')
    dict_yaml = z.read('rime_ice.dict.yaml').decode('utf-8') if 'rime_ice.dict.yaml' in names else ''
    imports = set(re.findall(r'^\s*-\s*(cn_dicts/\w+)', dict_yaml, re.M))
    if profile == 'core':
        for gone in ('cn_dicts/base.dict.yaml', 'cn_dicts/ext.dict.yaml', 'cn_dicts/tencent.dict.yaml'):
            if mode != 'source-only' and gone in names:
                raise SystemExit(f'core profile unexpectedly ships dict source {gone}')
        if imports & {'cn_dicts/ext', 'cn_dicts/tencent'}:
            raise SystemExit(f'core profile still imports ext/tencent: {sorted(imports)}')
        if not {'cn_dicts/8105', 'cn_dicts/base', 'cn_dicts/others'} <= imports:
            raise SystemExit(f'core profile lost core imports: {sorted(imports)}')
    elif profile == 'full':
        for kept in ('cn_dicts/base.dict.yaml', 'cn_dicts/ext.dict.yaml', 'cn_dicts/tencent.dict.yaml'):
            if kept not in names:
                raise SystemExit(f'full profile missing dict source {kept}')
        if mode != 'source-only' and 'build/english_words.txt' not in names:
            raise SystemExit('full profile missing build/english_words.txt (English completion wordlist)')
        if mode != 'source-only' and 'build/english_bigrams.tsv' not in names:
            raise SystemExit('full profile missing build/english_bigrams.tsv (English next-word bigrams)')
if profile == 'none':
    with zipfile.ZipFile(ice) as z:
        bad = [n for n in z.namelist() if n.endswith('.dict.yaml') or n.endswith('.bin')
               or n.startswith(('cn_dicts/', 'en_dicts/'))]
        if bad: raise SystemExit(f'none profile user zip ships dictionary data: {sorted(bad)}')
print(f'validated {mode} (dict profile: {profile}): {shared} and {ice}')
PY
printf '%s\n' "Wrote $OUT/SharedSupport.zip" "Wrote $OUT/rime-ice.zip" "Mode: $MODE"
[ "$KEEP_WORK" -eq 0 ] || printf '%s\n' "Work tree retained at $WORK"
