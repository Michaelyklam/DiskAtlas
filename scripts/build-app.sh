#!/bin/sh
set -e

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

VERSION="${VERSION:-0.1.0}"
BUILD_NUMBER="${BUILD_NUMBER:-1}"
UNIVERSAL=0

for arg in "$@"; do
    case "$arg" in
        --universal) UNIVERSAL=1 ;;
    esac
done

APP_DIR="$ROOT/build/DiskAtlas.app"
CONTENTS="$APP_DIR/Contents"
MACOS="$CONTENTS/MacOS"
RESOURCES="$CONTENTS/Resources"

rm -rf "$APP_DIR"
mkdir -p "$MACOS" "$RESOURCES"

if [ "$UNIVERSAL" -eq 1 ]; then
    echo "Building DiskAtlas & diskatlas-cli (universal: arm64 + x86_64)..."
    swift build -c release --arch arm64 --product DiskAtlas
    swift build -c release --arch arm64 --product diskatlas-cli
    swift build -c release --arch x86_64 --product DiskAtlas
    swift build -c release --arch x86_64 --product diskatlas-cli

    lipo -create \
        ".build/arm64-apple-macosx/release/DiskAtlas" \
        ".build/x86_64-apple-macosx/release/DiskAtlas" \
        -output "$MACOS/DiskAtlas"

    lipo -create \
        ".build/arm64-apple-macosx/release/diskatlas-cli" \
        ".build/x86_64-apple-macosx/release/diskatlas-cli" \
        -output "$MACOS/diskatlas-cli"
else
    echo "Building DiskAtlas & diskatlas-cli (release)..."
    swift build -c release --product DiskAtlas
    swift build -c release --product diskatlas-cli
    cp ".build/release/DiskAtlas" "$MACOS/DiskAtlas"
    cp ".build/release/diskatlas-cli" "$MACOS/diskatlas-cli"
fi

# Generate AppIcon.icns
ICON_TMP="$(mktemp -d)"
swift "$ROOT/scripts/generate-icon.swift" "$ICON_TMP/icon1024.png"
ICONSET="$ICON_TMP/AppIcon.iconset"
mkdir -p "$ICONSET"
for sz in 16 32 128 256 512; do
    sips -z $sz $sz "$ICON_TMP/icon1024.png" --out "$ICONSET/icon_${sz}x${sz}.png" >/dev/null
    dbl=$((sz * 2))
    sips -z $dbl $dbl "$ICON_TMP/icon1024.png" --out "$ICONSET/icon_${sz}x${sz}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$RESOURCES/AppIcon.icns"
rm -rf "$ICON_TMP"

cat > "$CONTENTS/Info.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>DiskAtlas</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>io.github.michaelyklam.DiskAtlas</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>DiskAtlas</string>
    <key>CFBundleDisplayName</key>
    <string>DiskAtlas</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.utilities</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSSupportsAutomaticGraphicsSwitching</key>
    <true/>
</dict>
</plist>
EOF

# Ad-hoc sign so macOS Full Disk Access permissions can bind cleanly to the app bundle
codesign --force --deep --sign - "$APP_DIR"

echo "Built $APP_DIR (v${VERSION})"
echo "CLI binary also available at $MACOS/diskatlas-cli"
