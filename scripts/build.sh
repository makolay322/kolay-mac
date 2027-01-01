#!/bin/sh
# Builds the signed app bundle into build/.   scripts/build.sh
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

swift build -c release --product "$PRODUCT"
app="build/$NAME.app"
[ -d "$app" ] && mv "$app" "$(mktemp -d)/"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/$PRODUCT" "$app/Contents/MacOS/$PRODUCT"
cp "Resources/icons/mac.icns" "$app/Contents/Resources/AppIcon.icns"
cp Resources/Wallpaper/wallpaper.html "$app/Contents/Resources/"
cp -R Resources/KolayEQ/*.lproj "$app/Contents/Resources/"
cp Sources/KolayMouse/NOTICE.md "$app/Contents/Resources/"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
<key>CFBundleIdentifier</key><string>$ID</string>
<key>CFBundleName</key><string>$NAME</string>
<key>CFBundleExecutable</key><string>$PRODUCT</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>CFBundleVersion</key><string>$VERSION</string>
<key>LSMinimumSystemVersion</key><string>14.4</string>
<key>LSUIElement</key><true/>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundleLocalizations</key><array><string>en</string><string>tr</string></array>
<key>NSAudioCaptureUsageDescription</key>
<string>$NAME processes the audio of your output in order to adjust it. Nothing is recorded.</string>
<key>NSLocalNetworkUsageDescription</key>
<string>$NAME lets your paired phone connect to this Mac.</string>
<key>NSBonjourServices</key><array><string>_kolaylink._tcp</string></array>
<key>NSBluetoothAlwaysUsageDescription</key>
<string>$NAME talks to your Bluetooth mouse to read and change its settings.</string>
</dict>
</plist>
PLIST
codesign --force --sign "$IDENTITY" --identifier "$ID" "$app"
codesign --verify --strict "$app"
echo "Built $app $VERSION"
