#!/bin/sh
# Assembles .build/<config>/blue into an .app: bundle.sh <config> <out.app> <version> <build>
set -e
CONFIG=$1 APP=$2 VERSION=$3 BUILD=$4
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp ".build/$CONFIG/blue" "$APP/Contents/MacOS/blue"
strip -x "$APP/Contents/MacOS/blue" # local symbols only: 5.6 MB → 2.4 MB, exported ones stay for crash logs
ln -s blue "$APP/Contents/MacOS/ikb" # the command up to 0.2.16: agents set up then still call it
cp Resources/AppIcon.icns Resources/readability.js Resources/readability.LICENSE Resources/phosphor.LICENSE LICENSE "$APP/Contents/Resources/"
cp -R Resources/en.lproj Resources/ru.lproj "$APP/Contents/Resources/" # what is missing there: scripts/words.sh
cp -R Resources/art "$APP/Contents/Resources/art" # sources: Resources/art/SOURCES.txt
cp -R Resources/vot "$APP/Contents/Resources/vot" # VOT 1.12.10 (MIT); how it differs from the release: scripts/vot.sh
sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD/" Resources/Info.plist > "$APP/Contents/Info.plist"
