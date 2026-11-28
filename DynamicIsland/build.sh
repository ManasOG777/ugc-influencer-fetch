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

# Find a macOS SDK this swiftc can actually use. After a partial Command Line
# Tools update the default SDK can be newer than the compiler; an older SDK
# that ships alongside it usually still works.
echo "→ Checking Swift toolchain…"
DEFAULT_SDK="$(xcrun --sdk macosx --show-sdk-path 2>/dev/null || true)"
SDK_DIRS=()
[[ -n "$DEFAULT_SDK" ]] && SDK_DIRS+=("$DEFAULT_SDK")
for dir in /Library/Developer/CommandLineTools/SDKs \
           "$(xcode-select -p 2>/dev/null)/Platforms/MacOSX.platform/Developer/SDKs"; do
  [[ -d "$dir" ]] || continue
  while IFS= read -r sdk; do SDK_DIRS+=("$sdk"); done < <(ls -d "$dir"/MacOSX*.sdk 2>/dev/null | sort -r)
done

PROBE="$BUILD/probe.swift"
printf 'import AppKit\nimport SwiftUI\nlet _ = NSApplication.self\n' > "$PROBE"
SDK=""
for candidate in ${SDK_DIRS[@]+"${SDK_DIRS[@]}"}; do
  if swiftc -typecheck -sdk "$candidate" -target "$ARCH-apple-macos13.0" "$PROBE" >/dev/null 2>&1; then
    SDK="$candidate"; break
  fi
done
rm -f "$PROBE"

if [[ -z "$SDK" ]]; then
  echo ""
  echo "✗ Your Swift compiler ($(swiftc --version 2>&1 | head -1))"
  echo "  doesn't match any installed macOS SDK. Fix it with ONE of these, then run ./build.sh install again:"
  echo "   • System Settings → General → Software Update → install 'Command Line Tools' update"
  echo "   • or reinstall the tools:"
  echo "       sudo rm -rf /Library/Developer/CommandLineTools && xcode-select --install"
  echo "   • or, if you have Xcode:  sudo xcode-select -s /Applications/Xcode.app"
  exit 1
fi
echo "  using SDK: $SDK"

echo "→ Compiling ($ARCH)…"
swiftc -O -sdk "$SDK" -target "$ARCH-apple-macos13.0" -module-name DynamicIsland \
  Sources/*.swift -o "$APP/Contents/MacOS/DynamicIsland"

echo "→ Generating icon…"
if swiftc -O -sdk "$SDK" tools/make_icon.swift -o "$BUILD/make_icon" 2>/dev/null \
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
