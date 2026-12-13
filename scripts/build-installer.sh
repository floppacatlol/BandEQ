#!/bin/bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
OUT_DIR="$(cd "$PROJECT_DIR/.." && pwd)"
BUILD_DIR="$(mktemp -d /tmp/bandeq-release.XXXXXX)"
STAGE_DIR="$BUILD_DIR/dmg-stage"
APP_NAME="BandEQ"
VERSION="1.0"
DMG_PATH="$OUT_DIR/${APP_NAME}-${VERSION}.dmg"

cleanup() {
    rm -rf "$BUILD_DIR"
}
trap cleanup EXIT

IDENTITY="$(security find-identity -v -p codesigning | grep -E 'Developer ID Application|Apple Development' | head -n 1 | sed -E 's/.*"([^"]+)".*/\1/' || true)"
if [[ -z "$IDENTITY" ]]; then
    IDENTITY="-"
    echo "No signing certificate found; using ad-hoc signing (-)."
else
    echo "Signing with: $IDENTITY"
fi

mkdir -p "$STAGE_DIR"

echo "Building ${APP_NAME}.app (Release)..."
xcodebuild \
    -project "$PROJECT_DIR/eq.xcodeproj" \
    -scheme eq \
    -configuration Release \
    -derivedDataPath "$BUILD_DIR/DerivedData" \
    CODE_SIGN_IDENTITY="$IDENTITY" \
    CODE_SIGN_STYLE=Manual \
    build

APP_PATH="$BUILD_DIR/DerivedData/Build/Products/Release/${APP_NAME}.app"
if [[ ! -d "$APP_PATH" ]]; then
    echo "Error: Built app not found at $APP_PATH" >&2
    exit 1
fi

echo "Staging ${APP_NAME}.app and cleaning extended attributes..."
ditto --norsrc "$APP_PATH" "$STAGE_DIR/${APP_NAME}.app"
xattr -cr "$STAGE_DIR/${APP_NAME}.app"

echo "Signing staged app cleanly..."
codesign --force --deep --sign "$IDENTITY" "$STAGE_DIR/${APP_NAME}.app"

echo "Verifying code signature..."
codesign --verify --deep --strict --verbose=2 "$STAGE_DIR/${APP_NAME}.app"

ln -s /Applications "$STAGE_DIR/Applications"

echo "Creating ${DMG_PATH}..."
rm -f "$DMG_PATH"
hdiutil create \
    -volname "$APP_NAME" \
    -srcfolder "$STAGE_DIR" \
    -ov \
    -format UDZO \
    "$DMG_PATH"

echo "Done! Installer created at: $DMG_PATH"
