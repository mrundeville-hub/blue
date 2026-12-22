#!/bin/sh
# Words of the interface that Resources/ru.lproj doesn't have yet. The compiler itself finds them in the code.
cd "$(dirname "$0")/.." || exit 1
S=$PWD OUT=$(mktemp -d)
(cd "$OUT" && xcrun swiftc -c -Onone -enable-batch-mode -j8 -swift-version 6 -module-name Samesame -target arm64-apple-macos26.0 \
    -emit-localized-strings -emit-localized-strings-path "$OUT" "$S"/Sources/Samesame/*.swift 2>&1 | grep error:)
plutil -convert json -o "$OUT/ru.json" Resources/ru.lproj/Localizable.strings
python3 - "$OUT" <<'PY'
import glob, json, re, sys
have = json.load(open(sys.argv[1] + '/ru.json'))
keys = {e['key'] for f in glob.glob(sys.argv[1] + '/*.stringsdata') for t in json.load(open(f))['tables'].values() for e in t}
word = lambda s: re.search(r'[A-Za-z]{2}', re.sub(r'%(\d+\$)?(lld|lf|@)', '', s))
same = {'Blue', 'Blue %@', 'CSS', 'WebKit', 'blue', 'mcp', 'macOS', '%lld px', 'bank.example', 'github.com', 'site.com', 'site.example', 'sk-ant-…', 'https://…', 'https://site.com/search?q=%s'}
missing = sorted(k for k in keys if word(k) and k not in have and k not in same)
print('\n'.join(missing) or 'All words are translated.')
sys.exit(bool(missing))
PY
END=$?
rm -rf "$OUT"
exit $END
