#!/bin/sh
# Puts the committed code out as a new version; installed copies fetch it within a week, or at once by Blue → Check for Updates…: release.sh "what is new" [version]
# Without a version the last number goes up by one. Whatever fails on the way (a test, the build, the network), run it again the same way.
set -e
cd "$(dirname "$0")/.."
[ -n "$1" ] || { echo 'release.sh "what is new" [version]'; exit 1; }
[ -z "$(git status --porcelain --untracked-files=no)" ] || { echo "commit first"; exit 1; }
OLD=$(cat VERSION)
TAGS=$(git ls-remote --tags origin)
# A number that was written but never got out is used again.
if echo "$TAGS" | awk -v t="refs/tags/v$OLD" '$2 == t { out = 1 } END { exit !out }'; then NEXT=$(echo "$OLD" | awk -F. '{ print $1 "." $2 "." $3 + 1 }'); else NEXT=$OLD; fi
V=${2:-$NEXT}
swift test
VERSION=$V scripts/package.sh
if [ "$V" != "$OLD" ]; then echo "$V" > VERSION; git commit -qm "chore: version $V" VERSION || { git checkout -q HEAD VERSION; exit 1; }; fi
git push -q origin main
gh release create "v$V" "dist/Blue-$V.zip" "dist/Blue-$V.dmg" --repo mrundeville-hub/blue --target "$(git rev-parse HEAD)" --title "Blue $V" --notes "$1"
