#!/bin/sh
# Release build → dist/Blue-<version>.dmg and .zip, the one installed copies update from (the .app is only staged, so no second copy of the
# browser stays registered with macOS next to the dev build)
#   VERSION=1.0 scripts/package.sh
# Signing: "samesame Development" (scripts/dev-cert.sh). An installed Blue only updates to a build signed with the key it has
# itself, so keep that key; other Macs must allow the app in System Settings → Privacy & Security.
# Signed before 0.2.0 ad hoc: 0.1.0 can't update itself.
# For distribution set SIGN_IDENTITY="Developer ID Application: …" and, to notarize,
# NOTARY_PROFILE=<name stored with `xcrun notarytool store-credentials`>.
set -e
cd "$(dirname "$0")/.."
VERSION=${VERSION:-$(cat VERSION)}
BUILD=$((300 + $(git rev-list --count HEAD))) # above every build before this repository
STAGE=$(mktemp -d)
APP=$STAGE/Blue.app
DMG=dist/Blue-$VERSION.dmg

swift build -c release
mkdir -p dist
scripts/bundle.sh release "$APP" "$VERSION" "$BUILD"

if [ -n "$SIGN_IDENTITY" ]; then
  codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP/Contents/PlugIns/BlueDockTile.docktileplugin"
  codesign --force --options runtime --timestamp --entitlements Resources/Samesame.entitlements --sign "$SIGN_IDENTITY" "$APP"
else
  # The hardened runtime keeps other programs' code out of Blue, and so away from its passwords and camera.
  codesign --force --options runtime --sign "samesame Development" "$APP/Contents/PlugIns/BlueDockTile.docktileplugin"
  codesign --force --options runtime --entitlements Resources/Samesame.entitlements --sign "samesame Development" "$APP"
fi
codesign --verify --strict "$APP"

ditto -c -k --keepParent "$APP" "dist/Blue-$VERSION.zip"

# DMG with an Applications shortcut for drag-to-install.
ln -s /Applications "$STAGE/Applications"
rm -f "$DMG"
hdiutil create -volname "Blue" -srcfolder "$STAGE" -format UDZO -quiet "$DMG"
rm -rf "$STAGE"

if [ -n "$SIGN_IDENTITY" ] && [ -n "$NOTARY_PROFILE" ]; then
  codesign --force --sign "$SIGN_IDENTITY" "$DMG"
  xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$DMG"
fi
echo "$DMG"
