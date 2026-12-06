#!/bin/bash
# 豆包风格对照截图（仅模拟器、仅 CI 用；不改 Xcode 工程、不改签名设置）。
# 1) 用 Debug 配置为 iOS 模拟器编译 Hamster（命令行关签名，之后用 ad-hoc 签名 + 原 entitlements 文件，只为能在模拟器里跑）
# 2) 编一个独立的非安全输入框宿主（ci_scripts/DoubaoKeyboardHost.swift）
# 3) 在模拟器里把 Hamster 键盘设为键盘列表第一项，重启模拟器，拉起宿主，截浅色/深色两张
# 截图只是给人看的对照，不是 UI 测试断言。任何一步失败都尽量继续，最后把日志和已有截图都留在 .ci/shots。
set -uo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
out="$root/.ci/shots"
mkdir -p "$out"
log() { echo "[doubao-shots] $*"; }

keyboard_bundle_id="dev.fuxiao.app.Hamster.HamsterKeyboard"
app_bundle_id="dev.fuxiao.app.Hamster"
host_bundle_id="dev.hamster.doubao.keyboardhost"

# ---- 选设备：优先 iPhone 16 Pro Max，其次任意 Pro Max，再次任意 iPhone ----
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

# ---- 编译模拟器版 App ----
dd="$root/.ci/SimDerivedData"
log "building Hamster for simulator..."
xcodebuild build \
  -project "$root/Hamster.xcodeproj" -scheme Hamster -configuration Debug \
  -destination "platform=iOS Simulator,id=$udid" \
  -derivedDataPath "$dd" -clonedSourcePackagesDirPath "$root/.ci/SourcePackages" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO > "$out/xcodebuild-sim.log" 2>&1
status=$?
grep -E "error:|BUILD (SUCCEEDED|FAILED)" "$out/xcodebuild-sim.log" | tail -n 40
if [ $status -ne 0 ]; then log "simulator build failed ($status)"; exit 0; fi
app="$dd/Build/Products/Debug-iphonesimulator/Hamster.app"
[ -d "$app" ] || { log "Hamster.app not found"; exit 0; }

# ad-hoc 签名（模拟器在 Apple 芯片上要求有签名）：先内层 framework/dylib，再扩展，最后主 App。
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

# ---- 宿主 ----
work="$(mktemp -d)"
host_app="$work/DoubaoKeyboardHost.app"
mkdir -p "$host_app"
cat > "$host_app/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleDevelopmentRegion</key><string>zh_CN</string>
  <key>CFBundleDisplayName</key><string>Doubao Host</string>
  <key>CFBundleExecutable</key><string>DoubaoKeyboardHost</string>
  <key>CFBundleIdentifier</key><string>dev.hamster.doubao.keyboardhost</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleName</key><string>DoubaoKeyboardHost</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleSupportedPlatforms</key><array><string>iPhoneSimulator</string></array>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSRequiresIPhoneOS</key><true/>
  <key>MinimumOSVersion</key><string>15.0</string>
  <key>UIDeviceFamily</key><array><integer>1</integer></array>
  <key>UISupportedInterfaceOrientations</key><array>
    <string>UIInterfaceOrientationPortrait</string>
    <string>UIInterfaceOrientationLandscapeRight</string>
    <string>UIInterfaceOrientationLandscapeLeft</string>
  </array>
  <key>UILaunchScreen</key><dict/>
  <key>UIApplicationSceneManifest</key><dict>
    <key>UIApplicationSupportsMultipleScenes</key><false/>
    <key>UISceneConfigurations</key><dict>
      <key>UIWindowSceneSessionRoleApplication</key><array><dict>
        <key>UISceneConfigurationName</key><string>Default Configuration</string>
        <key>UISceneDelegateClassName</key><string>DoubaoKeyboardHost.SceneDelegate</string>
      </dict></array>
    </dict>
  </dict>
</dict></plist>
PLIST

