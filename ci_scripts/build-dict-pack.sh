#!/usr/bin/env bash
# build-dict-pack.sh — 由预部署产物目录生成词库更新包 + 清单（3.2.15）。
#
# 用法: build-dict-pack.sh PREBUILT_DIR VERSION OUT_DIR [PACK_NAME]
#   PREBUILT_DIR  含 build/ 子目录的预部署产物目录（与 SharedSupport 同源）
#   VERSION       词库版本号，如 20261207.1（点分数字，App 内按段比大小）
#   OUT_DIR       输出目录（生成 pack zip 与 manifest.json）
#   PACK_NAME     包文件名，默认 dict-pack-<VERSION>.zip
#
# 包布局：zip 根下只有 build/ 一层，内含可直接部署的 build 产物集
# （与部署链消费的 SharedSupport/build 对齐）。清单格式见 FIX-REPORT v7。
# 本脚本只在本地/CI 造包，不上传任何服务器；托管地址由使用者自理，
# 且不得写进代码或仓库。
#
# 九键英文摘除（2026-12-07 皇上令固化进流水线）：无论输入的预部署树
# 是否带着 melt_eng_t9（上游雾凇自带、每次拉新版都会回来），出包前
# 一律在 staging 副本上摘除——删 melt_eng_t9 四个产物文件、摘
# t9.schema.yaml 里指着它的三处（translators 启用行、melt_eng: 配置
# 段、schema dependencies 一行）；字母版 melt_eng（26 键中文英文联想
# 用）原样保留。摘完有硬断言把关：包内任何文件不得再出现
# melt_eng_t9 字样、t9 不得启用英文 translator，不过关直接失败不出包。
# 缘起：20261207.4 曾靠手工手术摘除（对着实发包逐处改），皇上令把
# 这个动作做进流水线，往后拉新雾凇自动摘，不再手工。
set -euo pipefail

PREBUILT_DIR="${1:?usage: build-dict-pack.sh PREBUILT_DIR VERSION OUT_DIR [PACK_NAME]}"
VERSION="${2:?missing VERSION}"
OUT_DIR="${3:?missing OUT_DIR}"
PACK_NAME="${4:-dict-pack-${VERSION}.zip}"
BUILD_DIR="$PREBUILT_DIR/build"

[ -d "$BUILD_DIR" ] || { echo "error: $BUILD_DIR not found" >&2; exit 1; }
for f in default.yaml rime_ice.schema.yaml t9.schema.yaml rime_ice.table.bin rime_ice.prism.bin; do
  [ -s "$BUILD_DIR/$f" ] || { echo "error: core artifact missing: $BUILD_DIR/$f" >&2; exit 1; }
done

# --- 九键英文摘除：staging 副本上操作，不动输入树 ---
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
mkdir -p "$STAGE/root"
cp -R "$BUILD_DIR" "$STAGE/root/build"
STAGE_BUILD="$STAGE/root/build"

python3 - "$STAGE_BUILD" <<'PYEOF'
import os, re, sys
build = sys.argv[1]

# 1) 删 melt_eng_t9 的产物文件（有则删，无则跳过——新树可能本就没有）
for name in ("melt_eng_t9.prism.bin", "melt_eng_t9.table.bin",
             "melt_eng_t9.reverse.bin", "melt_eng_t9.schema.yaml"):
    p = os.path.join(build, name)
    if os.path.exists(p):
        os.remove(p)
        print(f"stripped: build/{name}")

# 2) 摘 t9.schema.yaml 里指着 melt_eng_t9 的三处
t9_path = os.path.join(build, "t9.schema.yaml")
with open(t9_path, encoding="utf-8") as fh:
    lines = fh.read().splitlines(keepends=True)

out = []
i = 0
removed = []
while i < len(lines):
    line = lines[i]
    stripped = line.strip()
    # 2a) melt_eng: 配置段（顶层键起、到下一个顶层键止）整段摘除
    if line.rstrip("\n") == "melt_eng:":
        removed.append("melt_eng: section")
        i += 1
        while i < len(lines) and (lines[i].startswith((" ", "\t")) or lines[i].strip() == ""):
            i += 1
        continue
    # 2b) translators 里的启用行（带引号与不带引号两种形态；注释行不动）
    if stripped in ('- "table_translator@melt_eng"', "- table_translator@melt_eng"):
        removed.append("table_translator@melt_eng entry")
        i += 1
        continue
    # 2c) schema dependencies 里的一行
    if stripped == "- melt_eng_t9":
        removed.append("dependencies: - melt_eng_t9")
        i += 1
        continue
    out.append(line)
    i += 1

with open(t9_path, "w", encoding="utf-8") as fh:
    fh.writelines(out)
for r in removed:
    print(f"stripped from t9.schema.yaml: {r}")
PYEOF

# 3) 硬断言：摘不干净就不出包
if grep -rq "melt_eng_t9" "$STAGE_BUILD"; then
  echo "error: melt_eng_t9 still present in pack staging after strip" >&2
  grep -rl "melt_eng_t9" "$STAGE_BUILD" >&2 || true
  exit 1
fi
if grep -Eq '^[[:space:]]*- "?table_translator@melt_eng' "$STAGE_BUILD/t9.schema.yaml"; then
  echo "error: t9.schema.yaml still activates the melt_eng translator" >&2
  exit 1
fi
# 26 键的字母版英文联想必须原样保留
for f in melt_eng.prism.bin melt_eng.table.bin melt_eng.schema.yaml; do
  [ -s "$STAGE_BUILD/$f" ] || { echo "error: letter melt_eng artifact missing after strip: $f" >&2; exit 1; }
done
grep -Fq "dictionary: melt_eng" "$STAGE_BUILD/rime_ice.schema.yaml" \
  || { echo "error: rime_ice.schema.yaml lost its melt_eng dictionary reference" >&2; exit 1; }
echo "verified: pack has no melt_eng_t9 / no t9 English translator; letter melt_eng intact"

mkdir -p "$OUT_DIR"
PACK_PATH="$OUT_DIR/$PACK_NAME"
rm -f "$PACK_PATH"
(cd "$STAGE/root" && zip -qr "$PACK_PATH" build)

python3 - "$PACK_PATH" "$OUT_DIR/manifest.json" "$VERSION" "$PACK_NAME" <<'PYEOF'
import hashlib, json, os, sys
pack_path, manifest_path, version, pack_name = sys.argv[1:5]
h = hashlib.sha256()
with open(pack_path, "rb") as fh:
    for chunk in iter(lambda: fh.read(1 << 20), b""):
        h.update(chunk)
manifest = {
    "format": 1,
    "version": version,
    "pack": {
        "url": pack_name,
        "sha256": h.hexdigest(),
        "size": os.path.getsize(pack_path),
    },
}
with open(manifest_path, "w", encoding="utf-8") as fh:
    json.dump(manifest, fh, ensure_ascii=False, indent=2)
    fh.write("\n")
print(f"pack: {pack_path} ({manifest['pack']['size']} bytes)")
print(f"sha256: {manifest['pack']['sha256']}")
print(f"manifest: {manifest_path}")
PYEOF
