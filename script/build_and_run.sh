#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-run}"
PRODUCT_NAME="SlaveAgent"
DISPLAY_NAME="牛马 Agent"
EXECUTABLE_NAME="SlaveAgent"
BUNDLE_ID="app.niuma.agent"
MIN_SYSTEM_VERSION="14.0"
LEGACY_APP_NAMES=("NiumaAgent" "SlaveAgent")
MANAGED_AI_BASE_URL="${NIUMA_MANAGED_AI_BASE_URL:-${MANAGED_AI_BASE_URL:-}}"

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/$DISPLAY_NAME.app"
APP_CONTENTS="$APP_BUNDLE/Contents"
APP_MACOS="$APP_CONTENTS/MacOS"
APP_RESOURCES="$APP_CONTENTS/Resources"
APP_BINARY="$APP_MACOS/$EXECUTABLE_NAME"
INFO_PLIST="$APP_CONTENTS/Info.plist"
APP_ICON_SOURCE="$ROOT_DIR/Sources/SlaveAgent/Resources/AppIcon.icns"
ENTITLEMENTS="$ROOT_DIR/script/SlaveAgent.entitlements"

cd "$ROOT_DIR"
pkill -x "$PRODUCT_NAME" >/dev/null 2>&1 || true
pkill -x "$EXECUTABLE_NAME" >/dev/null 2>&1 || true
for legacy_name in "${LEGACY_APP_NAMES[@]}"; do
  pkill -x "$legacy_name" >/dev/null 2>&1 || true
  rm -rf "$DIST_DIR/$legacy_name.app"
done

swift build
BUILD_BINARY="$(swift build --show-bin-path)/$PRODUCT_NAME"

rm -rf "$APP_BUNDLE"
mkdir -p "$APP_MACOS" "$APP_RESOURCES"
cp "$BUILD_BINARY" "$APP_BINARY"
chmod +x "$APP_BINARY"
if [[ -f "$APP_ICON_SOURCE" ]]; then
  cp "$APP_ICON_SOURCE" "$APP_RESOURCES/AppIcon.icns"
fi

cat >"$INFO_PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key>
  <string>$EXECUTABLE_NAME</string>
  <key>CFBundleIdentifier</key>
  <string>$BUNDLE_ID</string>
  <key>CFBundleName</key>
  <string>$DISPLAY_NAME</string>
  <key>CFBundleDisplayName</key>
  <string>$DISPLAY_NAME</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>LSMinimumSystemVersion</key>
  <string>$MIN_SYSTEM_VERSION</string>
  <key>NSPrincipalClass</key>
  <string>NSApplication</string>
  <key>NSMicrophoneUsageDescription</key>
  <string>用于把你主动开启记录后的工作交流录成本地切片，再交给本机 whisper.cpp 转写。</string>
  <key>NSScreenCaptureUsageDescription</key>
  <string>可选：用于读取前台窗口标题，帮助理解工作上下文。</string>
  <key>NSInputMonitoringUsageDescription</key>
  <string>用于在你主动开启工作记录后，把键盘输入片段保存成本地日报素材。</string>
  <key>NiumaManagedAIBaseURL</key>
  <string>$MANAGED_AI_BASE_URL</string>
</dict>
</plist>
PLIST

codesign \
  --force \
  --deep \
  --sign - \
  --entitlements "$ENTITLEMENTS" \
  "$APP_BUNDLE" >/dev/null

open_app() {
  /usr/bin/open -n "$APP_BUNDLE"
}

case "$MODE" in
  run)
    open_app
    ;;
  --debug|debug)
    lldb -- "$APP_BINARY"
    ;;
  --logs|logs)
    open_app
    /usr/bin/log stream --info --style compact --predicate "process == \"$EXECUTABLE_NAME\""
    ;;
  --telemetry|telemetry)
    open_app
    /usr/bin/log stream --info --style compact --predicate "subsystem == \"$BUNDLE_ID\""
    ;;
  --verify|verify)
    open_app
    sleep 1
    pgrep -x "$EXECUTABLE_NAME" >/dev/null
    ;;
  *)
    echo "usage: $0 [run|--debug|--logs|--telemetry|--verify]" >&2
    exit 2
    ;;
esac
