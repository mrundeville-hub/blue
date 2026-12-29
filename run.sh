#!/bin/sh
# Build and launch as a real .app (bundle id needed for persistent cookies/website data).
set -e
cd "$(dirname "$0")"
# Release by default (SwiftUI/Swift debug builds are several times slower); `./run.sh debug` for debugging.
CONFIG=${1:-release}
swift build -c "$CONFIG"
APP=.build/Blue.app
pkill -x blue || true
scripts/bundle.sh "$CONFIG" "$APP" dev "$(git rev-list --count HEAD 2>/dev/null || echo 0)"
# Same signing identity every build, so keychain/privacy "Always Allow" survives rebuilds (ad-hoc would not).
scripts/dev-cert.sh >/dev/null
# Hardened like a release; a debug build isn't, or no debugger could attach.
[ "$CONFIG" = debug ] || HARDENED="--options runtime --entitlements Resources/Samesame.entitlements"
codesign --force --options runtime --sign "samesame Development" "$APP/Contents/PlugIns/BlueDockTile.docktileplugin" 2>/dev/null
codesign --force $HARDENED --sign "samesame Development" "$APP" 2>/dev/null
# CLI + MCP entry point for agents.
mkdir -p "$HOME/.local/bin"
ln -sf "$PWD/$APP/Contents/MacOS/blue" "$HOME/.local/bin/blue"
open "$APP"
