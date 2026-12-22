#!/bin/sh
# Installs the latest Kolay Mac apps into ~/Applications (Apple Silicon).
#   sh install.sh [display] [mouse] [snap] [eq]     (default: all)
# No developer tools or signing key needed. Every download must be signed with
# the Kolay certificate below, the same one later updates are checked against.
set -e
REPO="makolay322/kolay-mac"
CERT_SHA1="AF9E5E020BE23FD72F77B8447B2DA7CDAA92C514"
[ $# -gt 0 ] || set -- display mouse snap eq
work="$(mktemp -d)"
curl -fsSL "https://api.github.com/repos/$REPO/releases?per_page=100" -o "$work/releases.json"
mkdir -p "$HOME/Applications"
for key in "$@"; do
    url="$(grep -o "\"browser_download_url\": *\"[^\"]*/download/$key-v[^\"]*\.zip\"" "$work/releases.json" |
        sed 's/.*"\(https[^"]*\)"/\1/' | awk -F'/' '{ v = $(NF-1); sub(/^[a-z]+-v/, "", v); print v " " $0 }' |
        sort -t. -k1,1n -k2,2n -k3,3n | tail -1 | cut -d' ' -f2)"
    [ -n "$url" ] || { echo "No release for $key" >&2; continue; }
    mkdir "$work/$key"
    curl -fsSL "$url" -o "$work/$key.zip"
    ditto -x -k "$work/$key.zip" "$work/$key"
    app="$(ls -d "$work/$key"/*.app)"
    codesign --verify --strict -R="certificate leaf = H\"$CERT_SHA1\"" "$app"
    name="$(basename "$app")"
    pkill -x "$(defaults read "$app/Contents/Info" CFBundleExecutable)" 2>/dev/null || true
    [ "$key" = eq ] && [ -d "$HOME/Applications/Kolay EQ for Mac.app" ] && mv "$HOME/Applications/Kolay EQ for Mac.app" "$(mktemp -d)/"
    [ -d "$HOME/Applications/$name" ] && mv "$HOME/Applications/$name" "$(mktemp -d)/"
    ditto "$app" "$HOME/Applications/$name"
    open "$HOME/Applications/$name"
    echo "Installed $name"
done
