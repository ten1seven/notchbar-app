#!/bin/bash
# Builds a release copy of Notchbar and installs it in /Applications, replacing any copy there,
# signed with Developer ID when that certificate is in the keychain.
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

# Re-sign with Developer ID, as releases are, so this copy and a downloaded one share the same
# Accessibility grant. Inside-out, as in release.sh. No secure timestamp: it isn't notarized, and
# this way it works offline. Without the certificate the build's own signature stays.
TEAM="$(sed -n 's/^ *DEVELOPMENT_TEAM: *//p' project.yml | head -1)"
IDENTITY="$(security find-identity -v -p codesigning | grep "Developer ID Application" | grep "(${TEAM})" | head -1 | awk '{print $2}')"
if [ -n "$IDENTITY" ]; then
    SPARKLE="$DEST/Contents/Frameworks/Sparkle.framework/Versions/B"
    for item in "$SPARKLE/XPCServices/Installer.xpc" "$SPARKLE/XPCServices/Downloader.xpc" "$SPARKLE/Autoupdate" \
                "$SPARKLE/Updater.app" "$DEST/Contents/Frameworks/Sparkle.framework"; do
        codesign --force --options runtime --timestamp=none --preserve-metadata=entitlements --sign "$IDENTITY" "$item" 2>/dev/null \
            || { echo "Signing failed: $item" >&2; exit 1; }
    done
    codesign --force --options runtime --timestamp=none --entitlements Notchbar.entitlements --sign "$IDENTITY" "$DEST" 2>/dev/null \
        || { echo "Signing failed: $DEST" >&2; exit 1; }
    codesign --verify --deep --strict "$DEST" || { echo "The signed app doesn't verify." >&2; exit 1; }
    SIGNED="Developer ID"
else
    echo "No Developer ID certificate for team ${TEAM}: keeping the build's own signature."
    SIGNED="the build's signature"
fi
open "$DEST"
echo "Installed $DEST ($(defaults read "$DEST/Contents/Info" CFBundleShortVersionString), $SIGNED)"
