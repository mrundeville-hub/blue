# Blue

A light, native web browser for macOS: WebKit, vertical tabs, and a safe way in for AI agents.

**[Download](https://github.com/mrundeville-hub/blue/releases/latest)** · macOS 26, Apple silicon · free, open source

![Blue's window: favorites, folders and tabs in a blue sidebar with a wave pattern, a Wikipedia page beside it](docs/window.webp)

- **Tabs in a sidebar**, or in a row on top: favorites, pinned tabs, folders, nested tabs, split view: drop one tab on another. Unused tabs sleep.
- **One window for everything**: ⌘T searches, switches tabs, does sums and, at “lo”, lists the web servers you run on this Mac; Tab there lists every action.
- **Built in**: ad blocking, reader, page and video translation, capture, floating video, passwords in the Keychain, a page sent to your iPhone through Safari's Reading List, import from other browsers.
- **Profiles**: separate sign-ins for work and home, and rules for which site opens in which.
- **Pages remembered**: what changed on a page since your last visit, a word when a page you watch changes, and the last text of a page that is gone. Compared on your Mac, without AI.
- **Agents**: Claude Code, Codex and others work in tabs of their own over MCP or the `blue` command. You decide who gets in and how far; banks and the like are closed to them from the start, and they can never pay. They can sort your tabs into folders once you have seen the plan, and give a site a file only after your yes to that very file. The journal keeps what they did and, from the browser's own knowledge, what went to the sites. A run that went well can be repeated without the agent, by hand or at set times: Blue takes the same steps itself, asks again before sending or deleting, and stops where a page has changed.
- **Unfinished text**: if a page is lost with something you typed, Blue offers it when you open the page again.
- **A screen you can show**: while a page shares your screen, Blue hides the other tabs' names, history, the chat, agents' cards and the text of its notifications. For sharing from another app: View → Hide Private Things.
- **First time here**: on a sign-in page whose address is made to look like a site you use (paypa1.com), Blue says which one you usually go to. Worked out on your Mac.
- **Favorites that tell**: the calendar's icon counts down to the next meeting, Gmail's gets a dot, and a card shows the day or the new letters. Off until you switch it on in Settings → Tabs.
- **Codes from mail**: when webmail in a tab notifies you of a sign-in code, a click on the field that asks for it offers it. Forgotten after five minutes or once used.
- **Attach something recent**: when a page asks for a file, your last downloads, captures and screenshots stand at the foot of the panel, with a button to paste a picture.
- **When a site looks broken**: one click opens it without anything Blue changes, and one brings it all back.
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

## Extensions

Blue runs web extensions through WebKit, which lacks some of what extensions from the Chrome Web Store expect. Many of them don't work. These six were each run in Blue's code on a test page on macOS 27, on December 24, 2026:

| Extension | Result |
|---|---|
| Dark Reader 4.9.138 | Works: the page turns dark and its popup opens. |
| uBlock Origin Lite 2026.1223.54 | Works: three ad and tracking scripts were blocked, two ordinary ones loaded, and its popup opens. |
| Vimium 2.4.2 | Doesn't work: its background part stops at a page event WebKit doesn't have, so its keys do nothing. |
| LanguageTool 11.5.0 | Doesn't work: it stops at a kind of storage WebKit doesn't have and marks no mistakes. |
| Bitwarden 2026.11.2 | Doesn't work: its background part stops at start and its popup stays empty. |
| 1Password 8.12.50.20 | Doesn't work: it needs notifications WebKit doesn't give extensions, and its popup stays empty. |

Not tried: the settings of the two that work, their use over days, updates, and any other extension.

## Build

Needs Xcode 26.

```sh
./run.sh          # builds, signs with a key made on this Mac, opens
swift test
```

`run.sh` closes a running Blue first and shares its data with an installed one.

## Privacy

Blue has no accounts, no servers and no analytics. Your data stays in `~/Library/Application Support/Samesame`, WebKit's own storage and the Keychain.
Besides the pages you open, Blue itself fetches these. It adds nothing about you to the requests:

| What | From | When | Off |
|---|---|---|---|
| New versions | GitHub | once a week | Settings → About |
| Ad blocking lists | EasyList, AdGuard, uBlock, Peter Lowe, and lists you add | every four days | Settings → Ad Blocker |
| Site icons | the site itself, over https | when a tab, bookmark or history row shows one that isn't kept yet; small ones again after a month | Settings → Appearance, letters instead: then only open pages' own |
| Fraudulent sites | WebKit's own check, as in Safari | when a page opens | Settings → Privacy |

And these only when you use them:

- **Search suggestions**: what you type goes to your search engine. Off until you turn them on.
- **Live folders**: the feed or the GitHub list you added, every half hour.
- **Watched pages**: each is loaded again every six hours, or as often as you choose, signed in as you are.
- **Link previews**: ⇧ over a link shows its address; only Space then fetches the page, without cookies.
- **Password checkup**: the first five characters of each password's SHA-1 go to Have I Been Pwned, never the password or the site.
- **Servers on this Mac**: when you type “localhost” or a port in the field, each of your own programs that listens gets one `HEAD` request, to tell web servers from the rest.
- **Exchange rates** for a price you selected: open.er-api.com, once a day at most. The amount isn't sent.
- **Extensions**: from the Chrome Web Store when you add one.
- **Video translation**, when you turn it on for a video: Yandex's servers and the translator's own.
- **Agents**: what an agent reads goes to the AI you chose. So do the titles, names and summaries in Settings → While You Browse, each with its own switch. With AI off nothing is sent.

## Security

Found a hole? Please don't open a public issue: use [Report a vulnerability](https://github.com/mrundeville-hub/blue/security/advisories/new) under the repository's Security tab. Only the maintainer sees it.

## License

[MIT](LICENSE). What Blue is made with keeps its own licenses:

[Readability](https://github.com/mozilla/readability) (Apache 2.0), [Voice Over Translation](https://github.com/ilyhalight/voice-over-translation) (MIT), [Phosphor Icons](https://phosphoricons.com) (MIT). Pictures of the sidebar pattern: [Cleveland Museum of Art](https://www.clevelandart.org) (CC0), NASA, Hokusai ([sources](Resources/art/SOURCES.txt)).
