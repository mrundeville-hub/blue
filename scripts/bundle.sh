#!/bin/sh
# Assembles .build/<config>/blue into an .app: bundle.sh <config> <out.app> <version> <build>
set -e
CONFIG=$1 APP=$2 VERSION=$3 BUILD=$4
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp ".build/$CONFIG/blue" "$APP/Contents/MacOS/blue"
strip -x "$APP/Contents/MacOS/blue" # local symbols only: 5.6 MB → 2.4 MB, exported ones stay for crash logs
cp Resources/AppIcon.icns Resources/readability.js Resources/readability.LICENSE Resources/icons.LICENSE LICENSE "$APP/Contents/Resources/"
cp -R Resources/en.lproj Resources/ru.lproj "$APP/Contents/Resources/" # what is missing there: scripts/words.sh
cp -R Resources/art "$APP/Contents/Resources/art" # sources: Resources/art/SOURCES.txt
cp -R Resources/appicons "$APP/Contents/Resources/appicons"
cp -R Resources/themes "$APP/Contents/Resources/themes"
cp -R Resources/vot "$APP/Contents/Resources/vot" # VOT 1.12.10 (MIT); how it differs from the release: scripts/vot.sh
sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD/" Resources/Info.plist > "$APP/Contents/Info.plist"
# The chosen icon in the Dock while Blue is closed. Code of its own: whoever signs the app signs this first.
TILE=$APP/Contents/PlugIns/BlueDockTile.docktileplugin/Contents
mkdir -p "$TILE/MacOS"
clang -bundle -fobjc-arc -Os -target arm64-apple-macos26.0 -framework AppKit Sources/DockTile/DockTile.m -o "$TILE/MacOS/BlueDockTile"
cat > "$TILE/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>app.samesame.browser.docktile</string>
<key>CFBundleExecutable</key><string>BlueDockTile</string>
<key>CFBundlePackageType</key><string>BNDL</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>CFBundleVersion</key><string>$BUILD</string>
<key>NSPrincipalClass</key><string>BlueDockTile</string>
</dict></plist>
PLIST
