#!/bin/sh
# Puts the committed code out as a new version; installed copies fetch it within a week, or at once by IKB → Check for Updates…: release.sh "what is new" [version]
# Without a version the last number goes up by one.
set -e
cd "$(dirname "$0")/.."
[ -n "$1" ] || { echo 'release.sh "what is new" [version]'; exit 1; }
[ -z "$(git status --porcelain --untracked-files=no)" ] || { echo "commit first"; exit 1; }
V=${2:-$(awk -F. '{ print $1 "." $2 "." $3 + 1 }' VERSION)}
if [ "$V" != "$(cat VERSION)" ]; then echo "$V" > VERSION; git commit -qm "chore: version $V" VERSION; fi
scripts/package.sh
git push -q origin main
gh release create "v$V" "dist/IKB-$V.zip" "dist/IKB-$V.dmg" --repo mrundeville-hub/blue --target "$(git rev-parse HEAD)" --title "IKB $V" --notes "$1"
