#!/usr/bin/env bash
# 语法模型评测（只在 Codemagic 手动工作流 gram-bench 里跑，不进 App）。
# 前置：prepare-rime-framework.sh 与 build-schema-fixed.sh 已跑过。
# 产物：.ci/bench/*.json、summary.txt、grams.txt（模型大小/sha256）。
set -uo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd -P)"
out="$root/.ci/bench"; mkdir -p "$out"
work="$(mktemp -d)"; shared="$work/shared"; user="$work/user"; grams="$work/grams"
mkdir -p "$shared" "$user" "$grams"
log() { echo "[gram-bench] $*" | tee -a "$out/summary.txt"; }

xc="$root/Frameworks/librime-static.xcframework/macos-arm64_x86_64"
[ -f "$xc/librime.a" ] || { log "macOS librime.a missing"; exit 1; }
clang++ -std=c++17 -O2 -I"$xc/Headers" "$root/ci_scripts/gram-bench/rime_gram_bench.cc" "$xc/librime.a" \
  -lc++ -lz -liconv -framework CoreFoundation -framework Foundation -o "$work/bench" > "$out/compile.log" 2>&1 \
  || { log "compile failed"; tail -n 40 "$out/compile.log"; exit 1; }
log "bench compiled"

unzip -q "$root/Resources/SharedSupport/SharedSupport.zip" -d "$shared"
cat > "$user/default.custom.yaml" <<'YAML'
patch:
  schema_list:
    - schema: rime_ice
YAML

# 候选模型（URL、文件名）。大小与 sha256 记到 grams.txt。
fetch() {
  local name="$1" url="$2"
  curl --fail --location --silent --show-error --retry 3 "$url" -o "$grams/$name.gram" || { log "download failed $name"; return 1; }
  local size sha; size=$(stat -f %z "$grams/$name.gram"); sha=$(shasum -a 256 "$grams/$name.gram" | awk '{print $1}')
  echo "$name $size $sha $url" | tee -a "$out/grams.txt"
  ln -sf "$grams/$name.gram" "$user/$name.gram"
}
L=https://github.com/lotem/rime-octagram-data/releases/download/20260712
fetch wanxiang-lts-zh-hans https://github.com/amzxyz/rime-wanxiang-data/releases/download/LTS/wanxiang-lts-zh-hans.gram
fetch zh-hans-t-essay-bgw "$L/zh-hans-t-essay-bgw.gram"
fetch zh-hans-t-essay-bgw-compact "$L/zh-hans-t-essay-bgw-compact.gram"
fetch zh-hans-t-essay-bgc "$L/zh-hans-t-essay-bgc.gram"
fetch zh-hans-t-essay-bgc-compact "$L/zh-hans-t-essay-bgc-compact.gram"

variant() {
  # variant 标签 补丁内容（空 = 不加语法模型）
  local label="$1" patch="$2"
  if [ -n "$patch" ]; then printf 'patch:\n%s\n' "$patch" > "$user/rime_ice.custom.yaml"; else rm -f "$user/rime_ice.custom.yaml"; fi
  "$work/bench" "$shared" "$user" "$root/ci_scripts/gram-bench/corpus.tsv" "$out/$label-deploy.json" "$label-deploy" > "$out/$label-deploy.log" 2>&1 \
    || { log "$label deploy run failed"; tail -n 20 "$out/$label-deploy.log" | tee -a "$out/summary.txt"; return 0; }
  BENCH_NO_DEPLOY=1 "$work/bench" "$shared" "$user" "$root/ci_scripts/gram-bench/corpus.tsv" "$out/$label.json" "$label" > "$out/$label.log" 2>&1
  grep -E "exact" "$out/$label.log" | tee -a "$out/summary.txt"
  grep -iE "gram|error" "$out/$label.log" "$out/$label-deploy.log" | head -n 8 >> "$out/summary.txt"
}

WX='  grammar:
    language: wanxiang-lts-zh-hans
    collocation_max_length: 6
    collocation_min_length: 3
    collocation_penalty: -14
    non_collocation_penalty: -6
    weak_collocation_penalty: -100
    rear_penalty: -20
  translator/contextual_suggestions: false
  translator/max_homophones: 8'
variant off ""
variant wanxiang "$WX"
variant wanxiang-min2 "${WX/collocation_min_length: 3/collocation_min_length: 2}"
for g in zh-hans-t-essay-bgw zh-hans-t-essay-bgw-compact; do
  variant "$g" "  grammar:
    language: $g
  translator/contextual_suggestions: false
  translator/max_homophones: 7
  translator/max_homographs: 7"
done
for g in zh-hans-t-essay-bgc zh-hans-t-essay-bgc-compact; do
  variant "$g" "  grammar:
    language: $g
    collocation_max_length: 2
    collocation_min_length: 2
  translator/contextual_suggestions: false
  translator/max_homophones: 7
  translator/max_homographs: 7"
done
variant off-again ""
ls -la "$out"
exit 0