# ---- 启动模拟器、装 App ----
defaults write com.apple.iphonesimulator ConnectHardwareKeyboard -bool false || true
xcrun simctl boot "$udid" || true
xcrun simctl bootstatus "$udid" -b || true
arch="$(xcrun simctl spawn "$udid" uname -m 2>/dev/null | tr -d '\r\n')"
case "$arch" in arm64|x86_64) ;; *) arch="$(uname -m)";; esac
log "simulator arch $arch"
sdk="$(xcrun --sdk iphonesimulator --show-sdk-path)"
xcrun --sdk iphonesimulator swiftc -swift-version 5 -parse-as-library \
  -module-name DoubaoKeyboardHost -sdk "$sdk" -target "$arch-apple-ios15.0-simulator" \
  -Xlinker -rpath -Xlinker /usr/lib/swift \
  "$root/ci_scripts/DoubaoKeyboardHost.swift" -o "$host_app/DoubaoKeyboardHost" > "$out/host-build.log" 2>&1 \
  || { log "host build failed"; cat "$out/host-build.log"; exit 0; }
codesign --force --sign - --timestamp=none "$host_app"

xcrun simctl install "$udid" "$app" || { log "install Hamster failed"; exit 0; }
xcrun simctl install "$udid" "$host_app" || { log "install host failed"; exit 0; }

# 主 App 先跑一次，让它把配置和输入方案部署进共享目录（失败也不要紧，键盘外观不依赖 RIME 部署；
# 只有「输入拼音」那几张候选栏截图需要部署好的 RIME）。最多等 300 秒，看到组目录里 Rime/build/*.bin 就继续。
xcrun simctl launch "$udid" "$app_bundle_id" || true
sleep 20
xcrun simctl io "$udid" screenshot --type=png "$out/00-main-app.png" || true
group_dir="$(xcrun simctl get_app_container "$udid" "$app_bundle_id" group.dev.fuxiao.app.Hamster 2>/dev/null || true)"
log "group dir: $group_dir"
for i in $(seq 1 56); do
  if [ -n "$group_dir" ] && find "$group_dir" -path "*build/*.bin" 2>/dev/null | grep -q .; then log "rime build found after $((20 + i * 5))s"; break; fi
  sleep 5
done
[ -n "$group_dir" ] && find "$group_dir" -maxdepth 3 > "$out/group-tree.txt" 2>&1 || true
xcrun simctl io "$udid" screenshot --type=png "$out/00b-main-app-after-deploy.png" || true
xcrun simctl terminate "$udid" "$app_bundle_id" || true

# ---- 启用 Hamster 键盘并设为第一项 ----
xcrun simctl spawn "$udid" defaults write -g AppleKeyboards -array "$keyboard_bundle_id" "zh_Hans-Pinyin@sw=Pinyin10-Simplified;hw=Automatic" "en_US@sw=QWERTY;hw=Automatic" || true
xcrun simctl spawn "$udid" defaults write -g AppleKeyboardsExpanded -int 1 || true
xcrun simctl spawn "$udid" defaults write com.apple.Preferences KeyboardsCurrentAndNext -array "$keyboard_bundle_id" || true
xcrun simctl spawn "$udid" defaults read -g AppleKeyboards > "$out/apple-keyboards.txt" 2>&1 || true
xcrun simctl shutdown "$udid" || true
xcrun simctl boot "$udid" || true
xcrun simctl bootstatus "$udid" -b || true
sleep 5

shot() {
  # shot 文件名 外观 回车类型 [宿主输入框预填文字] [横竖屏]
  local name="$1" appearance="$2" returnKey="$3" text="${4:-}" orientation="${5:-portrait}"
  # DOUBAO_SHOTS_ONLY=正则：只截文件名匹配的几张（手动 API 触发时省时间）
  if [ -n "${DOUBAO_SHOTS_ONLY:-}" ] && ! [[ "$name" =~ $DOUBAO_SHOTS_ONLY ]]; then return 0; fi
  xcrun simctl ui "$udid" appearance "$appearance" || true
  sleep 2
  local extra=()
  [ -n "$text" ] && extra+=(-text "$text")
  [ "$orientation" = "landscape" ] && extra+=(-orientation landscape)
  xcrun simctl launch --terminate-running-process "$udid" "$host_bundle_id" -returnKeyType "$returnKey" ${extra[@]+"${extra[@]}"} || true
  sleep 14
  if [[ "$text" == *input:* ]]; then sleep 6; fi
  xcrun simctl io "$udid" screenshot --type=png "$out/$name" || true
}

