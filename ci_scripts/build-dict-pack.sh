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

mkdir -p "$OUT_DIR"
PACK_PATH="$OUT_DIR/$PACK_NAME"
rm -f "$PACK_PATH"
(cd "$PREBUILT_DIR" && zip -qr "$PACK_PATH" build)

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
