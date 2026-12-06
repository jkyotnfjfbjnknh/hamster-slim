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
# 词「仓鼠标记词 cang shu biao ji ci」→ 删掉 build 里的 rime_ice 词库
# 表（不清掉部署器会按预部署逻辑跳过词库编译、表还是旧的）→ 用真
# 部署器重编 build → 调 build-dict-pack.sh 打包。标记词是否真进了
# 新表由链测的行为断言把关（更新前打不出、更新后打出），不在此做
# 字节断言——rime 的 .table.bin 不存明文字串，字节搜索恒不命中。
set -euo pipefail

SHARED_DIR="${1:?usage: build-dict-update-fixture.sh SHARED_DIR DEPLOYER OUT_DIR [VERSION]}"
DEPLOYER="${2:?missing DEPLOYER}"
OUT_DIR="${3:?missing OUT_DIR}"
VERSION="${4:-20261207.900}"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

mkdir -p "$WORK/shared" "$WORK/stage" "$OUT_DIR"
unzip -qo "$SHARED_DIR/SharedSupport.zip" -d "$WORK/shared"
[ -f "$WORK/shared/cn_dicts/others.dict.yaml" ] || { echo "error: others.dict.yaml missing in SharedSupport.zip" >&2; exit 1; }
[ -f "$WORK/shared/build/rime_ice.table.bin" ] || { echo "error: rime_ice.table.bin missing in SharedSupport.zip" >&2; exit 1; }

# 3.2.17 起出货包是核心词库：SharedSupport.zip 不再带 base 等大词库
# 源文件（表只从 build/ 消费）。本夹具要全量重编 rime_ice 表，必须
# 先把源词库补回来——从 build-schema-fixed.sh 钉住的同一份 rime-ice
# 源码包（同 ref、同 SHA-256）取 cn_dicts/*.dict.yaml 覆盖进解开的树。
# 补源后树的 import_tables 仍是核心集（8105+base+others），与出货包
# 一致；变化的只有 others 里多出的标记词，正是夹具要验的东西。
if [ ! -f "$WORK/shared/cn_dicts/base.dict.yaml" ]; then
  BUILDER="$SCRIPT_DIR/build-schema-fixed.sh"
  ICE_REF="$(sed -n 's/^ICE_REF="//p' "$BUILDER" | head -1 | tr -d '"')"
  ICE_SHA256="$(sed -n 's/^ICE_SHA256="//p' "$BUILDER" | head -1 | tr -d '"')"
  [ -n "$ICE_REF" ] && [ -n "$ICE_SHA256" ] || { echo "error: cannot read rime-ice pin from $BUILDER" >&2; exit 1; }
  curl --fail --location --silent --show-error --retry 3 --connect-timeout 30 \
    "https://codeload.github.com/iDvel/rime-ice/tar.gz/${ICE_REF}" -o "$WORK/ice.tar.gz"
  actual="$(shasum -a 256 "$WORK/ice.tar.gz" 2>/dev/null | awk '{print $1}')"
  [ -n "$actual" ] || actual="$(sha256sum "$WORK/ice.tar.gz" | awk '{print $1}')"
  [ "$actual" = "$ICE_SHA256" ] || { echo "error: rime-ice source SHA-256 mismatch: $actual" >&2; exit 1; }
  mkdir -p "$WORK/ice-src"
  tar -xzf "$WORK/ice.tar.gz" -C "$WORK/ice-src" --strip-components=1
  cp -a "$WORK/ice-src"/cn_dicts/*.dict.yaml "$WORK/shared/cn_dicts/"
  echo "fixture: backfilled dictionary sources from pinned rime-ice $ICE_REF"
fi

# 追加标记词条（格式与 others.dict.yaml 邻行一致：词条<TAB>空格分隔拼音）
printf '仓鼠标记词\tcang shu biao ji ci\n' >> "$WORK/shared/cn_dicts/others.dict.yaml"

# 删掉既有词库表，逼部署器从源词库全量重编（预部署产物在场时部署器
# 会跳过词库编译——3.2.14 组模式断点的同一机制）
rm -f "$WORK/shared/build/rime_ice.table.bin" "$WORK/shared/build/rime_ice.reverse.bin"

# 真部署器重编（与 build-schema-fixed 同一条命令形）
"$DEPLOYER" --build "$WORK/shared" "$WORK/shared" "$WORK/shared/build"
[ -s "$WORK/shared/build/rime_ice.table.bin" ] || { echo "error: deployer did not regenerate rime_ice.table.bin" >&2; exit 1; }

cp -R "$WORK/shared/build" "$WORK/stage/build"
"$SCRIPT_DIR/build-dict-pack.sh" "$WORK/stage" "$VERSION" "$OUT_DIR" "dict-pack.zip"
echo "fixture ready in $OUT_DIR (version $VERSION)"