# ⟦doubao-shot:…⟧ 只有 Debug 构建的键盘认识（见 KeyboardInputViewController.applyDoubaoShotStateIfNeeded）。
T() { printf '⟦doubao-shot:%s⟧' "$1"; }
shot "01-light-letters-send.png"   light send
shot "02-dark-letters-default.png" dark  default
shot "03-light-search.png"         light search
shot "04-light-shift.png"          light send "$(T shift)"
shot "05-light-caps.png"           light send "$(T caps)"
shot "06-light-numeric.png"        light send "$(T numeric)"
shot "07-dark-numeric.png"         dark  default "$(T numeric)"
shot "08-light-symbol.png"         light send "$(T symbol)"
shot "09-dark-symbol.png"          dark  default "$(T symbol)"
shot "10-light-numeric26.png"      light send "$(T numeric26)"
shot "11-light-english.png"        light send "$(T english)"
shot "12-light-press-g.png"        light send "$(T press:g)"
shot "13-dark-press-g.png"         dark  default "$(T press:g)"
shot "14-light-composing.png"      light send "$(T input:nihao)"
shot "15-dark-composing.png"       dark  default "$(T input:nihao)"
shot "16-light-landscape.png"      light send "" landscape
shot "17-dark-landscape.png"       dark  default "" landscape
shot "18-dark-shift.png"           dark  default "$(T shift)"
# 输入框有文字：发送键应是蓝色（空输入框时为灰色，App Store as3）
shot "19-light-hastext-send.png"   light send "你好"
shot "20-dark-hastext-send.png"    dark  send "你好"
# r3：与真机参考同口径（浅色、普通「换行」回车）
shot "21-light-letters-default.png" light default
# r4：输入拼音 wzry（与真机 IMG_1394/1395 同口径：普通「换行」回车、备忘录式非安全输入框）
shot "22-light-wzry.png"           light default "$(T input:wzry)"
shot "23-dark-wzry.png"            dark  default "$(T input:wzry)"
# r7（3.2.6）：其他键盘层对照伊森同机真机截图 IMG_1424–1429（深色、普通「换行」回车、非安全输入框）
shot "24-dark-numeric.png"         dark  default "$(T numeric)"
shot "25-dark-symbol.png"          dark  default "$(T symbol)"
shot "26-dark-toolbox.png"         dark  default "$(T toolbox)"
shot "27-dark-toolbox2.png"        dark  default "$(T toolbox2)"
shot "28-light-toolbox.png"        light default "$(T toolbox)"
shot "29-dark-longpress-u.png"     dark  default "$(T longpress:u)"
shot "30-dark-longpress-comma.png" dark  default "$(T longpress:comma)"
shot "31-light-ninegrid.png"       light default "$(T ninegrid)"
shot "32-dark-ninegrid.png"        dark  default "$(T ninegrid)"
shot "33-dark-ninegrid-input.png"  dark  default "$(T ninegrid,input:64426)"
shot "34-light-symbol.png"         light default "$(T symbol)"
shot "35-light-numeric.png"        light default "$(T numeric)"
# r8（3.2.7）：九宫格对照伊森真机 IMG_1430/1431/1434/1435/1436
shot "42-light-longpress-wxyz.png"   light default "$(T ninegrid,longpress:wxyz)"
shot "43-light-longpress-at.png"     light default "$(T ninegrid,longpress:at)"
shot "44-light-ninegrid-cursor.png"  light default "$(T ninegrid,longpress:space)"
shot "45-dark-longpress-wxyz.png"    dark  default "$(T ninegrid,longpress:wxyz)"
shot "46-light-ninegrid-input.png"   light default "$(T ninegrid,input:64426)"
shot "47-light-letters-cursor.png"   light default "$(T longpress:space)"
shot "48-dark-ninegrid-cursor.png"   dark  default "$(T ninegrid,longpress:space)"
# 回到 26 键后应切回 rime_ice（nihao 出拼音候选，不是数字）
shot "49-light-back-to-26-input.png" light default "$(T ninegrid,input:64,chinese,input:nihao)"
# 键盘高度 85%：各层应一起变矮（最后截，截完复原 100%）
shot "36-dark-h85-letters.png"     dark  default "$(T height:0.85)"
shot "37-dark-h85-numeric.png"     dark  default "$(T numeric)"
shot "38-dark-h85-ninegrid.png"    dark  default "$(T ninegrid)"
shot "39-dark-h85-symbol.png"      dark  default "$(T symbol)"
shot "40-dark-h85-toolbox.png"     dark  default "$(T toolbox)"
shot "41-dark-h100-reset.png"      dark  default "$(T height:1.0)"
xcrun simctl ui "$udid" appearance light || true

