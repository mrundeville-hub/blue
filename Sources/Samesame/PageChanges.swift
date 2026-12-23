import SwiftUI
import WebKit

// "What changed since last time": a page seen before whose text differs a little gets a button in its bar. A click marks the new
// words on the page, steps through them, and shows what stood there. Silent wherever it isn't sure (PageLines.swift).

struct PageNews {
    let url: URL, since: Date
    /// What it said then.
    let base: String
    var care = Compare.Care.visit
    var part: Part?
    var list: [Compare.Change]
    /// The change shown now; nil: only offered.
    var at: Int?
    /// The words are marked on the page; if not, the bar says them.
    var painted = false

    var day: String { since.formatted(Calendar.current.isDate(since, equalTo: .now, toGranularity: .year) ? .dateTime.day().month(.wide) : .dateTime.day().month(.wide).year()) }
}

enum PageChanges {
    static let key = "pageChanges"

    /// Front pages and searches change by themselves.
    static func offers(_ url: URL) -> Bool {
        let path = url.path().split(separator: "/")
        if path.isEmpty || path.count == 1 && path[0].wholeMatch(of: /[a-z]{2}([-_][A-Za-z]{2})?|index\.\w+|home/) != nil { return false }
        let asked = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.map { $0.name.lowercased() } ?? []
        return !path.contains { ["search", "feed", "latest", "news", "trending"].contains($0.lowercased()) } && Set(asked).isDisjoint(with: ["q", "query", "search", "s", "text", "keyword", "keywords"])
    }

