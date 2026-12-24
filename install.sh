#!/bin/sh
# Installs the latest Kolay Mac into ~/Applications (Apple Silicon).
# No developer tools or signing key needed. The download must be signed with
# the Kolay certificate below, the same one later updates are checked against.
set -e
REPO="makolay322/kolay-mac"
CERT_SHA1="AF9E5E020BE23FD72F77B8447B2DA7CDAA92C514"
work="$(mktemp -d)"
curl -fsSL "https://api.github.com/repos/$REPO/releases?per_page=100" -o "$work/releases.json"
url="$(grep -o "\"browser_download_url\": *\"[^\"]*/download/mac-v[^\"]*\.zip\"" "$work/releases.json" |
    sed 's/.*"\(https[^"]*\)"/\1/' | awk -F'/' '{ v = $(NF-1); sub(/^[a-z]+-v/, "", v); print v " " $0 }' |
    sort -t. -k1,1n -k2,2n -k3,3n | tail -1 | cut -d' ' -f2)"
[ -n "$url" ] || { echo "No release found" >&2; exit 1; }
curl -fsSL "$url" -o "$work/mac.zip"
ditto -x -k "$work/mac.zip" "$work/mac"
app="$work/mac/Kolay Mac.app"
codesign --verify --strict -R="certificate leaf = H\"$CERT_SHA1\"" "$app"
mkdir -p "$HOME/Applications"
# The separate apps it replaces.
for old in "Kolay Display" "Kolay Mouse" "Kolay Snap" "Kolay EQ" "Kolay EQ for Mac" "Kolay Mac"; do
    [ -d "$HOME/Applications/$old.app" ] || continue
    osascript -e "if application \"$old\" is running then tell application \"$old\" to quit" 2>/dev/null || true
    mv "$HOME/Applications/$old.app" "$(mktemp -d)/"
done
ditto "$app" "$HOME/Applications/Kolay Mac.app"
open "$HOME/Applications/Kolay Mac.app"
echo "Installed Kolay Mac"
