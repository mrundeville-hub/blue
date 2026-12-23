#!/bin/sh
# Updates the built-in video translation: vot.sh <version> <sha256 of vot-extension-chrome.zip from its GitHub release>
# VOT's own code stays as released, except that its background's `browser.notifications` and `browser.declarativeNetRequest`
# point at Resources/vot/shim.js (WebKit lacks them), and the manifest starts samesame.js,
# may message the app and lists the scripts of a page in the order they need.
set -e
[ $# = 2 ] || { sed -n 2p "$0"; exit 1; }
cd "$(dirname "$0")/.."
TMP=$(mktemp -d)
curl -fsSL -o "$TMP/v.zip" "https://github.com/ilyhalight/voice-over-translation/releases/download/$1/vot-extension-chrome.zip"
echo "$2  $TMP/v.zip" | shasum -a 256 -c
ditto -x -k "$TMP/v.zip" "$TMP/vot"
cp Resources/vot/shim.js Resources/vot/samesame.js Resources/vot/LICENSE "$TMP/vot/"
python3 -I - "$TMP/vot" <<'PY'
import json, re, sys
d = sys.argv[1]
b = open(d + "/background.js", encoding="utf-8").read()
b, n = re.subn(r"\br\.(declarativeNetRequest|notifications)\b", r"globalThis.samesameVOT.\1", b)
assert n >= 4, "VOT's background changed: check how it reaches these APIs"
assert "enabledSmartDucking" in open(d + "/content-scripts/content.js", encoding="utf-8").read(), "VOT renamed this setting: see 4. in shim.js"
open(d + "/background.js", "w", encoding="utf-8").write(b)
m = json.load(open(d + "/manifest.json", encoding="utf-8"))
m["background"] = {"type": "module", "service_worker": "samesame.js"}
m["permissions"] = sorted(set(m["permissions"]) | {"nativeMessaging"})
m.pop("update_url", None)
# Into a page already open WebKit puts them in this order, whatever "run_at" says; content.js needs prelude.js before it.
m["content_scripts"].sort(key=lambda s: s["run_at"] == "document_end")
json.dump(m, open(d + "/manifest.json", "w", encoding="utf-8"), ensure_ascii=False)
PY
command rm -rf Resources/vot && mv "$TMP/vot" Resources/vot
