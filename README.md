# Blue

A light, native web browser for macOS: WebKit, vertical tabs, and a safe way in for AI agents.

- **Tabs in a sidebar**, or in a row on top: favorites, pinned tabs, folders, nested tabs, split view. Unused tabs sleep.
- **One window for everything**: ⌘T searches, switches tabs and does sums; Tab there lists every action.
- **Built in**: ad blocking, reader, page and video translation, capture, floating video, passwords in the Keychain, import from other browsers.
- **Agents**: Claude Code, Codex and others work in tabs of their own over MCP or the `blue` command. You decide who gets in and how far; banks and the like are closed to them from the start, and they can never pay.
- English and Russian.

## Install

Needs macOS 26 or later on Apple silicon.

1. Download the `.dmg` from [Releases](https://github.com/mrundeville-hub/blue/releases/latest) and drag Blue to Applications.
2. Open it. Blue isn't notarized by Apple, so macOS stops it the first time: allow it in System Settings → Privacy & Security → Open Anyway.

Blue looks for a new version once a week and replaces itself when you quit; at once: Blue → Check for Updates…

## Agents

```sh
/Applications/Blue.app/Contents/MacOS/blue setup claude   # or: codex, command
```

`blue --help` lists the tools. What each program may do is in Settings → Agents.

## Build

Needs Xcode 26.

```sh
./run.sh          # builds, signs with a key made on this Mac, opens
swift test
```

`run.sh` closes a running Blue first and shares its data with an installed one.

## Privacy

Blue has no accounts, no servers and no analytics. Your data stays in `~/Library/Application Support/Samesame`, WebKit's own storage and the Keychain. Video translation, when you turn it on for a video, uses Yandex's servers; an agent sends what it reads to the AI you chose.

## License

[MIT](LICENSE). What Blue is made with keeps its own licenses:

[Readability](https://github.com/mozilla/readability) (Apache 2.0), [Voice Over Translation](https://github.com/ilyhalight/voice-over-translation) (MIT), [Phosphor Icons](https://phosphoricons.com) (MIT). Pictures of the sidebar pattern: [Cleveland Museum of Art](https://www.clevelandart.org) (CC0), NASA, Hokusai ([sources](Resources/art/SOURCES.txt)).
