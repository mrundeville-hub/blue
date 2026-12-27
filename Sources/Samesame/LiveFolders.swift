import SwiftUI

/// A folder that fills itself: a site's news (RSS, Atom) or a GitHub repository's pull requests, issues or releases.
struct FeedItem: Codable, Equatable, Identifiable {
    var id: String
    var title: String
    var url: URL
    var read = false
}

enum Feeds {
    static let every: TimeInterval = 30 * 60
    static let keep = 15

    struct Feed { var title: String; var items: [FeedItem] }

    /// What the user typed: an address with or without https://.
    static func address(_ text: String) -> URL? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let u = URL(string: t.contains("://") ? t : "https://" + t), u.scheme == "https" || u.scheme == "http", u.host()?.contains(".") == true else { return nil }
        return u
    }

    /// GitHub's lists come from its public API; its releases, and everything else, are feeds.
    static func source(_ url: URL) -> URL {
        let p = url.path.split(separator: "/").map(String.init)
        guard url.host() == "github.com", p.count >= 2 else { return url }
        switch p.count > 2 ? p[2] : "releases" {
        case let list where list == "pulls" || list == "issues":
            return URL(string: "https://api.github.com/repos/\(p[0])/\(p[1])/\(list)?per_page=\(list == "issues" ? 50 : keep)")!
        case "releases": return URL(string: "https://github.com/\(p[0])/\(p[1])/releases.atom")!
        default: return url
        }
    }

    /// `found`: where the feed really is, when `url` was a page that names it.
    static func load(_ url: URL) async throws -> (feed: Feed, found: URL) {
        let (data, type, base) = try await get(source(url))
        if url.host() == "github.com", let list = github(data) {
            return (Feed(title: url.path.split(separator: "/").dropFirst().joined(separator: " "), items: list), url)
        }
        if let feed = parse(data, base) { return (feed, url) }
        guard type?.contains("html") != false, let next = discover(String(decoding: data, as: UTF8.self), base) else { throw AgentError(L("No news feed there.")) }
        let (inner, _, innerBase) = try await get(next)
        guard let feed = parse(inner, innerBase) else { throw AgentError(L("No news feed there.")) }
        return (feed, next)
    }

    private static func get(_ url: URL) async throws -> (Data, String?, URL) {
        let s = URLSession(configuration: .ephemeral)
        defer { s.finishTasksAndInvalidate() }
        var r = URLRequest(url: url, timeoutInterval: 20)
        r.setValue("Blue", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await s.data(for: r)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 200
        guard code < 400 else { throw AgentError(code == 404 ? L("Nothing at this address, or it's private.") : code == 403 || code == 429 ? L("The site wants a pause. It's tried again later.") : L("The site answered with error \(code).")) }
        guard data.count < 5_000_000 else { throw AgentError(L("No news feed there.")) }
        return (data, response.mimeType, response.url ?? url)
    }

    static func github(_ data: Data) -> [FeedItem]? {
        guard let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return nil }
        return Array(list.filter { $0["pull_request"] == nil }.compactMap { d in // the issues list has pull requests in it too
            guard let title = d["title"] as? String, let s = d["html_url"] as? String, let url = address(s) else { return nil }
            return FeedItem(id: s, title: title, url: url)
        }.prefix(keep))
    }

    /// <link rel="alternate" type="application/rss+xml" href="…">
    static func discover(_ html: String, _ base: URL) -> URL? {
        for tag in html.matches(of: /<link\b[^>]*>/.ignoresCase()).map({ String($0.0) }) where tag.contains(/application\/(rss|atom)\+xml/.ignoresCase()) {
            if let m = tag.firstMatch(of: /href\s*=\s*["']?([^"'\s>]+)/.ignoresCase()),
               let u = URL(string: m.1.replacingOccurrences(of: "&amp;", with: "&"), relativeTo: base)?.absoluteURL, u.scheme?.hasPrefix("http") == true { return u }
        }
        return nil
    }

    static func parse(_ data: Data, _ base: URL) -> Feed? {
        let p = XMLParser(data: data), r = Reader(base)
        p.delegate = r
        p.parse() // what was read before a mistake in the file still counts
        return r.isFeed ? Feed(title: text(r.title), items: Array(r.items.prefix(keep))) : nil
    }

    /// A title as it's read: sites put tags and &#8217; in there.
    static func text(_ s: String) -> String {
        Importer.plain(s.replacing(/<[^<>]+>/, with: "")).replacing(/&#(x?)([0-9a-fA-F]{1,6});/) { m in
            UInt32(m.2, radix: m.1.isEmpty ? 10 : 16).flatMap(UnicodeScalar.init).map { String(Character($0)) } ?? ""
        }.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private final class Reader: NSObject, XMLParserDelegate {
        let base: URL
        var isFeed = false, title = "", items: [FeedItem] = []
        private var inItem = false, text = "", name = "", link = "", id = "", depth = 0, itemDepth = 0
        init(_ base: URL) { self.base = base }

        func parser(_ p: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String]) {
            depth += 1
            if depth == 1 { isFeed = ["rss", "feed", "rdf:RDF"].contains(e); if !isFeed { p.abortParsing() } }
            text = ""
            if e == "item" || e == "entry" { (inItem, name, link, id, itemDepth) = (true, "", "", "", depth) }
            if e == "link", inItem, let href = a["href"], link.isEmpty || a["rel"] == "alternate" { link = href }
        }

        func parser(_ p: XMLParser, foundCharacters s: String) { text += s }
        func parser(_ p: XMLParser, foundCDATA d: Data) { text += String(decoding: d, as: UTF8.self) }

        func parser(_ p: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName: String?) {
            defer { depth -= 1; text = "" }
            let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard inItem else { if e == "title", title.isEmpty { title = t }; return }
            if depth == itemDepth + 1 { // not an image's or a source's title
                switch e {
                case "title": name = t
                case "link" where !t.isEmpty: link = t
                case "guid", "id": id = t
                default: break
                }
            }
            guard depth == itemDepth else { return }
            inItem = false
            guard let url = URL(string: link.isEmpty ? id : link, relativeTo: base)?.absoluteURL, url.scheme?.hasPrefix("http") == true else { return }
            let clean = Feeds.text(name)
            items.append(FeedItem(id: id.isEmpty ? url.absoluteString : id, title: clean.isEmpty ? url.host() ?? "" : clean, url: url))
        }
    }

    /// New ones on top as the site orders them; what was read stays read.
    static func merged(_ old: [FeedItem], _ new: [FeedItem]) -> [FeedItem] {
        let read = Set(old.filter(\.read).map(\.id))
        var seen = Set<String>()
        return new.filter { seen.insert($0.id).inserted }.map { var i = $0; i.read = read.contains($0.id); return i }
    }
}

extension Browser {
    func addLiveFolder(_ url: URL) async throws {
        if let f = folders.first(where: { $0.feed == url }) { throw AgentError(L("“\(f.name)” already shows it.")) }
        let (feed, found) = try await Feeds.load(url)
        let name = url.host() == "github.com" ? url.path.split(separator: "/").dropFirst().joined(separator: " ") : feed.title
        folders.append(Folder(name: name.isEmpty ? url.host() ?? L("News") : String(name.prefix(60)), feed: found, items: feed.items))
        save()
    }

    /// From the minute timer: each live folder every half an hour.
    func refreshFeeds(now: Date = .now, only id: Folder.ID? = nil) {
        for f in folders {
            guard let url = f.feed, id == f.id || id == nil && now.timeIntervalSince(store.feedsRead[f.id] ?? .distantPast) >= Feeds.every else { continue }
            store.feedsRead[f.id] = now
            Task {
                do {
                    let new = try await Feeds.load(url).feed.items
                    store.feedTrouble[f.id] = nil
                    guard let old = folders.first(where: { $0.id == f.id })?.items else { return }
                    let items = Feeds.merged(old, new)
                    if items != old { updateFolder(f.id) { $0.items = items } }
                } catch { store.feedTrouble[f.id] = (error as? AgentError)?.description ?? error.localizedDescription }
            }
        }
    }

    func open(_ item: FeedItem, in folder: Folder.ID) {
        updateFolder(folder) { f in if let i = f.items?.firstIndex(where: { $0.id == item.id }) { f.items?[i].read = true } }
        if let t = tabs.first(where: { $0.url == item.url && !$0.isPrivate && !$0.agent }) { selectedID = t.id } else { add(Tab(url: item.url), select: true) }
    }
}

/// A live folder's rows in the sidebar: unread ones in full color.
struct FeedRow: View {
    @Environment(Browser.self) private var browser
    let item: FeedItem
    let folder: Folder.ID
    @Environment(\.rowHeight) private var rowHeight

    var body: some View {
        HStack(spacing: 8) {
            AgentMark(size: 7).opacity(item.read ? 0 : 1).frame(width: 16)
            Title(item.title).foregroundStyle(item.read ? AnyShapeStyle(.muted) : AnyShapeStyle(.primary)).concealed(browser.hidesPrivate)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8).frame(height: rowHeight)
        .contentShape(.rect)
        .onTapGesture { browser.open(item, in: folder) }
        .help(browser.hidesPrivate ? "" : item.title)
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton).accessibilityAction { browser.open(item, in: folder) }
    }
}

