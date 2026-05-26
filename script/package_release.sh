#!/usr/bin/env bash
set -euo pipefail

PRODUCT_NAME="SlaveAgent"
DISPLAY_NAME="牛马 Agent"
EXECUTABLE_NAME="SlaveAgent"
BUNDLE_ID="app.niuma.agent"
VERSION="${VERSION:-0.1.0}"
MIN_SYSTEM_VERSION="14.0"
INCLUDE_WHISPER="${INCLUDE_WHISPER:-1}"
WHISPER_MODEL="${WHISPER_MODEL:-small}"
SIGN_IDENTITY="${SIGN_IDENTITY:-auto}"
LOCAL_SIGNING_IDENTITY="${LOCAL_SIGNING_IDENTITY:-Niuma Agent Local Code Signing}"
MANAGED_AI_BASE_URL="${NIUMA_MANAGED_AI_BASE_URL:-${MANAGED_AI_BASE_URL:-}}"
KEEP_LOOSE_APP="${KEEP_LOOSE_APP:-0}"

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
RELEASE_DIR="$DIST_DIR/release"
APP_BUNDLE="$RELEASE_DIR/$DISPLAY_NAME.app"
APP_CONTENTS="$APP_BUNDLE/Contents"
APP_MACOS="$APP_CONTENTS/MacOS"
APP_RESOURCES="$APP_CONTENTS/Resources"
APP_BINARY="$APP_MACOS/$EXECUTABLE_NAME"
INFO_PLIST="$APP_CONTENTS/Info.plist"
APP_ICON_SOURCE="$ROOT_DIR/Sources/SlaveAgent/Resources/AppIcon.icns"
ENTITLEMENTS="$ROOT_DIR/script/SlaveAgent.entitlements"
DMG_ROOT="$RELEASE_DIR/dmg-root"
DMG_PATH="$RELEASE_DIR/$DISPLAY_NAME-$VERSION.dmg"
ZIP_PATH="$RELEASE_DIR/$DISPLAY_NAME-$VERSION.zip"
ASSET_CACHE="$ROOT_DIR/.build/release-assets"
LOCAL_SIGNING_KEYCHAIN="${LOCAL_SIGNING_KEYCHAIN:-$HOME/Library/Application Support/NiumaAgent/signing/niuma-agent.keychain-db}"
SIGNING_CACHE="$(dirname "$LOCAL_SIGNING_KEYCHAIN")"
LOCAL_SIGNING_P12_PASSWORD="niuma-local-signing"

ORIGINAL_KEYCHAINS=()
KEYCHAIN_SEARCH_LIST_CHANGED=0

cd "$ROOT_DIR"

capture_keychain_search_list() {
  ORIGINAL_KEYCHAINS=()
  while IFS= read -r keychain; do
    keychain="${keychain#"${keychain%%[![:space:]]*}"}"
    keychain="${keychain%\"}"
    keychain="${keychain#\"}"
    [[ -n "$keychain" ]] && ORIGINAL_KEYCHAINS+=("$keychain")
  done < <(security list-keychains -d user 2>/dev/null || true)
}

restore_keychain_search_list() {
  [[ "$KEYCHAIN_SEARCH_LIST_CHANGED" == "1" ]] || return 0
  keep_local_keychain_in_search_list >/dev/null 2>&1 || true
}

keep_local_keychain_in_search_list() {
  local keychains=("$LOCAL_SIGNING_KEYCHAIN")
  for keychain in "${ORIGINAL_KEYCHAINS[@]}"; do
    [[ "$keychain" == "$LOCAL_SIGNING_KEYCHAIN" ]] && continue
    keychains+=("$keychain")
  done
  security list-keychains -d user -s "${keychains[@]}"
}

