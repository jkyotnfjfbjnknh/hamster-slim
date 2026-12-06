#!/usr/bin/env bash
# 把万象 LTS 简体语法模型（wanxiang-lts-zh-hans.gram，作者 amzxyz，CC BY 4.0）
# 放进已归档的 HamsterKeyboard.appex。只在 CI 构建时下载一次并校验 sha256；
# App/键盘运行时不联网，模型只读、由 librime-octagram mmap 加载。
# 用法：bundle-grammar-model.sh PATH/Hamster.app
set -euo pipefail
app="${1:?usage: bundle-grammar-model.sh PATH/Hamster.app}"
root="$(cd "$(dirname "$0")/.." && pwd -P)"
appex="$app/PlugIns/HamsterKeyboard.appex"
[ -d "$appex" ] || { echo "keyboard extension not found: $appex" >&2; exit 1; }
name=wanxiang-lts-zh-hans.gram
url="https://github.com/amzxyz/rime-wanxiang-data/releases/download/LTS/$name"
expected_sha=f01ab9c6343840d5e0a65f1397e1150e6d82a4c4521070a5264dfd7d59fe6aa7
expected_size=382250028
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
# 上游 LTS 资产会被原地替换（2026-12-05 21:01 CST 换过一次，sha 变了）。校验不过就改用本仓库 model-mirror 分支里
# 同一份文件的原样分片（固定到提交 ed36071，CC BY 4.0），拼接后用同一 sha256 校验；两处都不对才失败。
mirror_commit=ed360716d10afc3f57de969576e5e0b3cd18632c
mirror_base="https://raw.githubusercontent.com/z1859741z-stack/Hamster/$mirror_commit/$name.part"
verify() {
  size=$(wc -c < "$tmp/$name" | tr -d " ")
  sha=$(shasum -a 256 "$tmp/$name" | awk '{print $1}')
  [ "$size" = "$expected_size" ] && [ "$sha" = "$expected_sha" ]
}
if curl --fail --location --silent --show-error --retry 3 --connect-timeout 30 "$url" -o "$tmp/$name" && verify; then
  echo "grammar model: upstream LTS asset matches pin"
else
  echo "grammar model: upstream asset missing or changed (size ${size:-?} sha ${sha:-?}); using pinned mirror $mirror_commit" >&2
  : > "$tmp/$name"
  for i in 0 1 2 3; do
    curl --fail --location --silent --show-error --retry 3 --connect-timeout 30 "$mirror_base$i" >> "$tmp/$name"
  done
  verify || { echo "grammar model mismatch: size $size sha $sha" >&2; exit 1; }
  echo "grammar model: mirror matches pin"
fi
install -m 0644 "$tmp/$name" "$appex/$name"
notice='Hamster (仓输入法) bundles, unmodified, the Rime grammar model
"wanxiang-lts-zh-hans.gram" (Rime 万象语法模型 LTS, 简体中文)
by amzxyz — https://github.com/amzxyz/rime-wanxiang-data
Release: https://github.com/amzxyz/rime-wanxiang-data/releases/tag/LTS
sha256: f01ab9c6343840d5e0a65f1397e1150e6d82a4c4521070a5264dfd7d59fe6aa7
License: Creative Commons Attribution 4.0 International (CC BY 4.0)
https://creativecommons.org/licenses/by/4.0/
No changes were made to the model file. It is used read-only and offline.'
printf '%s\n' "$notice" > "$appex/wanxiang-lts-zh-hans.NOTICE.txt"
mkdir -p "$root/Frameworks/CI-licenses"
printf '%s\n' "$notice" > "$root/Frameworks/CI-licenses/wanxiang-lts-zh-hans.NOTICE.txt"
echo "Bundled $name ($size bytes, sha256 $sha) into $(basename "$appex")"
# librime-octagram 是否链进了键盘可执行文件（仅提示，不阻断）
exe="$appex/$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$appex/Info.plist" 2>/dev/null || echo HamsterKeyboard)"
if [ -f "$exe" ]; then
  echo "octagram strings in keyboard binary: $(strings -a "$exe" | grep -ci octagram || true)"
fi
