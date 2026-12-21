#!/bin/sh
# Builds signed app bundles into build/.   scripts/build.sh [app...]
# Version comes from the VERSION file (override with VERSION=x.y.z).
set -e
cd "$(dirname "$0")/.."
. scripts/apps.sh
VERSION="${VERSION:-$(cat VERSION)}"
DIR="$HOME/.config/kolay-mac"
KEYCHAIN="$DIR/signing.keychain-db"
[ -f "$KEYCHAIN" ] || { echo "No signing identity; run scripts/signing.sh create (or import)." >&2; exit 1; }
security unlock-keychain -p "$(cat "$DIR/keychain-password")" "$KEYCHAIN"
IDENTITY="$(security find-certificate -c "Kolay Mac Signing" -Z "$KEYCHAIN" | awk '/SHA-1/ {print $NF}')"

for key in ${@:-$(app_keys)}; do
    product="$(app_field "$key" 2)"
    name="$(app_field "$key" 3)"
    id="$(app_field "$key" 4)"
    swift build -c release --product "$product"
    app="build/$name.app"
    [ -d "$app" ] && mv "$app" "$(mktemp -d)/"
    mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
    cp "$(swift build -c release --show-bin-path)/$product" "$app/Contents/MacOS/$product"
    cp "Resources/icons/$key.icns" "$app/Contents/Resources/AppIcon.icns"
    [ -d "Resources/$product" ] && cp -R "Resources/$product"/*.lproj "$app/Contents/Resources/" 2>/dev/null || true
    [ -f "Sources/$product/NOTICE.md" ] && cp "Sources/$product/NOTICE.md" "$app/Contents/Resources/"
    cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>$id</string>
    <key>CFBundleName</key><string>$name</string>
    <key>CFBundleExecutable</key><string>$product</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$VERSION</string>
    <key>LSMinimumSystemVersion</key><string>14.4</string>
    <key>LSUIElement</key><true/>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleLocalizations</key><array><string>en</string><string>tr</string></array>
    <key>NSAudioCaptureUsageDescription</key>
    <string>$name processes the audio of your output in order to adjust it. Nothing is recorded.</string>
    <key>NSBluetoothAlwaysUsageDescription</key>
    <string>$name talks to your Bluetooth mouse to read and change its settings.</string>
</dict>
</plist>
PLIST
    codesign --force --sign "$IDENTITY" --identifier "$id" "$app"
    codesign --verify --strict "$app"
    echo "Built $app $VERSION"
done
