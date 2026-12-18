#!/bin/bash
# Builds Aura.app into ./build using only the Command Line Tools (no Xcode needed).
set -euo pipefail
cd "$(dirname "$0")"

echo "Compiling..."
swift build -c release
BIN_DIR="$(swift build -c release --show-bin-path)"

APP="build/Aura.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/Aura" "$APP/Contents/MacOS/Aura"
cp Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

# Ad-hoc signature so macOS will run it and remember permissions.
codesign --force --sign - "$APP"

echo ""
echo "Built: $(pwd)/$APP"
echo "Run it with:  open \"$APP\""
