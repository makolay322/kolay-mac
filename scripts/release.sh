#!/bin/sh
# Builds and publishes a GitHub release; the installed app updates itself.
#   scripts/release.sh <version>
set -e
cd "$(dirname "$0")/.."
. scripts/apps.sh
version="${1:?usage: release.sh <version>}"
[ -z "$(git status --porcelain)" ] || { echo "Commit your changes first." >&2; exit 1; }
[ "$(git rev-parse HEAD)" = "$(git rev-parse '@{u}')" ] || { echo "Push first." >&2; exit 1; }
VERSION="$version" sh scripts/build.sh
zip="build/$PRODUCT-$version.zip"
rm -f "$zip"
ditto -c -k --keepParent "build/$NAME.app" "$zip"
gh release create "$PREFIX-v$version" "$zip" --target "$(git rev-parse HEAD)" \
    --title "$NAME $version" --notes "$NAME $version"
