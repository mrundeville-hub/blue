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
        static func == (a: Self, b: Self) -> Bool { a.favorites == b.favorites && a.spaces.map(\.name) == b.spaces.map(\.name) && a.spaces.map(\.rows) == b.spaces.map(\.rows) }
    }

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
        func rows(in id: String) -> [Row] {
            guard seen.insert(id).inserted else { return [] }
            var children = (items[id]?["childrenIds"] as? [String] ?? []).filter { items[$0] != nil }
            if children.isEmpty { children = under[id] ?? [] }
            return children.flatMap { child -> [Row] in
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
        func isOurs(_ mark: Any?) -> Bool {
            let custom = ((mark as? Object)?["custom"] as? Object)?["_0"] as? Object
            return custom?["directoryBasename"] as? String ?? "Default" == profile
        }
        var out = Contents()
        for (mark, id) in pairs(main["topAppsContainerIDs"]) where isOurs(mark) { if let id = id as? String { out.favorites += rows(in: id) } }
        for (n, space) in pairs(main["spaces"]).compactMap({ $0.1 as? Object }).enumerated() where isOurs(space["profile"]) {
            // ["pinned", id, …], or in newer files [{"pinned": {}}, id, …]
            guard let id = (pairs(space["containerIDs"]) + pairs(space["newContainerIDs"]))
                .first(where: { $0.0 as? String == "pinned" || ($0.0 as? Object)?["pinned"] != nil })?.1 as? String else { continue }
            let found = rows(in: id)
            if !found.isEmpty { out.spaces.append((space["title"] as? String ?? L("Space \(n + 1)"), found)) }
        }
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
    @discardableResult func importSidebar(_ arc: ArcSidebar.Contents) -> Int {
        let have = Set(tabs.filter { $0.kind != .today }.compactMap { $0.homeURL ?? $0.url })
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

    /// A site that has its own Boost here keeps it. Returns how many were added.
    @discardableResult func importBoosts(_ new: [String: Boost]) -> Int {
        let fresh = new.filter { boosts[$0.key]?.isEmpty != false }
        for (host, boost) in fresh { boosts[host] = Boost(css: boost.css, js: boost.js, ideas: boosts[host]?.ideas) }
        if !fresh.isEmpty { saveBoosts() }
        return fresh.count
    }
}