# ---- r8（3.2.7）：覆盖安装后个人词库是否还在 ----
# 键盘扩展的沙盒在 mac 上的路径：Containers/Data/PluginKitPlugin/<UUID>（按 metadata plist 里的 identifier 找）。
if [ "${DOUBAO_PERSIST_TEST:-1}" = "1" ]; then
  devroot="$HOME/Library/Developer/CoreSimulator/Devices/$udid/data"
  # 组容器：按 metadata 里的组 id 找（get_app_container 取组时在这台机器上返回空）
  for d in "$devroot"/Containers/Shared/AppGroup/*; do
    m="$d/.com.apple.mobile_container_manager.metadata.plist"
    if [ -f "$m" ] && /usr/libexec/PlistBuddy -c "Print :MCMMetadataIdentifier" "$m" 2>/dev/null | grep -qx "group.dev.fuxiao.app.Hamster"; then group_dir="$d"; fi
  done
  log "persist test group dir: $group_dir"
  kb_container() {
    for d in "$devroot"/Containers/Data/PluginKitPlugin/*; do
      m="$d/.com.apple.mobile_container_manager.metadata.plist"
      [ -f "$m" ] || continue
      if /usr/libexec/PlistBuddy -c "Print :MCMMetadataIdentifier" "$m" 2>/dev/null | grep -qx "$keyboard_bundle_id"; then echo "$d"; return; fi
    done
  }
  dump_userdb() {
    local tag="$1" kc; kc="$(kb_container)"
    {
      echo "== $tag $(date) container=$kc"
      [ -n "$kc" ] && find "$kc/Documents/Rime" -maxdepth 3 \( -name "*.userdb" -o -path "*.userdb/*" -o -name "*.userdb.txt" \) -exec ls -ld {} \; 2>/dev/null
      [ -n "$kc" ] && for f in "$kc"/Documents/Rime/rime_ice.userdb/*; do [ -f "$f" ] && printf '%s\t%s\t%s\n' "$(basename "$f")" "$(wc -c < "$f")" "$(grep -a -c 'ni hao' "$f" 2>/dev/null)"; done
      [ -n "$kc" ] && strings -n 4 "$kc"/Documents/Rime/rime_ice.userdb/*.log "$kc"/Documents/Rime/rime_ice.userdb/*.ldb 2>/dev/null | grep -a "hao\|shi\|de" | head -10
      for d in "$devroot"/Containers/Data/Application/*; do
        m="$d/.com.apple.mobile_container_manager.metadata.plist"
        if [ -f "$m" ] && /usr/libexec/PlistBuddy -c "Print :MCMMetadataIdentifier" "$m" 2>/dev/null | grep -qx "$app_bundle_id"; then
          echo "-- main app mirror:"; find "$d/Library/Application Support/HamsterPersist" -maxdepth 3 2>&1 | sed "s|$d||" | head -20
        fi
      done
      echo "-- group UserDictBackup:"; [ -n "$group_dir" ] && ls -la "$group_dir/InputSchema/UserDictBackup" 2>&1 | head -20
      echo "-- group custom/settings:"; [ -n "$group_dir" ] && ls -la "$group_dir/InputSchema" 2>&1 | head -30
    } >> "$out/persist-test.txt" 2>&1
  }
  log "persist test: learn a word"
  xcrun simctl ui "$udid" appearance light || true
  # 26 键：输入 nihao，选第 3 个候选 → 词库里多一条用户记录。
  # librime 把最近一次上屏的学习先放在待提交事务里（方便退格撤销），下一次上屏才写进 LevelDB，所以再上屏一次 shi。
  xcrun simctl launch --terminate-running-process "$udid" "$host_bundle_id" -returnKeyType default -text "$(T chinese,input:nihao,select:2,input:shi,select:0,input:de,select:0)" || true
  sleep 22
  xcrun simctl io "$udid" screenshot --type=png "$out/50-persist-learned.png" || true
  xcrun simctl terminate "$udid" "$host_bundle_id" || true
  sleep 4
  dump_userdb "after-learn"
  # 覆盖安装：同一个 App，build 号 +1，重新签名后 simctl install（与真机覆盖安装同一路径，容器保留）
  for plist in "$app/Info.plist" "$app"/PlugIns/*.appex/Info.plist; do
    /usr/libexec/PlistBuddy -c "Set :CFBundleVersion 9999" "$plist" || true
  done
  for ext in "$app"/PlugIns/*.appex; do
    name="$(basename "$ext" .appex)"; ent="$root/$name/$name.entitlements"
    if [ -f "$ent" ]; then codesign --force --sign - --timestamp=none --entitlements "$ent" "$ext" >> "$out/codesign.log" 2>&1; else codesign --force --sign - --timestamp=none "$ext" >> "$out/codesign.log" 2>&1; fi
  done
  codesign --force --sign - --timestamp=none --entitlements "$root/Hamster/HamsterDebug.entitlements" "$app" >> "$out/codesign.log" 2>&1 || true
  xcrun simctl install "$udid" "$app" && log "reinstalled over (build 9999)" || log "reinstall failed"
  dump_userdb "after-reinstall-before-launch"
  xcrun simctl launch "$udid" "$app_bundle_id" || true
  sleep 25
  xcrun simctl io "$udid" screenshot --type=png "$out/51-persist-main-app.png" || true
  xcrun simctl terminate "$udid" "$app_bundle_id" || true
  xcrun simctl launch --terminate-running-process "$udid" "$host_bundle_id" -returnKeyType default -text "$(T input:nihao)" || true
  sleep 18
  xcrun simctl io "$udid" screenshot --type=png "$out/52-persist-after-reinstall.png" || true
  xcrun simctl terminate "$udid" "$host_bundle_id" || true
  sleep 4
  dump_userdb "after-reinstall-and-use"
  # 模拟「键盘扩展换了新沙盒」：删掉键盘沙盒里的词库与键盘本机偏好（恢复标记），再弹键盘，应从组里备份恢复。
  kc="$(kb_container)"
  if [ -n "$kc" ] && [ -d "$group_dir/InputSchema/UserDictBackup" ]; then
    # 键盘进程必须真的退出，下一次弹键盘才是冷启动（恢复只在引擎启动前跑）。
    # 模拟器里的进程就是宿主 mac 上的进程：simctl spawn killall 在 sim3 里没杀掉（同一 PID 继续用已删的词库），改用宿主 pkill 并确认。
    xcrun simctl terminate "$udid" "$host_bundle_id" 2>/dev/null || true
    for i in 1 2 3 4 5; do
      pkill -9 -f "HamsterKeyboard.appex/HamsterKeyboard" 2>/dev/null || true
      xcrun simctl spawn "$udid" launchctl list 2>/dev/null | awk '/HamsterKeyboard/ {print $1}' | while read -r pid; do [ "$pid" != "-" ] && kill -9 "$pid" 2>/dev/null; done
      sleep 2
      pgrep -f "HamsterKeyboard.appex/HamsterKeyboard" >/dev/null || break
    done
    echo "keyboard processes after kill: $(pgrep -f 'HamsterKeyboard.appex/HamsterKeyboard' | tr '\n' ' ')" >> "$out/persist-test.txt"
    rm -rf "$kc"/Documents/Rime/*.userdb
    touch "$kc/Documents/Rime/.debug-reset-restore"
    dump_userdb "simulated-new-container"
    xcrun simctl launch --terminate-running-process "$udid" "$host_bundle_id" -returnKeyType default -text "$(T input:nihao)" || true
    sleep 18
    xcrun simctl io "$udid" screenshot --type=png "$out/53-persist-restored.png" || true
    xcrun simctl terminate "$udid" "$host_bundle_id" || true
    sleep 3
    dump_userdb "after-restore"
    { echo "-- keyboard sandbox Rime/:"; ls -la "$kc/Documents/Rime" 2>&1 | head -40; } >> "$out/persist-test.txt"
    if grep -a -q "ni hao" "$kc"/Documents/Rime/rime_ice.userdb/* 2>/dev/null || strings -n 4 "$kc"/Documents/Rime/rime_ice.userdb/* 2>/dev/null | grep -q "ni hao"; then
      echo "RESTORE-RESULT: PASS (learned word back in new keyboard container)" >> "$out/persist-test.txt"
    else
      echo "RESTORE-RESULT: FAIL" >> "$out/persist-test.txt"
    fi
  else
    echo "no group UserDictBackup (keyboard could not write to group without full access?) - restore test skipped" >> "$out/persist-test.txt"
  fi
fi

# 键盘扩展的日志（排查键盘没出来时用）
xcrun simctl spawn "$udid" log show --last 6m --info --style compact --predicate 'process CONTAINS "HamsterKeyboard" OR subsystem CONTAINS "Hamster"' > "$out/keyboard-log.txt" 2>&1 || true
ls -la "$out"
exit 0
