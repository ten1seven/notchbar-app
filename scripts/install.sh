#!/bin/bash
# Builds a release copy of Notchbar and installs it in /Applications, replacing any copy there.
# Run from anywhere: scripts/install.sh
set -euo pipefail
cd "$(dirname "$0")/.."

DEST="/Applications/Notchbar.app"
BUILT="build/Build/Products/Release/Notchbar.app"

xcodegen generate >/dev/null
xcodebuild -project Notchbar.xcodeproj -scheme Notchbar -configuration Release \
    -derivedDataPath build build | grep -E "error|warning: unre|BUILD" || true
[ -d "$BUILT" ] || { echo "Build failed: $BUILT is missing." >&2; exit 1; }

# Quit whichever copy is running (the installed one or a debug build), then swap the app in.
pkill -x Notchbar 2>/dev/null && sleep 1 || true
rm -rf "$DEST"
ditto "$BUILT" "$DEST"
open "$DEST"
echo "Installed $DEST ($(defaults read "$DEST/Contents/Info" CFBundleShortVersionString))"
