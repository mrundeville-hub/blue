import Foundation

// Arc's sidebar and Boosts, for File → Import from Another Browser. Arc keeps the sidebar in StorableSidebar.json:
// Swift dictionaries written as flat lists of a key and its value, items pointing at each other by id.

enum ArcSidebar {
    indirect enum Row: Equatable, Sendable {
        /// `name` is the user's own; `title` the page's.
        case tab(URL, title: String, name: String?)
        case folder(String, [Row])
    }

    struct Contents: Equatable, Sendable {
        var favorites: [Row] = []
        /// Each space with what is pinned in it. Blue has no spaces: they become folders.
        var spaces: [(name: String, rows: [Row])] = []
        /// Every space's unpinned tabs, last used first.
        var open: [Open] = []
        static func == (a: Self, b: Self) -> Bool { a.favorites == b.favorites && a.spaces.map(\.name) == b.spaces.map(\.name) && a.spaces.map(\.rows) == b.spaces.map(\.rows) && a.open == b.open }
    }

    struct Open: Equatable, Sendable { let url: URL, title: String, name: String?, last: Date? }

    /// Next to the "User Data" folder the profile is in.
    static func file(_ source: Importer.Source) -> URL? { inside(source, "StorableSidebar.json") }
    static func boostsFolder(_ source: Importer.Source) -> URL? { inside(source, "boosts") }

