#!/bin/bash
# 主 App 设置页（仿豆包，3.2.5）模拟器截图：仅模拟器、仅 CI 手动触发；不改工程、不签名发布。
# Debug 构建认识启动参数 -HamsterDebugPage <页面>（SettingsSubView.rawValue，或 homeBottom），
# 直达对应页面并跳过更新检查。深色、浅色各截一张。
set -uo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
out="$root/.ci/shots"
mkdir -p "$out"
log() { echo "[main-app-shots] $*"; }

keyboard_bundle_id="dev.fuxiao.app.Hamster.HamsterKeyboard"
app_bundle_id="dev.fuxiao.app.Hamster"

xcrun simctl list devices available --json > "$out/devices.json"
udid="$(python3 - "$out/devices.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))["devices"]
cands = []
for runtime, devs in d.items():
    if "iOS" not in runtime:
        continue
    for dev in devs:
        if dev.get("isAvailable"):
            cands.append((runtime, dev["name"], dev["udid"]))
def pick(pred):
    m = [c for c in cands if pred(c[1])]
    m.sort(key=lambda c: c[0], reverse=True)
    return m[0] if m else None
c = pick(lambda n: n == "iPhone 16 Pro Max") or pick(lambda n: "Pro Max" in n) or pick(lambda n: n.startswith("iPhone"))
print(c[2] if c else "")
sys.stderr.write("picked: %s\n" % (c,))
PY
)"
[ -n "$udid" ] || { log "no simulator found"; exit 0; }
log "simulator udid $udid"

dd="$root/.ci/SimDerivedData"
log "building Hamster (Debug) for simulator..."
xcodebuild build \
  -project "$root/Hamster.xcodeproj" -scheme Hamster -configuration Debug \
  -destination "platform=iOS Simulator,id=$udid" \
  -derivedDataPath "$dd" -clonedSourcePackagesDirPath "$root/.ci/SourcePackages" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO > "$out/xcodebuild-sim.log" 2>&1
status=$?
grep -E "error:|BUILD (SUCCEEDED|FAILED)" "$out/xcodebuild-sim.log" | tail -n 60 | tee "$out/build-errors.txt"
if [ $status -ne 0 ]; then log "simulator build failed ($status)"; exit 1; fi
app="$dd/Build/Products/Debug-iphonesimulator/Hamster.app"
[ -d "$app" ] || { log "Hamster.app not found"; exit 1; }

find "$app" \( -name "*.framework" -o -name "*.dylib" \) -print0 | while IFS= read -r -d '' f; do
  codesign --force --sign - --timestamp=none "$f" >> "$out/codesign.log" 2>&1
done
for ext in "$app"/PlugIns/*.appex; do
  [ -d "$ext" ] || continue
  name="$(basename "$ext" .appex)"
  ent="$root/$name/$name.entitlements"
  if [ -f "$ent" ]; then
    codesign --force --sign - --timestamp=none --entitlements "$ent" "$ext" >> "$out/codesign.log" 2>&1
  else
    codesign --force --sign - --timestamp=none "$ext" >> "$out/codesign.log" 2>&1
  fi
done
codesign --force --sign - --timestamp=none --entitlements "$root/Hamster/HamsterDebug.entitlements" "$app" >> "$out/codesign.log" 2>&1 \
  || codesign --force --sign - --timestamp=none "$app" >> "$out/codesign.log" 2>&1

defaults write com.apple.iphonesimulator ConnectHardwareKeyboard -bool false || true
xcrun simctl boot "$udid" || true
xcrun simctl bootstatus "$udid" -b || true
# 把本键盘加进键盘列表，首页不显示「键盘未启用」提示卡（与豆包截图同口径）
xcrun simctl spawn "$udid" defaults write -g AppleKeyboards -array "$keyboard_bundle_id" "zh_Hans-Pinyin@sw=Pinyin10-Simplified;hw=Automatic" "en_US@sw=QWERTY;hw=Automatic" || true
xcrun simctl spawn "$udid" defaults write -g AppleKeyboardsExpanded -int 1 || true
xcrun simctl spawn "$udid" defaults write com.apple.Preferences KeyboardsCurrentAndNext -array "$keyboard_bundle_id" || true
xcrun simctl install "$udid" "$app" || { log "install Hamster failed"; exit 1; }
xcrun simctl shutdown "$udid" || true
xcrun simctl boot "$udid" || true
xcrun simctl bootstatus "$udid" -b || true
xcrun simctl status_bar "$udid" override --time "18:24" --batteryState charged --batteryLevel 100 --wifiBars 3 --cellularBars 4 || true

# 首次启动：等部署完（组目录出现 Rime/build/*.bin），最多 300 秒
xcrun simctl launch "$udid" "$app_bundle_id" -HamsterDebugPage none || true
sleep 15
group_dir="$(xcrun simctl get_app_container "$udid" "$app_bundle_id" group.dev.fuxiao.app.Hamster 2>/dev/null || true)"
for i in $(seq 1 57); do
  if [ -n "$group_dir" ] && find "$group_dir" -path "*build/*.bin" 2>/dev/null | grep -q .; then log "rime build found after $((15 + i * 5))s"; break; fi
  sleep 5
done
sleep 4
xcrun simctl io "$udid" screenshot --type=png "$out/00-first-launch.png" || true
xcrun simctl terminate "$udid" "$app_bundle_id" || true

shot() {
  # shot 文件名 外观 页面
  local name="$1" appearance="$2" page="$3"
  if [ -n "${SHOTS_ONLY:-}" ] && ! [[ "$name" =~ $SHOTS_ONLY ]]; then return 0; fi
  xcrun simctl ui "$udid" appearance "$appearance" || true
  sleep 1
  xcrun simctl launch --terminate-running-process "$udid" "$app_bundle_id" -HamsterDebugPage "$page" || true
  sleep 5
  xcrun simctl io "$udid" screenshot --type=png "$out/$name" || true
}

for appearance in dark light; do
  shot "$appearance-01-home.png"            "$appearance" none
  shot "$appearance-02-home-bottom.png"     "$appearance" homeBottom
  shot "$appearance-03-keyboardType.png"    "$appearance" keyboardType
  shot "$appearance-04-feedback.png"        "$appearance" feedback
  shot "$appearance-05-quickFormat.png"     "$appearance" quickFormat
  shot "$appearance-06-dictionary.png"      "$appearance" dictionary
  shot "$appearance-07-privacyMode.png"     "$appearance" privacyMode
  shot "$appearance-08-layoutDisplay.png"   "$appearance" layoutDisplay
  shot "$appearance-09-fuzzyPinyin.png"     "$appearance" fuzzyPinyin
  shot "$appearance-10-systemPermission.png" "$appearance" systemPermission
done
xcrun simctl ui "$udid" appearance light || true
xcrun simctl spawn "$udid" log show --last 5m --style compact --predicate 'subsystem CONTAINS "Hamster"' > "$out/app-log.txt" 2>&1 || true
ls -la "$out"
exit 0
