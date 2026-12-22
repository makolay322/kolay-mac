#!/bin/sh
# Installs the bundles in build/ into ~/Applications and starts them.
set -e
cd "$(dirname "$0")/.."
. scripts/apps.sh
mkdir -p "$HOME/Applications"
for key in ${@:-$(app_keys)}; do
    name="$(app_field "$key" 3)"
    pkill -x "$(app_field "$key" 2)" 2>/dev/null || true
    sleep 1
    [ "$key" = eq ] && [ -d "$HOME/Applications/Kolay EQ for Mac.app" ] && mv "$HOME/Applications/Kolay EQ for Mac.app" "$(mktemp -d)/"
    [ -d "$HOME/Applications/$name.app" ] && mv "$HOME/Applications/$name.app" "$(mktemp -d)/"
    ditto "build/$name.app" "$HOME/Applications/$name.app"
    open "$HOME/Applications/$name.app"
    echo "Installed $name"
done