    private static func inside(_ source: Importer.Source, _ name: String) -> URL? {
        let arc = source.dir.deletingLastPathComponent().deletingLastPathComponent()
        let url = arc.appending(path: name)
        return arc.lastPathComponent == "Arc" && FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    private typealias Object = [String: Any]
    private static func pairs(_ list: Any?) -> [(Any, Any)] {
        let a = list as? [Any] ?? []
        return stride(from: 0, to: a.count - 1, by: 2).map { (a[$0], a[$0 + 1]) }
    }

    /// `profile`: the folder name of an Arc profile ("Default", "Profile 1"); only its spaces and favorites.
    static func read(_ data: Data, profile: String) throws -> Contents {
        let containers = ((try JSONSerialization.jsonObject(with: data) as? Object)?["sidebar"] as? Object)?["containers"]
        // The others are Little Arc windows.
        guard let main = pairs(containers).first(where: { ($0.0 as? Object)?["global"] != nil })?.1 as? Object else {
            throw Importer.ImportError(errorDescription: L("Arc's sidebar couldn't be read."))
        }
        var items: [String: Object] = [:], under: [String: [String]] = [:]
        for case let item as Object in main["items"] as? [Any] ?? [] {
            guard let id = item["id"] as? String else { continue }
            items[id] = item
            if let parent = item["parentID"] as? String { under[parent, default: []].append(id) }
        }
        var seen = Set<String>() // a damaged file may go round in circles
        func children(of id: String) -> [String] {
            guard seen.insert(id).inserted else { return [] }
            let children = (items[id]?["childrenIds"] as? [String] ?? []).filter { items[$0] != nil }
            return children.isEmpty ? under[id] ?? [] : children
        }
        func rows(in id: String) -> [Row] {
            children(of: id).flatMap { child -> [Row] in
                guard let item = items[child], let data = item["data"] as? Object else { return [] }
                let name = (item["title"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                if let tab = data["tab"] as? Object {
                    guard let url = (tab["savedURL"] as? String).flatMap(URL.init), ["http", "https"].contains(url.scheme) else { return [] }
                    let title = tab["savedTitle"] as? String ?? ""
                    return [.tab(url, title: title, name: name == title ? nil : name)]
                }
                let inner = rows(in: child)
                if data["list"] == nil || inner.isEmpty { return inner } // the two halves of a split view
                return [.folder(name ?? L("Folder"), inner)]
            }
        }
        /// Unpinned: folders and split views come apart.
        func open(in id: String) -> [Open] {
            children(of: id).flatMap { child -> [Open] in
                guard let tab = (items[child]?["data"] as? Object)?["tab"] as? Object else { return open(in: child) }
                guard let url = (tab["savedURL"] as? String).flatMap(URL.init), ["http", "https"].contains(url.scheme) else { return [] }
                let title = tab["savedTitle"] as? String ?? "", name = items[child]?["title"] as? String
                return [Open(url: url, title: title, name: name == title || name == "" ? nil : name, last: (tab["timeLastActiveAt"] as? Double).map(Date.init(timeIntervalSinceReferenceDate:)))]
            }
        }
        func isOurs(_ mark: Any?) -> Bool {
            let custom = ((mark as? Object)?["custom"] as? Object)?["_0"] as? Object
            return custom?["directoryBasename"] as? String ?? "Default" == profile
        }
        var out = Contents()
        for (mark, id) in pairs(main["topAppsContainerIDs"]) where isOurs(mark) { if let id = id as? String { out.favorites += rows(in: id) } }
        for (n, space) in pairs(main["spaces"]).compactMap({ $0.1 as? Object }).enumerated() where isOurs(space["profile"]) {
            // ["pinned", id, …], or in newer files [{"pinned": {}}, id, …]
            func container(_ kind: String) -> String? {
                (pairs(space["containerIDs"]) + pairs(space["newContainerIDs"])).first { $0.0 as? String == kind || ($0.0 as? Object)?[kind] != nil }?.1 as? String
            }
            if let id = container("unpinned") { out.open += open(in: id) }
            guard let id = container("pinned") else { continue }
            let found = rows(in: id)
            if !found.isEmpty { out.spaces.append((space["title"] as? String ?? L("Space \(n + 1)"), found)) }
        }
        out.open = out.open.enumerated().sorted { ($1.element.last ?? .distantPast, $0.offset) < ($0.element.last ?? .distantPast, $1.offset) }.map(\.element)
        return out
    }

    /// "Arc Data Export.md" (Arc's Settings → Advanced → Export Data): "# Space", under it "## Favorites" and a heading for every
    /// folder, one "#" more for a folder in a folder, and bare addresses, "- https://…". Under Favorites are the favorites, the
    /// pinned tabs outside folders and the unpinned ones, with nothing to tell them apart, so each space becomes a folder with
    /// all of it. Spaces share their favorites: an address counts once.
    static func read(export text: String) throws -> Contents {
        let lines = text.replacing("\u{FEFF}", with: "").split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard lines.first?.hasPrefix("# ") == true, lines.contains("## Favorites") else {
            throw Importer.ImportError(errorDescription: L("This isn't the file Arc exports, “Arc Data Export.md”."))
        }
        var spaces: [Row] = [], path: [(level: Int, name: String, rows: [Row])] = [], seen = Set<URL>(), count = 0
        func close(to level: Int) {
            while let last = path.last, last.level >= level {
                path.removeLast()
                if last.rows.isEmpty { continue }
                if path.isEmpty { spaces.append(.folder(last.name, last.rows)) } else { path[path.count - 1].rows.append(.folder(last.name, last.rows)) }
            }
        }
        for (i, line) in lines.enumerated() {
            let level = line.prefix { $0 == "#" }.count, name = line.dropFirst(level).trimmingCharacters(in: .whitespaces)
            if level > 0 {
                close(to: level)
                if level == 1 { count += 1 }
                if line == "## Favorites", lines[i - 1].hasPrefix("# ") { continue } // not a folder: the space's own
                path.append((level, name.isEmpty ? level == 1 ? L("Space \(count)") : L("Folder") : name, []))
            } else if line.hasPrefix("- "), !path.isEmpty, let url = URL(string: line.dropFirst(2).trimmingCharacters(in: .whitespaces)),
                      ["http", "https"].contains(url.scheme), url.host() != nil, seen.insert(url).inserted {
                path[path.count - 1].rows.append(.tab(url, title: String(url.absoluteString.trimmingPrefix(/https?:\/\/(www\.)?/)), name: nil))
            }
        }
        close(to: 1)
        var out = Contents()
        out.spaces = [("", spaces)]
        return out
    }

    /// Boosts that are on, by site. Arc keeps each as a small extension; colors and fonts picked in its editor may
    /// not be in there.
    static func boosts(_ folder: URL) -> [String: Boost] {
        var out: [String: Boost] = [:]
        for name in ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted() {
            let dir = folder.appending(path: name)
            guard let data = try? Data(contentsOf: dir.appending(path: "manifest.json")),
                  let scripts = ((try? JSONSerialization.jsonObject(with: data)) as? Object)?["content_scripts"] as? [Object] else { continue }
            let state = (try? Data(contentsOf: dir.appending(path: "boost.config.json"))).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? Object
            if state?["extensionEnabled"] as? Bool == false { continue }
            func text(_ files: Any?) -> String {
                (files as? [String] ?? []).filter { !$0.contains("..") }
                    .compactMap { try? String(contentsOf: dir.appending(path: $0), encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }.joined(separator: "\n")
            }
            for script in scripts {
                let css = text(script["css"]), js = text(script["js"])
                guard !css.isEmpty || !js.isEmpty else { continue }
                for host in Set((script["matches"] as? [String] ?? []).compactMap(host)) {
                    let old = out[host] ?? Boost()
                    out[host] = Boost(css: [old.css, css].filter { !$0.isEmpty }.joined(separator: "\n"), js: [old.js, js].filter { !$0.isEmpty }.joined(separator: "\n"))
                }
            }
        }
        return out
    }

    /// "*://*.www.youtube.com/*" → "youtube.com". Nil for a Boost of every site: Blue's belong to one.
    static func host(_ pattern: String) -> String? {
        guard let m = pattern.wholeMatch(of: /(?:\*|https?):\/\/(?:\*\.)?(?:www\.)?([^\/*:]+)(?::[^\/]*)?\/.*/) else { return nil }
        return String(m.1).lowercased()
    }
}

extension Browser {
    /// Into Favorites and Pinned, asleep. One space goes straight in, several get a folder each. What already stands
    /// there is skipped, so importing twice changes nothing. Returns how many tabs were added.
    /// `mixed`: the unpinned ones are among them, so what is open or archived here is skipped too.
    @discardableResult func importSidebar(_ arc: ArcSidebar.Contents, mixed: Bool = false) -> Int {
        let have = Set(tabs.filter { $0.kind != .today }.compactMap { $0.homeURL ?? $0.url }).union(mixed ? openOrArchived : [])
        var added: [Tab] = []
        func add(_ rows: [ArcSidebar.Row], _ kind: TabKind, _ folder: Folder.ID?) {
            for row in rows {
                switch row {
                case .tab(let url, let title, let name):
                    guard !have.contains(url) else { continue }
                    let t = Tab(url: url, title: title, lazy: true)
                    (t.kind, t.homeURL, t.customTitle, t.folder, t.browser) = (kind, url, name, folder, self)
                    added.append(t)
                case .folder(let name, let inner): addFolder(name, inner, kind, folder)
                }
            }
        }
        func addFolder(_ name: String, _ rows: [ArcSidebar.Row], _ kind: TabKind, _ parent: Folder.ID?) {
            guard kind == .pinned else { return add(rows, kind, nil) }
            let f = Folder(name: name, open: false, parent: parent), before = added.count
            folders.append(f)
            add(rows, kind, f.id)
            if added.count == before { folders.removeAll { $0.id == f.id } } // everything in it was here already
        }
        add(arc.favorites, .favorite, nil)
        if arc.spaces.count == 1 { add(arc.spaces[0].rows, .pinned, nil) } else { for s in arc.spaces { addFolder(s.name, s.rows, .pinned, nil) } }
        tabs += added
        if extensionsOn { added.forEach(Extensions.shared.opened) }
        save()
        return added.count
    }

    private var openOrArchived: Set<URL> {
        Set(tabs.filter { !$0.isPrivate && !$0.agent }.flatMap { [$0.url, $0.homeURL].compactMap(\.self) }).union(archive.map(\.url))
    }

    /// Unpinned tabs, asleep: the ones used last under Today, the rest into the archive, whose search finds them.
    @discardableResult func importOpen(_ list: [ArcSidebar.Open], upTo limit: Int = 20) -> (tabs: Int, archived: Int) {
        var have = openOrArchived
        let fresh = list.filter { have.insert($0.url).inserted }
        let new = fresh.prefix(limit).map { o in
            let t = Tab(url: o.url, title: o.title, lazy: true)
            (t.customTitle, t.browser, t.windowID) = (o.name, self, id)
            return t
        }
        tabs += new
        if extensionsOn { new.forEach(Extensions.shared.opened) }
        let rest = fresh.dropFirst(limit).map { Archived(url: $0.url, title: $0.name ?? $0.title, date: $0.last ?? .now) }.prefix(max(0, Self.archiveLimit - archive.count))
        if !rest.isEmpty {
            archive = (archive + rest).sorted { $0.date > $1.date }
            write(archive, to: "archive.json")
        }
        save()
        return (new.count, rest.count)
    }

    /// A site that has its own Boost here keeps it. Returns how many were added.
    @discardableResult func importBoosts(_ new: [String: Boost]) -> Int {
        let fresh = new.filter { boosts[$0.key]?.isEmpty != false }
        for (host, boost) in fresh { boosts[host] = Boost(css: boost.css, js: boost.js, ideas: boosts[host]?.ideas) }
        if !fresh.isEmpty { saveBoosts() }
        return fresh.count
    }
}
