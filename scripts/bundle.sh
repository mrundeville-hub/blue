#!/bin/sh
# Assembles .build/<config>/ikb into an .app: bundle.sh <config> <out.app> <version> <build>
set -e
CONFIG=$1 APP=$2 VERSION=$3 BUILD=$4
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp ".build/$CONFIG/ikb" "$APP/Contents/MacOS/ikb"
strip -x "$APP/Contents/MacOS/ikb" # local symbols only: 5.6 MB → 2.4 MB, exported ones stay for crash logs
cp Resources/AppIcon.icns Resources/readability.js Resources/readability.LICENSE Resources/phosphor.LICENSE LICENSE "$APP/Contents/Resources/"
cp -R Resources/en.lproj Resources/ru.lproj "$APP/Contents/Resources/" # what is missing there: scripts/words.sh
cp -R Resources/vot "$APP/Contents/Resources/vot" # VOT 1.12.10 (MIT); how it differs from the release: scripts/vot.sh
sed -e "s/__VERSION__/$VERSION/" -e "s/__BUILD__/$BUILD/" Resources/Info.plist > "$APP/Contents/Info.plist"
