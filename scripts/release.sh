#!/bin/sh
# Builds and publishes a GitHub release per app; installed apps update themselves.
#   scripts/release.sh <version> [app...]
set -e
cd "$(dirname "$0")/.."
. scripts/apps.sh
version="${1:?usage: release.sh <version> [app...]}"
shift
[ -z "$(git status --porcelain)" ] || { echo "Commit your changes first." >&2; exit 1; }
[ "$(git rev-parse HEAD)" = "$(git rev-parse '@{u}')" ] || { echo "Push first." >&2; exit 1; }
keys="${*:-$(app_keys)}"
VERSION="$version" sh scripts/build.sh $keys
for key in $keys; do
    name="$(app_field "$key" 3)"
    zip="build/$(app_field "$key" 2)-$version.zip"
    rm -f "$zip"
    ditto -c -k --keepParent "build/$name.app" "$zip"
    gh release create "$key-v$version" "$zip" --target "$(git rev-parse HEAD)" \
        --title "$name $version" --notes "$name $version"
    # Fixed-name copy for the README download buttons (updaters only read <key>-v tags).
    stable="build/$(app_field "$key" 2).zip"
    cp "$zip" "$stable"
    gh release view "$key-latest" >/dev/null 2>&1 ||
        gh release create "$key-latest" --latest=false --title "$name (latest)" --notes "Always the newest $name."
    gh release upload "$key-latest" "$stable" --clobber
    gh release edit "$key-latest" --notes "$name $version"
done
