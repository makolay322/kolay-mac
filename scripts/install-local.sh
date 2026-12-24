#!/bin/sh
# Installs the bundle in build/ into ~/Applications and starts it.
set -e
cd "$(dirname "$0")/.."
. scripts/apps.sh
mkdir -p "$HOME/Applications"
remove_old_apps
pkill -x "$PRODUCT" 2>/dev/null || true
sleep 1
[ -d "$HOME/Applications/$NAME.app" ] && mv "$HOME/Applications/$NAME.app" "$(mktemp -d)/"
ditto "build/$NAME.app" "$HOME/Applications/$NAME.app"
open "$HOME/Applications/$NAME.app"
echo "Installed $NAME"
