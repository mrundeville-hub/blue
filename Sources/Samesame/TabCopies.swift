import SwiftUI

// Copies of session.json, the one file all tabs and folders are in: at every start and every four hours.
// Settings → Tabs brings one back; a file with no tab that can be read is replaced by the newest by itself.

extension Browser.Session {
    private struct Loose: Decodable { let tabs: [Maybe<Browser.SavedTab>]; let selected: Int?; let folders: [Maybe<Folder>]?; let windows: [Maybe<Browser.SavedWindow>]? }

    /// Tabs name each other by place in the list, so those after one that couldn't be read move up.
    init(from decoder: any Decoder) throws {
        let l = try Loose(from: decoder)
        var place: [Int: Int] = [:]
        for (i, t) in l.tabs.enumerated() where t.value != nil { place[i] = place.count }
        tabs = l.tabs.compactMap(\.value)
        folders = l.folders?.compactMap(\.value)
        windows = l.windows?.compactMap(\.value)
        whole = tabs.count == l.tabs.count && folders?.count == l.folders?.count && windows?.count == l.windows?.count
        selected = l.selected
        guard !whole else { return }
        func now(_ i: Int?) -> Int? { i.flatMap { place[$0] } }
        selected = now(selected)
        for i in tabs.indices { (tabs[i].split, tabs[i].parent) = (now(tabs[i].split), now(tabs[i].parent)) }
        for i in (windows ?? []).indices { windows![i].selected = now(windows![i].selected) }
        // Out of a folder that is gone, into sight.
        let there = Set((folders ?? []).map(\.id))
        for i in tabs.indices { if let f = tabs[i].folder, !there.contains(f) { tabs[i].folder = nil } }
        for i in (folders ?? []).indices { if let f = folders![i].parent, !there.contains(f) { folders![i].parent = nil } }
    }
}

enum TabCopies {
    struct Copy: Identifiable { let file: URL, date: Date; var id: URL { file } }
    static let dir = Browser.dir.appending(path: "Tab Copies")

    private static func changed(_ file: URL) -> Date? { (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date }

    /// Newest first. A copy keeps the date of the file it is of: when those tabs were last so.
    static func all(_ dir: URL = dir) -> [Copy] {
        ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "json" }
            .compactMap { f in changed(f).map { Copy(file: f, date: $0) } }.sorted { $0.date > $1.date }
    }

    static func read(_ file: URL) -> Browser.Session? { (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(Browser.Session.self, from: $0) } }

    /// `after`: how much newer than the last copy the file has to be.
    static func keep(_ file: URL = Browser.dir.appending(path: "session.json"), in dir: URL = dir, after: TimeInterval = 0) {
        let old = all(dir), fm = FileManager.default
        guard let date = changed(file), date.timeIntervalSince(old.first?.date ?? .distantPast) > after, let s = read(file), s.whole, !s.tabs.isEmpty else { return }
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard (try? fm.copyItem(at: file, to: dir.appending(path: "\(Int(date.timeIntervalSince1970)).json"))) != nil else { return }
        let now = all(dir), stay = kept(now.map(\.date))
        for c in now where !stay.contains(c.date) { try? fm.removeItem(at: c.file) }
    }

    /// The last five, and the last one of each of the last 14 days there are any of.
    static func kept(_ dates: [Date], calendar: Calendar = .current) -> Set<Date> {
        let sorted = dates.sorted(by: >)
        var days: [Date] = [], stay = Set(sorted.prefix(5))
        for d in sorted where days.last != calendar.startOfDay(for: d) && days.count < 14 { days.append(calendar.startOfDay(for: d)); stay.insert(d) }
        return stay
    }
}

extension Browser {
    /// The session, or its newest copy when the file is there but no tab in it can be read.
    func lastSession() -> Session? {
        guard let dir = store.dir else { return nil }
        let file = dir.appending(path: "session.json"), copies = dir.appending(path: "Tab Copies"), last = TabCopies.read(file)
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        if let last, last.whole { TabCopies.keep(file, in: copies); return last }
        let safe = Kept.setAside(file)
        store.files["session.json"] = safe ? .damaged : .locked
        if let last, !last.tabs.isEmpty { return last } // newer than any copy
        guard let s = TabCopies.all(copies).lazy.compactMap({ TabCopies.read($0.file) }).first(where: { !$0.tabs.isEmpty }) else { return nil }
        Task { try? await Task.sleep(for: .seconds(2)); show(L("The file with your tabs was damaged, so they came from the last copy")) }
        return s
    }

    /// Adds what is missing; nothing open is closed or moved. Returns how many tabs came back.
    @discardableResult func bringBack(_ s: Session) -> Int {
        for f in s.folders ?? [] where !folders.contains(where: { $0.id == f.id }) { folders.append(f) }
        var added = 0
        let all = s.tabs.map { t -> Tab in
            let place = t.home ?? t.url, profile = t.profile.flatMap { id in profiles.contains { $0.id == id } ? id : nil }
            if let here = tabs.first(where: { !$0.isPrivate && !$0.agent && $0.profile == profile && ($0.homeURL ?? $0.url) == place }) { return here }
            let tab = Tab(url: t.url, title: t.title, lazy: true, profile: profile)
            (tab.kind, tab.homeURL, tab.folder, tab.customTitle, tab.collapsed) = (t.kind ?? .today, t.home, t.folder, t.name, t.collapsed ?? false)
            (tab.windowID, tab.browser) = (id, self)
            tabs.append(tab)
            added += 1
            return tab
        }
        for (t, tab) in zip(s.tabs, all) {
            if let i = t.parent, all.indices.contains(i), tab.parent == nil, all[i] !== tab, !nested(in: tab).contains(where: { $0 === all[i] }) { tab.parent = all[i].id }
        }
        save()
        return added
    }
}

struct TabCopiesSection: View {
    private struct Row: Identifiable { let copy: TabCopies.Copy, tabs: Int, folders: Int; var id: URL { copy.id } }
    @Environment(Browser.self) private var browser
    @State private var rows: [Row] = []

    var body: some View {
        Section {
            if rows.isEmpty { Text("The first copy is made at the next start.").foregroundStyle(.secondary) }
            ForEach(rows) { r in
                LabeledContent {
                    Button("Bring Back") {
                        guard let s = TabCopies.read(r.copy.file) else { return }
                        let n = browser.store.front.bringBack(s)
                        browser.store.front.show(n == 0 ? L("All of these tabs are here already") : L("Tabs brought back: \(n)"))
                    }
                } label: {
                    Named(r.copy.date.formatted(.dateTime.weekday(.wide).day().month(.wide).hour().minute()),
                          r.folders == 0 ? L("Tabs: \(r.tabs)") : L("Tabs: \(r.tabs), folders: \(r.folders)"))
                }
            }
        } header: { Text("Copies of Your Tabs") } footer: {
            Text("Made at every start and every four hours, kept for two weeks on this Mac. Bringing one back adds the tabs that are missing and closes nothing.").font(.caption).foregroundStyle(.secondary)
        }
        .task { rows = TabCopies.all().compactMap { c in TabCopies.read(c.file).map { Row(copy: c, tabs: $0.tabs.count, folders: $0.folders?.count ?? 0) } } }
    }
}
