#!/usr/bin/env bash
# build-dict-update-fixture.sh — CI 专用：造「带标记词」的词库更新夹具（3.2.15）。
#
# 用法: build-dict-update-fixture.sh SHARED_DIR DEPLOYER OUT_DIR [VERSION]
#   SHARED_DIR  含 SharedSupport.zip 的目录（构建架构步的产物目录）
#   DEPLOYER    rime_deployer 可执行文件路径
#   OUT_DIR     输出目录（生成 dict-pack.zip 与 manifest.json）
#   VERSION     夹具词库版本，默认 20261207.900
#
# 做法：解开 SharedSupport.zip → 往 others 词库末尾加一条现词库没有的
# 词「仓鼠标记词 cang shu biao ji ci」→ 用真部署器重编 build →
# 字节断言（标记词不在原表中、在新表中）→ 调 build-dict-pack.sh 打包。
# 断言不过即红灯，避免夹具悄悄失效后链测打出假绿。
set -euo pipefail

SHARED_DIR="${1:?usage: build-dict-update-fixture.sh SHARED_DIR DEPLOYER OUT_DIR [VERSION]}"
DEPLOYER="${2:?missing DEPLOYER}"
OUT_DIR="${3:?missing OUT_DIR}"
VERSION="${4:-20261207.900}"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
MARKER=$'仓鼠标记词'

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

mkdir -p "$WORK/shared" "$WORK/stage" "$OUT_DIR"
unzip -qo "$SHARED_DIR/SharedSupport.zip" -d "$WORK/shared"
[ -f "$WORK/shared/cn_dicts/others.dict.yaml" ] || { echo "error: others.dict.yaml missing in SharedSupport.zip" >&2; exit 1; }
[ -f "$WORK/shared/build/rime_ice.table.bin" ] || { echo "error: rime_ice.table.bin missing in SharedSupport.zip" >&2; exit 1; }

# 原表不得含标记词（否则链测的「更新前打不出」断言无意义）
if python3 -c "
import sys
data = open('$WORK/shared/build/rime_ice.table.bin', 'rb').read()
sys.exit(0 if '仓鼠标记词'.encode() in data else 1)
"; then
  echo "error: marker word already in bundled table; fixture meaningless" >&2
  exit 1
fi

# 追加标记词条（格式与 others.dict.yaml 邻行一致：词条<TAB>空格分隔拼音）
printf '仓鼠标记词\tcang shu biao ji ci\n' >> "$WORK/shared/cn_dicts/others.dict.yaml"

# 真部署器重编（与 build-schema-fixed 同一条命令形）
"$DEPLOYER" --build "$WORK/shared" "$WORK/shared" "$WORK/shared/build"

# 新表必须含标记词
python3 -c "
import sys
data = open('$WORK/shared/build/rime_ice.table.bin', 'rb').read()
sys.exit(0 if '仓鼠标记词'.encode() in data else 1)
" || { echo "error: marker word not in rebuilt table" >&2; exit 1; }

cp -R "$WORK/shared/build" "$WORK/stage/build"
"$SCRIPT_DIR/build-dict-pack.sh" "$WORK/stage" "$VERSION" "$OUT_DIR" "dict-pack.zip"
echo "fixture ready in $OUT_DIR (version $VERSION)"