ensure_local_signing_identity() {
  [[ "$SIGN_IDENTITY" == "auto" ]] || return 0

  mkdir -p "$SIGNING_CACHE"
  if ! security find-identity -p codesigning -v "$LOCAL_SIGNING_KEYCHAIN" 2>/dev/null | grep -F "\"$LOCAL_SIGNING_IDENTITY\"" >/dev/null; then
    rm -f "$LOCAL_SIGNING_KEYCHAIN" "$SIGNING_CACHE/niuma-agent.key" "$SIGNING_CACHE/niuma-agent.crt" "$SIGNING_CACHE/niuma-agent.p12"
    security delete-keychain "$LOCAL_SIGNING_KEYCHAIN" >/dev/null 2>&1 || true
    openssl req -new -newkey rsa:2048 -nodes -x509 -days 3650 \
      -subj "/CN=$LOCAL_SIGNING_IDENTITY/" \
      -keyout "$SIGNING_CACHE/niuma-agent.key" \
      -out "$SIGNING_CACHE/niuma-agent.crt" \
      -addext "extendedKeyUsage=codeSigning" \
      -addext "keyUsage=digitalSignature" >/dev/null 2>&1
    openssl pkcs12 -legacy -export \
      -out "$SIGNING_CACHE/niuma-agent.p12" \
      -inkey "$SIGNING_CACHE/niuma-agent.key" \
      -in "$SIGNING_CACHE/niuma-agent.crt" \
      -passout "pass:$LOCAL_SIGNING_P12_PASSWORD" >/dev/null 2>&1
    security create-keychain -p "" "$LOCAL_SIGNING_KEYCHAIN" >/dev/null
    security unlock-keychain -p "" "$LOCAL_SIGNING_KEYCHAIN" >/dev/null
    security import "$SIGNING_CACHE/niuma-agent.p12" \
      -k "$LOCAL_SIGNING_KEYCHAIN" \
      -P "$LOCAL_SIGNING_P12_PASSWORD" \
      -T /usr/bin/codesign >/dev/null
    security add-trusted-cert -r trustRoot -p codeSign \
      -k "$LOCAL_SIGNING_KEYCHAIN" \
      "$SIGNING_CACHE/niuma-agent.crt" >/dev/null
    security set-key-partition-list -S apple-tool:,apple:,codesign: \
      -s -k "" "$LOCAL_SIGNING_KEYCHAIN" >/dev/null
    rm -f "$SIGNING_CACHE/niuma-agent.key" "$SIGNING_CACHE/niuma-agent.crt" "$SIGNING_CACHE/niuma-agent.p12"
  fi

  capture_keychain_search_list
  security unlock-keychain -p "" "$LOCAL_SIGNING_KEYCHAIN" >/dev/null
  keep_local_keychain_in_search_list >/dev/null
  KEYCHAIN_SEARCH_LIST_CHANGED=1
  SIGN_IDENTITY="$LOCAL_SIGNING_IDENTITY"
}

trap restore_keychain_search_list EXIT

ensure_local_signing_identity

swift build -c release
BUILD_BINARY="$(swift build -c release --show-bin-path)/$PRODUCT_NAME"

rm -rf "$APP_BUNDLE" "$DMG_ROOT" "$DMG_PATH" "$ZIP_PATH"
mkdir -p "$APP_MACOS" "$APP_RESOURCES" "$ASSET_CACHE"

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
  <key>CFBundleShortVersionString</key>
  <string>$VERSION</string>
  <key>CFBundleVersion</key>
  <string>$VERSION</string>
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

