#!/bin/bash
# Zostaví "Message Hub.app" (macOS 11 Big Sur a novšie).
# Potrebuje Xcode alebo Command Line Tools:  xcode-select --install
set -euo pipefail
cd "$(dirname "$0")"

APP="build/Message Hub.app"
ARCHS=""
[ "${UNIVERSAL:-0}" = "1" ] && ARCHS="--arch arm64 --arch x86_64"
# Prednastavený AI kľúč sa vloží len pri builde (z GitHub Secrets / premennej prostredia), nikdy nie do repozitára.
if [ -n "${GROQ_API_KEY:-}" ]; then
  cp Sources/MessageHub/Config.swift build-config.bak
  trap 'mv -f build-config.bak Sources/MessageHub/Config.swift' EXIT
  sed -i '' "s|static let groqAPIKey = \"\"|static let groqAPIKey = \"${GROQ_API_KEY}\"|" Sources/MessageHub/Config.swift
fi
if swift build -c release $ARCHS; then
  BIN="$(swift build -c release $ARCHS --show-bin-path)/MessageHub"
else
  echo ""
  echo ">> swift build zlyhal, skúšam priamu kompiláciu cez swiftc (nepotrebuje xctest)..."
  mkdir -p build
  swiftc -O -o build/MessageHub Sources/MessageHub/*.swift -lsqlite3 -target "$(uname -m)-apple-macos11.0"
  BIN="build/MessageHub"
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/MessageHub"
cp Support/Info.plist "$APP/Contents/Info.plist"
[ -f Support/AppIcon.icns ] && cp Support/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

# Big Sur (macOS 11) nemá v systéme libswift_Concurrency a pod. – pribalíme ich do appky (back-deploy z Xcode).
EXE="$APP/Contents/MacOS/MessageHub"
mkdir -p "$APP/Contents/Frameworks"
DEV="$(xcode-select -p)"
for lib in $(otool -L "$EXE" | awk '/@rpath\/libswift/ {print $1}' | sed 's|@rpath/||'); do
  SRC=$(find "$DEV" -path "*/swift-5.*/macosx/$lib" 2>/dev/null | head -1)
  if [ -n "$SRC" ]; then
    cp "$SRC" "$APP/Contents/Frameworks/"
    echo ">> pribalená $lib"
  else
    echo "!! chýba $lib – appka nepôjde na macOS 11"
    [ "${UNIVERSAL:-0}" = "1" ] && exit 1
  fi
done
install_name_tool -add_rpath "@executable_path/../Frameworks" "$EXE" 2>/dev/null || true
otool -l "$EXE" | grep -A2 LC_RPATH | grep path || true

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
