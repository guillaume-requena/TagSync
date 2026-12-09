#!/bin/bash
# Builds TagSync for Mac and packs it in a DMG to share (drag TagSync onto Applications).
#
#   scripts/make_dmg.sh        → dist/TagSync.dmg (same name every version, so the README link to the latest release keeps working)
#
# Signed "ad hoc" (no paid Apple developer account): the first time, the person opens it
# with System Settings › Privacy & Security › "Open Anyway". Apple Silicon, macOS 26+.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
[[ -x build/embedded-python/python/bin/python3 ]] || scripts/build_embedded_python.sh

echo "Building TagSync (Release)…"
xcodebuild -project TagSync.xcodeproj -scheme TagSyncMac -configuration Release \
    -derivedDataPath build/release ARCHS=arm64 ONLY_ACTIVE_ARCH=NO \
    CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= \
    build -quiet

APP="build/release/Build/Products/Release/TagSyncMac.app"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$APP/Contents/Info.plist")"
[[ -x "$APP/Contents/Resources/python/bin/python3" ]] || { echo "[Error] the app has no embedded Python"; exit 1; }
codesign --verify --deep --strict "$APP"

STAGE="build/dmg"
rm -rf "$STAGE"
mkdir -p "$STAGE" dist
ditto "$APP" "$STAGE/TagSync.app"
ln -s /Applications "$STAGE/Applications"
codesign --verify --deep --strict "$STAGE/TagSync.app"

DMG="dist/TagSync.dmg"
rm -f "$DMG"
hdiutil create -volname "TagSync" -srcfolder "$STAGE" -fs HFS+ -format UDZO -imagekey zlib-level=9 \
    -ov "$DMG" -quiet
rm -rf "$STAGE"
echo "Done: $DMG ($(du -h "$DMG" | cut -f1))"
