#!/bin/sh
# Carries the apps' settings to another Mac.
#   scripts/settings.sh export <file.tar.gz>
#   scripts/settings.sh import <file.tar.gz>
set -e
cd "$HOME/Library"
case "$1" in
export)
    out="$(cd "$OLDPWD" && cd "$(dirname "${2:?file}")" && pwd)/$(basename "$2")"
    set --
    for p in "Application Support/Kolay "* Preferences/io.github.makolay322.kolay*.plist; do
        [ -e "$p" ] && set -- "$@" "$p"
    done
    [ $# -gt 0 ] || { echo "No settings found" >&2; exit 1; }
    tar -czf "$out" "$@"
    ;;
import)
    in="$(cd "$OLDPWD" && cd "$(dirname "${2:?file}")" && pwd)/$(basename "$2")"
    tar -xzf "$in"
    killall cfprefsd 2>/dev/null || true
    echo "Restored. Restart the Kolay apps."
    ;;
*)
    sed -n '2,4p' "$0"; exit 1
    ;;
esac