    /// Marks through the CSS Custom Highlight API: no element of the page is touched, so its scripts have nothing to trip over.
    /// Their own style comes as an adopted sheet, which a page's rules about styles don't stop.
    static let js = #"""
    const off = () => {
      const old = globalThis.__blueNews; if (!old) return;
      for (const n of ['blue-new', 'blue-now']) CSS.highlights.delete(n);
      document.adoptedStyleSheets = document.adoptedStyleSheets.filter(s => s !== old.sheet);
      delete globalThis.__blueNews;
    };
    const paint = list => {
      off();
      const lines = globalThis.__blueLines ?? []; delete globalThis.__blueLines;
      const all = new Highlight(), one = new Highlight(), sheet = new CSSStyleSheet(); one.priority = 1;
      sheet.replaceSync('::highlight(blue-new) { background-color: rgb(80 140 255 / .28) } ::highlight(blue-now) { background-color: rgb(80 140 255 / .6) }');
      const spots = list.map(c => {
        const line = lines[c.at], map = []; if (!line) return { ranges: [] };
        compose(line.nodes, map);
        const ranges = c.marks.filter(m => map[m[0]] && map[m[1] - 1]).map(([a, b]) => { const r = document.createRange(); r.setStart(...map[a]); r.setEnd(map[b - 1][0], map[b - 1][1] + 1); all.add(r); return r });
        return { ranges, el: (ranges[0]?.startContainer ?? line.nodes.find(n => n))?.parentElement };
      });
      CSS.highlights.set('blue-new', all); CSS.highlights.set('blue-now', one);
      document.adoptedStyleSheets = [...document.adoptedStyleSheets, sheet];
      globalThis.__blueNews = { one, spots, sheet };
    };
    const go = i => {
      const { one, spots } = globalThis.__blueNews ?? {}; if (!one) return;
      one.clear(); spots[i]?.ranges.forEach(r => one.add(r));
      spots[i]?.el?.scrollIntoView({ block: 'center', inline: 'nearest' });
    };
    """#

    /// Old words that are still on the page, only not shown: a tab, a slide or a switch, not a change.
    static let hidden = #"""
    const plain = s => s.replace(/\s+/g, ''), count = (s, w) => w ? s.split(w).length - 1 : 0;
    const all = plain(document.body.textContent), code = plain([...document.body.querySelectorAll('script,style,template')].map(e => e.textContent).join(' ')), seen = plain(shown);
    return was.map(plain).map(w => count(all, w) - count(code, w) > count(seen, w));
    """#
}

extension Tab {
    var newsHere: PageNews? { news.flatMap { Self.place($0.url) == Self.place(url) ? $0 : nil } }
}

extension Browser {
    /// Keeps what the page says and compares it with the last visit.
    func keepLines(of tab: Tab, at url: URL) async {
        let view = tab.webView
        func here() -> Bool { tab.isLoaded && tab.owns(view) && tab.url == url && !tab.translated && PageText.takes(tab, url) }
        await PageLines.settled(view)
        guard here() else { return }
        let read = await PageLines.read(view)
        guard here(), read != "" else { return }
        let old = historyStore.said(url, in: tab.profile), key = HistoryStore.key(url, tab.profile)
        guard let read else { return historyStore.keep(nil, of: url, in: tab.profile) }
        guard let old else { return historyStore.keep(.init(lines: read, at: .now), of: url, in: tab.profile) }

        let found = await Self.compare(old, read)
        // What changes on one visit is likely to change on the next: such a place says nothing for the three that follow.
        var restless = old.restless.compactMapValues { $0 > 1 ? $0 - 1 : nil }
        for p in found.places.prefix(200) { restless[p] = 3 }
        guard here() else { return }
        historyStore.keep(.init(lines: read, at: .now, restless: restless), of: url, in: tab.profile)
        guard Prefs.on(PageChanges.key), PageChanges.offers(url), tab.news == nil else { return }

        // Loaded again within a quarter of an hour it is the same visit: the one before that counts, and what changed so soon changes by itself.
        var base = old, first = found
        if old.at.timeIntervalSinceNow > -900 {
            guard var earlier = historyStore.before[key] else { return }
            for p in found.places { earlier.restless[p] = 3 }
            (base, first) = (earlier, await Self.compare(earlier, read))
        }
        historyStore.before[key] = first.changes.isEmpty ? nil : base
        if historyStore.before.count > 20, let oldest = historyStore.before.min(by: { $0.value.at < $1.value.at })?.key { historyStore.before[oldest] = nil }
        guard !first.changes.isEmpty else { return }

        // Once more, a moment later: what doesn't stand still isn't told.
        try? await Task.sleep(for: .seconds(1.5))
        guard here(), let again = await PageLines.read(view) else { return }
        let second = await Self.compare(base, again)
        let sure = second.changes.filter { c in first.changes.contains { $0.place == c.place && $0.now == c.now && $0.was == c.was } }
        let still = (try? await view.callAsyncJavaScript(PageChanges.hidden, arguments: ["was": sure.map { $0.was ?? "" }, "shown": PageLines.plain(again)], contentWorld: .defaultClient)) as? [Bool]
        let list = zip(sure, still ?? []).filter { !$1 }.map(\.0)
        guard here(), !list.isEmpty, tab.news == nil else { return }
        tab.news = PageNews(url: url, since: base.at, base: base.lines, list: list)
    }

    private static func compare(_ old: HistoryStore.Said, _ new: String) async -> Compare.Result {
        await Task.detached(priority: .utility) { Compare.run(old.lines, new, .visit, restless: Set(old.restless.keys)) }.value
    }

    /// Marks the changes and goes to the first.
    func showNews(_ tab: Tab) async {
        guard var news = tab.news, news.at == nil else { return }
        news.at = 0
        let told = news.list, view = tab.webView
        if let now = await PageLines.read(view, part: news.part, said: news.base, keep: true) {
            let (base, care) = (news.base, news.care), all = await Task.detached { Compare.run(base, now, care) }.value.changes
            // The page may have moved on since it was offered. Of a watched page all counts: the offer was made from another loading of it.
            let list = care == .visit ? all.filter { c in told.contains { $0.place == c.place } } : all
            if !list.isEmpty {
                let marks = list.map { c -> [String: Any] in ["at": c.at, "marks": c.marks.map { [$0.lowerBound, $0.upperBound] }] }
                news.painted = (try? await view.callAsyncJavaScript(PageLines.js + PageChanges.js + "paint(list); go(0); return true", arguments: ["list": marks], contentWorld: .defaultClient)) as? Bool == true
                if news.painted { news.list = list }
            }
        }
        guard tab.news?.url == news.url else { return }
        tab.news = news
        historyStore.before[HistoryStore.key(news.url, tab.profile)] = nil // seen
    }

    func stepNews(_ tab: Tab, _ by: Int) {
        guard let at = tab.news?.at, let n = tab.news?.list.count, n > 0 else { return }
        let to = (at + by + n) % n
        tab.news?.at = to
        Task { _ = try? await tab.webView.callAsyncJavaScript(PageChanges.js + "go(to)", arguments: ["to": to], contentWorld: .defaultClient) }
    }

    func closeNews(_ tab: Tab) {
        if let url = tab.news?.url { historyStore.before[HistoryStore.key(url, tab.profile)] = nil }
        tab.news = nil
        Task { _ = try? await tab.webView.callAsyncJavaScript(PageChanges.js + "off()", contentWorld: .defaultClient) }
    }

    /// Into the chat's field, for the user to send.
    func askAbout(_ news: PageNews, _ tab: Tab) {
        let what = news.list.prefix(12).map { c in [c.was.map { L("Before: \($0)") }, c.now.map { L("Now: \($0)") }].compactMap(\.self).joined(separator: "\n") }.joined(separator: "\n\n")
        chatDraft = L("What does this change mean for me? \(tab.url?.absoluteString ?? "")") + "\n\n" + String(what.prefix(4000))
        if !chatShown { toggleChat(floating: false) }
    }
}

/// At the page's corner, once the user asked to see the changes.
struct NewsBar: View {
    @Environment(Browser.self) private var browser
    let tab: Tab, news: PageNews

    var body: some View {
        let at = min(news.at ?? 0, max(0, news.list.count - 1)), change = news.list.indices.contains(at) ? news.list[at] : nil
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text("Changed since \(news.day)").lineLimit(1)
                Text("\(at + 1)/\(news.list.count)").font(.caption).monospacedDigit().foregroundStyle(.secondary)
                Spacer(minLength: 0)
                HStack(spacing: 0) {
                    Button { browser.stepNews(tab, -1) } label: { Icon("caret-up", size: 13) }.tip(L("Previous change")).disabled(news.list.count < 2)
                    Button { browser.stepNews(tab, 1) } label: { Icon("caret-down", size: 13) }.tip(L("Next change")).disabled(news.list.count < 2)
                    Button { browser.closeNews(tab) } label: { Icon("x", size: 13) }.tip(L("Close"))
                }
                .buttonStyle(Lit(side: 26))
            }
            .frame(height: 38)
            if let change {
                VStack(alignment: .leading, spacing: 6) {
                    if let was = change.was { said(change.now == nil ? L("Taken away") : L("Before"), was) }
                    if !news.painted, let now = change.now { said(L("Now"), now) }
                    if change.was == nil, news.painted { Text("New here").foregroundStyle(.secondary) }
                    if AI.level != .off { Button("Ask the Agent") { browser.askAbout(news, tab) }.buttonStyle(.link) }
                }
                .padding(.trailing, 6).padding(.bottom, 12)
            }
        }
        .font(.system(size: 13))
        .padding(.leading, 12).padding(.trailing, 6).frame(width: 320)
        .panel(.rect(cornerRadius: 12))
        .padding(10)
    }

    private func said(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            ScrollView { Text(text).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: 160).fixedSize(horizontal: false, vertical: true)
        }
    }
}
