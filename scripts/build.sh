#!/bin/bash
set -euo pipefail

# Run from the repository root, wherever the script is called from.
cd "$(dirname "$0")/.."

APP_NAME="TonoTap"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Info.plist)"
BUILD_DIR=".build/release"
APP_BUNDLE="${BUILD_DIR}/${APP_NAME}.app"
DMG_NAME="${APP_NAME}-${VERSION}.dmg"

echo "=== Building ${APP_NAME} v${VERSION} ==="

# Signing.
# - TONOTAP_TEAM_ID set: sign with the "Developer ID Application" identity of
#   that Apple team and stop if it is missing. Use this for builds you hand to
#   other people. A stable identity also lets macOS keep the Keychain and
#   permission grants across updates.
# - TONOTAP_TEAM_ID unset: ad-hoc signature. Good for running your own build.
#   macOS treats every ad-hoc build as a new app, so it asks for Microphone and
#   Accessibility again after each rebuild.
DEVELOPER_TEAM_ID="${TONOTAP_TEAM_ID:-}"
if [ -n "$DEVELOPER_TEAM_ID" ]; then
    SIGNING_IDENTITY=$(security find-identity -v -p codesigning | awk -v team="$DEVELOPER_TEAM_ID" '
        /"Developer ID Application:/ && index($0, "(" team ")") { print $2; exit }
    ')
    if [ -z "$SIGNING_IDENTITY" ]; then
        echo "ERROR: Developer ID Application identity for team $DEVELOPER_TEAM_ID was not found."
        echo "Create/import that certificate with its private key, or unset TONOTAP_TEAM_ID for an ad-hoc build."
        exit 1
    fi
else
    SIGNING_IDENTITY="-"
    echo "NOTE: TONOTAP_TEAM_ID is not set. Building with an ad-hoc signature (local use only)."
fi

# 1. Build release binary for Apple Silicon only
echo "[1/5] Building release binary..."
swift build -c release --arch arm64 2>&1

BIN_DIR="$(swift build -c release --arch arm64 --show-bin-path)"
BINARY="${BIN_DIR}/TonoTap"
if [ ! -f "$BINARY" ]; then
    echo "ERROR: arm64 binary not found at $BINARY"
    exit 1
fi

echo "Binary size: $(du -h "$BINARY" | cut -f1)"

# 2. Create .app bundle
echo "[2/5] Creating app bundle..."
mkdir -p "$BUILD_DIR"
rm -rf "$APP_BUNDLE"
mkdir -p "${APP_BUNDLE}/Contents/MacOS"
mkdir -p "${APP_BUNDLE}/Contents/Resources"

cp "$BINARY" "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"

# Copy Info.plist
cp Info.plist "${APP_BUNDLE}/Contents/Info.plist"

# Copy app icon
ICON_SRC="TonoTap/Resources/AppIcon.icns"
if [ -f "$ICON_SRC" ]; then
    cp "$ICON_SRC" "${APP_BUNDLE}/Contents/Resources/AppIcon.icns"
    echo "App icon copied."
fi

# License texts travel with the app: Apache-2.0 and the MIT notices require it.
cp LICENSE NOTICE THIRD_PARTY_NOTICES.md "${APP_BUNDLE}/Contents/Resources/"

# Create PkgInfo
echo -n "APPL????" > "${APP_BUNDLE}/Contents/PkgInfo"

echo "App bundle created at: ${APP_BUNDLE}"

# 3. Sign with hardened runtime
echo "[3/5] Code signing with hardened runtime..."
ENTITLEMENTS="TonoTap.entitlements"
# Note: --deep is deprecated; the bundle has a single binary, so signing the
# bundle directly covers it.
codesign --force --options runtime --entitlements "$ENTITLEMENTS" --sign "$SIGNING_IDENTITY" "$APP_BUNDLE"

# 4. Verify
echo "[4/5] Verifying..."
codesign --verify --deep --strict "$APP_BUNDLE" && echo "Signature OK" || { echo "ERROR: signature verification failed"; exit 1; }
if [ -n "$DEVELOPER_TEAM_ID" ]; then
    ACTUAL_TEAM_ID=$(codesign -d --verbose=4 "$APP_BUNDLE" 2>&1 | awk -F= '/^TeamIdentifier=/{print $2}')
    if [ "$ACTUAL_TEAM_ID" != "$DEVELOPER_TEAM_ID" ]; then
        echo "ERROR: Signed app TeamIdentifier is '$ACTUAL_TEAM_ID', expected '$DEVELOPER_TEAM_ID'."
        exit 1
    fi
    echo "Signed with Developer ID Application (team $DEVELOPER_TEAM_ID)"
else
    echo "Signed ad-hoc"
fi

# 5. Create DMG
echo "[5/5] Creating DMG..."
DMG_PATH="${BUILD_DIR}/${DMG_NAME}"
rm -f "$DMG_PATH"

# Create a temporary folder for DMG contents
DMG_TEMP="${BUILD_DIR}/dmg_temp"
rm -rf "$DMG_TEMP"
mkdir -p "$DMG_TEMP"
cp -R "$APP_BUNDLE" "$DMG_TEMP/"
ln -s /Applications "$DMG_TEMP/Applications"

hdiutil create -volname "$APP_NAME" -srcfolder "$DMG_TEMP" -ov -format UDZO "$DMG_PATH"
rm -rf "$DMG_TEMP"

echo ""
echo "=== Build Complete ==="
echo "App:  ${APP_BUNDLE}"
echo "DMG:  ${DMG_PATH}"
echo "Size: $(du -h "$DMG_PATH" | cut -f1)"
echo ""
echo "To notarize (requires Apple Developer account):"
echo "  xcrun notarytool submit \"${DMG_PATH}\" --apple-id YOUR_APPLE_ID --team-id YOUR_TEAM_ID --password YOUR_APP_SPECIFIC_PASSWORD --wait"
echo "  xcrun stapler staple \"${DMG_PATH}\""
