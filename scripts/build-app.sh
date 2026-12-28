#!/usr/bin/env bash
# Builds FreeboxBar and assembles it as an .app bundle in build/.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release
BIN="$(swift build -c release --show-bin-path)/FreeboxBar"

APP="build/FreeboxBar.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/FreeboxBar"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# A stable identity keeps keychain access across rebuilds; falls back to ad hoc ("-") without a certificate.
IDENTITY="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk '/Developer ID Application|Apple Development/ {print $2; exit}')}"
codesign --force --sign "${IDENTITY:--}" "$APP"

echo "✅ $APP"
echo "   Lancer :     open $APP"
echo "   Installer :  cp -R $APP /Applications/"
