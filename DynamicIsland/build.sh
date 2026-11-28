#!/bin/bash
# Builds "Dynamic Island.app".
#   ./build.sh           -> build/Dynamic Island.app
#   ./build.sh install   -> also copies it to /Applications and launches it
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="Dynamic Island"
BUILD="build"
APP="$BUILD/$APP_NAME.app"
ARCH="$(uname -m)"

if ! command -v swiftc >/dev/null 2>&1; then
  echo "swiftc not found. Install Apple's command line tools first:  xcode-select --install"
  exit 1
fi

rm -rf "$BUILD"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "→ Compiling ($ARCH)…"
swiftc -O -target "$ARCH-apple-macos13.0" -module-name DynamicIsland \
  Sources/*.swift -o "$APP/Contents/MacOS/DynamicIsland"

echo "→ Generating icon…"
if swiftc -O tools/make_icon.swift -o "$BUILD/make_icon" 2>/dev/null \
   && "$BUILD/make_icon" "$BUILD/AppIcon.iconset" \
   && iconutil -c icns "$BUILD/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"; then
  :
else
  echo "  (icon skipped)"
fi

cp Info.plist "$APP/Contents/Info.plist"
codesign --force --sign - "$APP" >/dev/null
echo "✓ Built: $PWD/$APP"

if [[ "${1:-}" == "install" ]]; then
  pkill -x DynamicIsland 2>/dev/null || true
  rm -rf "/Applications/$APP_NAME.app"
  cp -R "$APP" /Applications/
  echo "✓ Installed to /Applications/$APP_NAME.app"
  open "/Applications/$APP_NAME.app"
fi
