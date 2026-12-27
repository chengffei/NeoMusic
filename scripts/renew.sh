#!/bin/bash
# 免费 Apple ID 的签名 7 天到期。每周运行一次：换新描述文件、重新签名、覆盖安装（数据保留）。
# 用法：bash scripts/renew.sh    手机需连上 Mac 并解锁；设备号写在 Config/Device.local.xcconfig（不进 git）
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
BUNDLE=com.chengffei.NeoMusic
DEVICE=${NEOMUSIC_DEVICE:-$(awk -F'= *' '/^NEOMUSIC_DEVICE/ {print $2}' "$ROOT/Config/Device.local.xcconfig" 2>/dev/null || true)}
[[ -n "$DEVICE" ]] || { echo "请在 Config/Device.local.xcconfig 写一行：NEOMUSIC_DEVICE = <手机 UDID>" >&2; exit 1; }
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
APP="$ROOT/build/dd-release/Build/Products/Release-iphoneos/NeoMusic.app"
LOG="$ROOT/build/logs/renew.log"
PROFILES="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"
OLD="$ROOT/build/old-profiles"
mkdir -p "$ROOT/build/logs" "$OLD"

field() { security cms -D -i "$1" 2>/dev/null | plutil -extract "$2" raw -o - - 2>/dev/null; }

# 旧描述文件没过期时 Xcode 会直接沿用，到期日不变，所以先移走本应用的两份。
restore() { find "$OLD" -name '*.mobileprovision' -exec mv -n {} "$PROFILES/" \; ; }
for f in "$PROFILES"/*.mobileprovision; do
  [[ -f "$f" ]] || continue
  case "$(field "$f" Entitlements.application-identifier || true)" in
    *."$BUNDLE"|*."$BUNDLE".Widget) mv "$f" "$OLD/" ;;
  esac
done

echo "正在构建并签名…"
if ! xcodebuild -project "$ROOT/NeoMusic.xcodeproj" -scheme NeoMusic -configuration Release \
  -destination "id=$DEVICE" -derivedDataPath "$ROOT/build/dd-release" \
  -clonedSourcePackagesDirPath "$ROOT/build/spm" -disableAutomaticPackageResolution \
  -allowProvisioningUpdates build >"$LOG" 2>&1; then
  restore
  grep -E 'error:' "$LOG" | sort -u | head -5 >&2 || true
  echo "构建失败，手机上的版本没动。完整日志：$LOG" >&2
  exit 1
fi

codesign --verify --deep --strict "$APP"
EXPIRES=$(field "$APP/embedded.mobileprovision" ExpirationDate)
LEFT=$(( ($(date -juf '%Y-%m-%dT%H:%M:%SZ' "$EXPIRES" +%s) - $(date +%s)) / 3600 ))
if (( LEFT < 144 )); then
  echo "签名没有刷新，只剩 ${LEFT} 小时，已中止安装。" >&2
  exit 1
fi

echo "正在安装…"
xcrun devicectl device install app --device "$DEVICE" "$APP" >>"$LOG" 2>&1 || {
  tail -5 "$LOG" >&2; echo "安装失败，请确认手机已连接并解锁。" >&2; exit 1; }
rm -f "$OLD"/*.mobileprovision
echo "完成。下次到期：$(date -r "$(date -juf '%Y-%m-%dT%H:%M:%SZ' "$EXPIRES" +%s)" '+%Y-%m-%d %H:%M')"
