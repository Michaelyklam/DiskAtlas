#!/bin/sh
set -e

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

VERSION="${1:-${VERSION:-0.1.0}}"
VERSION="${VERSION#v}"

VERSION="$VERSION" "$ROOT/scripts/build-app.sh" --universal

OUT_DIR="$ROOT/build/release"
rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR"

ZIP_NAME="DiskAtlas-${VERSION}-macOS.zip"
DMG_NAME="DiskAtlas-${VERSION}-macOS.dmg"

echo "Packaging $ZIP_NAME..."
ditto -c -k --sequesterRsrc --keepParent "$ROOT/build/DiskAtlas.app" "$OUT_DIR/$ZIP_NAME"

echo "Packaging $DMG_NAME..."
STAGING="$(mktemp -d)"
cp -R "$ROOT/build/DiskAtlas.app" "$STAGING/DiskAtlas.app"
ln -s /Applications "$STAGING/Applications"
hdiutil create \
    -volname "DiskAtlas ${VERSION}" \
    -srcfolder "$STAGING" \
    -ov \
    -format UDZO \
    "$OUT_DIR/$DMG_NAME" >/dev/null
rm -rf "$STAGING"

echo "Generating SHA256SUMS.txt..."
(cd "$OUT_DIR" && shasum -a 256 "$DMG_NAME" "$ZIP_NAME" > SHA256SUMS.txt)

echo "Release artifacts ready in $OUT_DIR:"
ls -lh "$OUT_DIR"
cat "$OUT_DIR/SHA256SUMS.txt"