struct LiveFoldersSettings: View {
    @Environment(Browser.self) private var browser
    @State private var address = ""
    @State private var problem: String?
    @State private var looking = false

    var body: some View {
        Form {
            Section {
                HStack {
                    TextField("Address", text: $address, prompt: Text("A site, its feed, or github.com/owner/repo/pulls").foregroundStyle(.tertiary)).labelsHidden().onSubmit(add)
                    Button(looking ? "Looking…" : "Add", action: add).disabled(address.isEmpty || looking)
                }
                if let problem { Text(problem).font(.callout).foregroundStyle(.orange) }
            } footer: {
                Text("A live folder stands with your pinned tabs and shows what's new: a site's articles, or a public GitHub repository's /pulls, /issues or /releases. Blue looks every half an hour, without your cookies.").font(.caption).foregroundStyle(.secondary)
            }
            let live = browser.folders.filter { $0.feed != nil }
            if !live.isEmpty {
                Section("Your Live Folders") {
                    ForEach(live) { f in
                        Removable(remove: { browser.deleteFolder(f.id) }) {
                            Named(f.name, browser.store.feedTrouble[f.id] ?? "\(f.feed?.host() ?? "") · \((f.items ?? []).filter { !$0.read }.count) unread")
                            Spacer()
                            Button("Refresh") { browser.refreshFeeds(only: f.id) }
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func add() {
        guard let url = Feeds.address(address), !looking else { problem = L("That isn't an address."); return }
        (looking, problem) = (true, nil)
        Task {
            defer { looking = false }
            do { try await browser.addLiveFolder(url); address = "" } catch { problem = (error as? AgentError)?.description ?? error.localizedDescription }
        }
    }
}
