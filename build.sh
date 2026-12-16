#!/bin/bash
# Zostaví "Message Hub.app" (macOS 11 Big Sur a novšie).
# Potrebuje Xcode alebo Command Line Tools:  xcode-select --install
set -euo pipefail
cd "$(dirname "$0")"

APP="build/Message Hub.app"
ARCHS=""
[ "${UNIVERSAL:-0}" = "1" ] && ARCHS="--arch arm64 --arch x86_64"
swift build -c release $ARCHS
BIN="$(swift build -c release $ARCHS --show-bin-path)/MessageHub"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/MessageHub"
cp Support/Info.plist "$APP/Contents/Info.plist"
[ -f Support/AppIcon.icns ] && cp Support/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

# ad-hoc podpis (nutné pre notifikácie a stabilné oprávnenia)
codesign --force --deep --sign - "$APP"

VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" Support/Info.plist)
ditto -c -k --keepParent "$APP" "build/MessageHub-$VERSION.zip"   # pre automatické aktualizácie

# DMG s presunom do Aplikácií
STAGE="build/dmg"
rm -rf "$STAGE"
mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "Message Hub" -srcfolder "$STAGE" -ov -format UDZO "build/MessageHub-$VERSION.dmg"
rm -rf "$STAGE"

echo ""
echo "Hotovo: $APP"
echo "Spusti:  open \"$APP\"   (alebo ho presuň do /Applications)"
