# Blue

A light, native web browser for macOS: WebKit, vertical tabs, and a safe way in for AI agents.

**[Download](https://github.com/mrundeville-hub/blue/releases/latest)** · macOS 26, Apple silicon · free, open source

![Blue's window: favorites, folders and tabs in a blue sidebar with a wave pattern, a Wikipedia page beside it](docs/window.webp)

- **Tabs in a sidebar**, or in a row on top: favorites, pinned tabs, folders, nested tabs, split view. Unused tabs sleep.
- **One window for everything**: ⌘T searches, switches tabs and does sums; Tab there lists every action.
- **Built in**: ad blocking, reader, page and video translation, capture, floating video, passwords in the Keychain, import from other browsers.
- **Agents**: Claude Code, Codex and others work in tabs of their own over MCP or the `blue` command. You decide who gets in and how far; banks and the like are closed to them from the start, and they can never pay.
- English and Russian.

### One field for everything

⌘T finds open tabs, history and the web, and opens addresses.

![The search field over the page, with a list of open tabs under it](docs/search.webp)

### Two pages side by side

![Split view: two pages next to each other, one row for both in the sidebar](docs/split.webp)

### Agents ask first

An agent gets tabs of its own at the bottom of the sidebar and asks before it acts on a site.

![A card over the page: Claude Code wants to act on github.com, with Allow, Always and Deny](docs/agents.webp)

### Your colors

Twelve looks to start from, then any color, gradient, glass, grain and a pattern of letters.

![The same window in six looks: Paper, Sand, Rose, Forest, Dusk and Night](docs/looks.webp)

## Install

Needs macOS 26 or later on Apple silicon.

1. Download the `.dmg` from [Releases](https://github.com/mrundeville-hub/blue/releases/latest) and drag Blue to Applications.
2. Open it. Blue isn't notarized by Apple, so macOS stops it the first time: allow it in System Settings → Privacy & Security → Open Anyway.

The first launch offers a look and your bookmarks, passwords and sign-ins from the browser you used before. It's there again in Help → Welcome to Blue.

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