copy_bundled_whisper() {
  if [[ "$INCLUDE_WHISPER" != "1" ]]; then
    echo "Skipping bundled whisper.cpp because INCLUDE_WHISPER=$INCLUDE_WHISPER"
    return
  fi

  if ! command -v whisper-cli >/dev/null 2>&1; then
    echo "whisper-cli not found. Install it on the packaging machine, or run INCLUDE_WHISPER=0 $0." >&2
    exit 2
  fi

  if ! command -v brew >/dev/null 2>&1; then
    echo "Homebrew is required on the packaging machine to locate whisper.cpp dylibs." >&2
    exit 2
  fi

  local whisper_prefix
  local ggml_prefix
  local ggml_real_prefix
  local libomp_prefix
  whisper_prefix="$(brew --prefix whisper-cpp)"
  ggml_prefix="$(brew --prefix ggml)"
  ggml_real_prefix="$(cd "$ggml_prefix" && pwd -P)"
  libomp_prefix="$(brew --prefix libomp 2>/dev/null || true)"

  local whisper_root="$APP_RESOURCES/whisper"
  local bin_dir="$whisper_root/bin"
  local lib_dir="$whisper_root/lib"
  local libexec_dir="$whisper_root/libexec"
  local model_dir="$whisper_root/models"
  mkdir -p "$bin_dir" "$lib_dir" "$libexec_dir" "$model_dir"

  cp "$(command -v whisper-cli)" "$bin_dir/whisper-cli"
  chmod +x "$bin_dir/whisper-cli"

  cp -L "$whisper_prefix/lib/libwhisper.1.dylib" "$lib_dir/libwhisper.1.dylib"
  cp -L "$ggml_prefix/lib/libggml.0.dylib" "$lib_dir/libggml.0.dylib"
  cp -L "$ggml_prefix/lib/libggml-base.0.dylib" "$lib_dir/libggml-base.0.dylib"
  if [[ -n "$libomp_prefix" && -f "$libomp_prefix/lib/libomp.dylib" ]]; then
    cp -L "$libomp_prefix/lib/libomp.dylib" "$lib_dir/libomp.dylib"
  fi
  cp -L "$ggml_prefix/libexec/"*.so "$libexec_dir/"
  cp -L "$ggml_prefix/libexec/"*.so "$bin_dir/"

  install_name_tool -change "@rpath/libwhisper.1.dylib" "@loader_path/../lib/libwhisper.1.dylib" "$bin_dir/whisper-cli" || true
  install_name_tool -change "$whisper_prefix/lib/libwhisper.1.dylib" "@loader_path/../lib/libwhisper.1.dylib" "$bin_dir/whisper-cli" || true
  install_name_tool -change "$ggml_prefix/lib/libggml.0.dylib" "@loader_path/../lib/libggml.0.dylib" "$bin_dir/whisper-cli" || true
  install_name_tool -change "$ggml_prefix/lib/libggml-base.0.dylib" "@loader_path/../lib/libggml-base.0.dylib" "$bin_dir/whisper-cli" || true

  install_name_tool -id "@loader_path/libwhisper.1.dylib" "$lib_dir/libwhisper.1.dylib" || true
  install_name_tool -change "$ggml_prefix/lib/libggml.0.dylib" "@loader_path/libggml.0.dylib" "$lib_dir/libwhisper.1.dylib" || true
  install_name_tool -change "$ggml_prefix/lib/libggml-base.0.dylib" "@loader_path/libggml-base.0.dylib" "$lib_dir/libwhisper.1.dylib" || true

  install_name_tool -id "@loader_path/libggml.0.dylib" "$lib_dir/libggml.0.dylib" || true
  install_name_tool -change "@rpath/libggml-base.0.dylib" "@loader_path/libggml-base.0.dylib" "$lib_dir/libggml.0.dylib" || true
  install_name_tool -change "$ggml_prefix/lib/libggml-base.0.dylib" "@loader_path/libggml-base.0.dylib" "$lib_dir/libggml.0.dylib" || true
  for backend_dir in "$ggml_prefix/libexec" "$ggml_real_prefix/libexec"; do
    OLD="$backend_dir" NEW="." perl -0pi -e 'BEGIN {
      $old = $ENV{"OLD"};
      $new = $ENV{"NEW"};
      die "replacement is longer than original backend path" if length($new) > length($old);
      $replacement = $new . ("\0" x (length($old) - length($new)));
    } s/\Q$old\E/$replacement/g' "$lib_dir/libggml.0.dylib"
  done

  install_name_tool -id "@loader_path/libggml-base.0.dylib" "$lib_dir/libggml-base.0.dylib" || true
  if [[ -f "$lib_dir/libomp.dylib" ]]; then
    install_name_tool -id "@loader_path/libomp.dylib" "$lib_dir/libomp.dylib" || true
  fi

  for backend in "$libexec_dir/"*.so "$bin_dir/"*.so; do
    [[ -e "$backend" ]] || continue
    install_name_tool -change "@rpath/libggml-base.0.dylib" "@loader_path/../lib/libggml-base.0.dylib" "$backend" || true
    install_name_tool -change "$ggml_prefix/lib/libggml-base.0.dylib" "@loader_path/../lib/libggml-base.0.dylib" "$backend" || true
    if [[ -f "$lib_dir/libomp.dylib" ]]; then
      install_name_tool -change "$libomp_prefix/lib/libomp.dylib" "@loader_path/../lib/libomp.dylib" "$backend" || true
    fi
  done

  local model_name="ggml-$WHISPER_MODEL.bin"
  local cached_model="$ASSET_CACHE/$model_name"
  local app_support_model="$HOME/Library/Application Support/SlaveAgent/models/$model_name"
  local model_url="https://huggingface.co/ggerganov/whisper.cpp/resolve/main/$model_name"

  if [[ -n "${WHISPER_MODEL_SOURCE:-}" ]]; then
    cp "$WHISPER_MODEL_SOURCE" "$model_dir/$model_name"
  elif [[ -f "$app_support_model" ]]; then
    cp "$app_support_model" "$model_dir/$model_name"
  else
    if [[ ! -f "$cached_model" ]]; then
      echo "Downloading $model_name for the self-contained app bundle..."
      curl -L --fail --progress-bar "$model_url" -o "$cached_model"
    fi
    cp "$cached_model" "$model_dir/$model_name"
  fi
}

copy_bundled_whisper

if [[ -d "$APP_RESOURCES/whisper" ]]; then
  for nested_code in "$APP_RESOURCES/whisper/lib/"*.dylib "$APP_RESOURCES/whisper/libexec/"*.so "$APP_RESOURCES/whisper/bin/"*.so "$APP_RESOURCES/whisper/bin/whisper-cli"; do
    [[ -e "$nested_code" ]] || continue
    codesign --force --sign "$SIGN_IDENTITY" "$nested_code" >/dev/null
  done
fi

plutil -lint "$INFO_PLIST" >/dev/null
codesign --force --options runtime --entitlements "$ENTITLEMENTS" --sign "$SIGN_IDENTITY" "$APP_BUNDLE" >/dev/null
codesign --verify --deep --strict --verbose=2 "$APP_BUNDLE" >/dev/null

mkdir -p "$DMG_ROOT"
cp -R "$APP_BUNDLE" "$DMG_ROOT/"
ln -s /Applications "$DMG_ROOT/Applications"
hdiutil create -volname "$DISPLAY_NAME" -srcfolder "$DMG_ROOT" -ov -format UDZO "$DMG_PATH" >/dev/null
ditto -c -k --keepParent "$APP_BUNDLE" "$ZIP_PATH"
rm -rf "$DMG_ROOT"

if [[ "$KEEP_LOOSE_APP" == "1" ]]; then
  echo "App: $APP_BUNDLE"
else
  rm -rf "$APP_BUNDLE"
  echo "App: removed loose bundle after packaging to avoid duplicate LaunchServices/TCC identity"
fi
echo "DMG: $DMG_PATH"
echo "ZIP: $ZIP_PATH"
echo "Signing identity: $SIGN_IDENTITY"
