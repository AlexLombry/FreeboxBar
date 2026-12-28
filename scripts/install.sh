#!/usr/bin/env bash
# Rebuilds FreeboxBar, replaces the version in /Applications and relaunches it.
set -euo pipefail
cd "$(dirname "$0")/.."

./scripts/build-app.sh
osascript -e 'quit app "FreeboxBar"' 2>/dev/null || true
while pgrep -xq FreeboxBar; do sleep 0.2; done
rm -rf /Applications/FreeboxBar.app
cp -R build/FreeboxBar.app /Applications/
open /Applications/FreeboxBar.app
echo "✅ FreeboxBar installée et relancée"
