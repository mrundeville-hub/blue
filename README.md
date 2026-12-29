# Blue

<a href="https://cdn.jsdelivr.net/gh/mrundeville-hub/blue@c244f2d/docs/promo.mp4"><picture><source type="image/avif" srcset="docs/promo.avif"><img src="docs/promo.webp" width="100%" alt="The film: tabs rise out of a wave made of letters, ads fall apart, an agent asks before it clicks"></picture></a>

**A browser that feels like yours.** Light, native, quiet. Your tabs live in a sidebar you'll enjoy looking at, ads are gone before you notice them, and AI agents can help without getting the keys to everything.

**[Download Blue](https://github.com/mrundeville-hub/blue/releases/latest)** · 5 MB · macOS 26, Apple silicon · free and open source · [watch the film with sound](https://cdn.jsdelivr.net/gh/mrundeville-hub/blue@c244f2d/docs/promo.mp4) (41 s)

No account. No analytics. No servers of ours. Just a Mac app, built on the WebKit your Mac already has.

![Blue's window: favorites, folders and tabs in a blue sidebar with a wave made of letters, a Wikipedia page beside it](docs/window.webp)

## Everything starts with ⌘T

Four letters, and the tab you lost an hour ago is back. The same field searches the web and your history, opens addresses and does sums. Press Tab, and it lists everything Blue can do.

![The search field over the page: “hoku” finds the open tab about Hokusai](docs/search.webp)

## Up to three, one tab

Drop one tab on another, or ⌥-click a link: read on the left, write on the right. A chat or a note can stand beside the page too, and the agent in the chat writes in your note. They stay together as one row in the sidebar until you close it.

![Split view: Hokusai and Mount Fuji side by side, one row for both in the sidebar](docs/split.webp)

## Agents ask first

Let Claude Code, Codex or another agent do the clicking. It works in tabs of its own, and asks before it uses one of yours, sends or deletes anything. Banks and the like are closed to it from the start, and it can never pay. Afterwards the journal shows what it did.

Liked how it went? Blue can repeat the run without the agent, by hand or on a schedule.

![A card over the page: Claude wants to act on github.com, with Allow, Always and Deny](docs/agents.webp)

## Make it yours

Twelve looks to start from, then any color, gradient, glass or grain. And if you like, a picture made of letters: Hokusai's wave, the moon, a statue, a flower, or your own.

![Six sidebars: Paper with Mount Fuji, Rose with a flower, Dusk with a lily, Sand with a face, Forest with a statue, Night with the moon](docs/looks.webp)

## And the small things

The ones you miss as soon as you open another browser.

**Calmer pages**
- Ad blocking, a reader and page translation are built in. So is translation of videos.
- When a site looks broken, one click opens it without anything Blue changes, and one brings it all back.
- Video floats over your other windows, and any part of a page can be captured.

**Tabs that behave**
- Favorites, pinned tabs, folders, nested tabs. In a sidebar, or in a row on top.
- Unused tabs sleep. Profiles keep work and home signed in separately, with rules for which site opens where.
- Favorites can tell you things: the calendar counts down to your next meeting, Gmail gets a dot. Off until you switch it on.

**Nothing gets lost**
- If a page is lost with something you typed, Blue offers it when you open the page again.
- See what changed on a page since your last visit, watch a page and hear when it changes, or read the last text of one that is gone. Compared on your Mac, without AI.

**Fewer steps**
- A sign-in code arrives in your webmail, and the field that asks for it offers it.
- When a page wants a file, your latest downloads, captures and screenshots are right there.
- Type “lo” to see the web servers running on this Mac. Send a page to your iPhone through Safari's Reading List.

**Looking out for you**
- Passwords stay in the Keychain.
- On a sign-in page made to look like a site you use (paypa1.com), Blue says which one you usually go to.
- While a page shares your screen, Blue hides your other tabs' names, history, the chat and notifications. For sharing from another app: View → Hide Private Things.

Blue speaks English and Russian, and brings your bookmarks, passwords and sign-ins along from the browser you use now.

## Install

Needs macOS 26 or later on Apple silicon.

1. Download the `.dmg` from [Releases](https://github.com/mrundeville-hub/blue/releases/latest) and drag Blue to Applications.
2. Open it. Blue isn't notarized by Apple, so macOS stops it the first time: allow it in System Settings → Privacy & Security → Open Anyway.

The first launch offers a look and your bookmarks, passwords and sign-ins from the browser you used before. It's there again in Help → Welcome to Blue.

Blue looks for a new version once a week and replaces itself when you quit; at once: Blue → Check for Updates…

## Connect an agent

Agents reach Blue over MCP or the `blue` command:

```sh
/Applications/Blue.app/Contents/MacOS/blue setup claude   # or: codex, cursor, command
```

Blue's own chat (⌘J) is answered by Command Code, Cursor, Grok, Pi with any provider you set up in it, or the Claude API with your key. Choose in the chat's title or in Settings → Models.

With Blue closed, an agent's call starts it out of sight: no window, nothing in the Dock until it needs your answer. After half an hour with nothing to do it closes itself.

`blue --help` lists the tools. What each program may do is in Settings → Agents. They can sort your tabs into folders once you have seen the plan, and give a site a file only after your yes to that very file. The journal also keeps, from the browser's own knowledge, what went to the sites. A repeated run takes the same steps, asks again before sending or deleting, and stops where a page has changed.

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

[Readability](https://github.com/mozilla/readability) (Apache 2.0), [Voice Over Translation](https://github.com/ilyhalight/voice-over-translation) (MIT), [Hugeicons](https://hugeicons.com) (MIT), [Solar icons](https://www.figma.com/community/file/1166831539721848736) by 480 Design (CC BY 4.0). Pictures of the sidebar pattern: [Cleveland Museum of Art](https://www.clevelandart.org) (CC0), NASA, Hokusai ([sources](Resources/art/SOURCES.txt)).

The film: music “The Greatest Comeback” from [Mixkit](https://mixkit.co/license/), sounds from Mixkit and [Kenney](https://kenney.nl) (CC0), made with [three.js](https://threejs.org) (MIT). Pages shown in it and in the pictures: Wikipedia (CC BY-SA). Names and marks of sites belong to their owners.
