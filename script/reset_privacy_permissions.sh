#!/usr/bin/env bash
set -euo pipefail

BUNDLE_ID="${BUNDLE_ID:-app.niuma.agent}"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="牛马 Agent.app"

pkill -x SlaveAgent >/dev/null 2>&1 || true

for path in \
  "/Applications/$APP_NAME" \
  "$ROOT_DIR/dist/$APP_NAME" \
  "$ROOT_DIR/dist/release/$APP_NAME"; do
  if [[ -d "$path" ]]; then
    /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister \
      -u "$path" >/dev/null 2>&1 || true
  fi
done

for service in ListenEvent Accessibility Microphone ScreenCapture PostEvent; do
  tccutil reset "$service" "$BUNDLE_ID" >/dev/null 2>&1 || true
done

echo "Reset local privacy permissions for $BUNDLE_ID. Reopen the app from /Applications and grant permissions again."
