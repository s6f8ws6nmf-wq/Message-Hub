#!/bin/bash
# Aktualizuje nainštalovaný "Message Hub.app" v /Applications na najnovšiu verziu.
# 1) ak je na GitHube hotový release (zip), stiahne ho a nahradí appku (rýchle, bez vývojárskych nástrojov)
# 2) inak ju zostaví zo zdrojového kódu (vyžaduje Command Line Tools: xcode-select --install)
# Nastavenia, prihlásenia a heslá ostávajú zachované.
set -e
REPO="s6f8ws6nmf-wq/Message-Hub"
APP="/Applications/Message Hub.app"
TMP="$(mktemp -d)"

echo "Hľadám najnovší release…"
URL="$(curl -fsSL "https://api.github.com/repos/$REPO/releases/latest" 2>/dev/null | grep -o '"browser_download_url": *"[^"]*\.zip"' | head -1 | sed 's/.*"\(https[^"]*\)"/\1/' || true)"

if [ -n "$URL" ]; then
  echo "Sťahujem $URL"
  curl -fL -o "$TMP/update.zip" "$URL"
  ditto -x -k "$TMP/update.zip" "$TMP"
  NEW="$TMP/Message Hub.app"
else
  if ! command -v swiftc >/dev/null 2>&1 || ! xcode-select -p >/dev/null 2>&1; then
    echo "Na GitHube zatiaľ nie je hotový balíček (release) a tento Mac nemá vývojárske nástroje na zostavenie."
    echo "Zostav appku na hlavnom Macu (./build.sh) a nahraj build/MessageHub-*.zip do GitHub Releases, potom spusti tento príkaz znova."
    exit 1
  fi
  echo "Hotový release zatiaľ nie je – zostavujem zo zdrojového kódu (pár minút)…"
  git clone --depth 1 "https://github.com/$REPO.git" "$TMP/src"
  (cd "$TMP/src" && ./build.sh)
  NEW="$TMP/src/build/Message Hub.app"
fi

echo "Zatváram bežiacu appku…"
osascript -e 'tell application "Message Hub" to quit' >/dev/null 2>&1 || true
sleep 2

echo "Inštalujem…"
rm -rf "$APP"
cp -R "$NEW" "$APP"
xattr -cr "$APP"
rm -rf "$TMP"
open "$APP"
echo "Hotovo – Message Hub je aktualizovaný."
