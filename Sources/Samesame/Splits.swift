import SwiftUI

// Split View: up to three tabs side by side, in one row of the sidebar. Pages, a chat (samesame://chat/…) and notes
// (samesame://note/…, Notes.swift) stand in it alike. It stays until the user closes it or takes it apart.

struct Split: Identifiable, Equatable {
    static let most = 3
    /// A page narrower than this is a phone's.
    static let least: CGFloat = 320
    var id = UUID()
    /// From left to right, two at least.
    var tabs: [Tab.ID]
    /// In the row, but not on screen.
    var away: Set<Tab.ID> = []
}

extension Tab {
    static func chatURL(_ id: UUID = UUID()) -> URL { URL(string: "samesame://chat/\(id.uuidString)")! }
    static func noteURL(_ id: UUID = UUID()) -> URL { URL(string: "samesame://note/\(id.uuidString)")! }
    private func inside(_ host: String) -> UUID? { isInternal && url?.host() == host ? url.flatMap { UUID(uuidString: $0.lastPathComponent) } : nil }
    /// The conversation or the note this tab shows.
    var chatID: UUID? { inside("chat") }
    var noteID: UUID? { inside("note") }

    /// What a crowded row calls it: "YouTube", "Gmail", "Notion".
    var shortName: String {
        if let customTitle { return customTitle }
        if chatID != nil { return L("Chat") }
        guard !isInternal, let host = url?.host() else { return displayTitle }
        return Self.siteName(title, host: host)
    }

    /// The site's name as its title writes it, else from the address.
    nonisolated static func siteName(_ title: String, host: String) -> String {
        let site = registrable(host), own = host.dropLast(site.count).split(separator: ".").last.map(String.init) ?? ""
        let known = ["mail.google.com": "Gmail", "youtube.com": "YouTube", "github.com": "GitHub", "docs.google.com": "Docs"]
        if let name = known[host] ?? known[site] { return name }
        // Many products under one name: which one matters more.
        let name = String(site.split(separator: ".").first ?? "")
        if ["google", "yandex", "apple", "microsoft", "live", "office"].contains(name), own.count > 2, own != "www" { return own.capitalized }
        let rest = tidy(title, host: host)
        if rest != title, let r = title.range(of: rest) {
            let cut = (title[..<r.lowerBound] + title[r.upperBound...]).trimmingCharacters(in: CharacterSet(charactersIn: " -|–—·"))
            if !cut.isEmpty { return cut }
        }
        return name.prefix(1).uppercased() + name.dropFirst()
    }
}

extension Browser {
    var splits: [Split] { get { store.splits } set { store.splits = newValue } }

    func split(of id: Tab.ID) -> Split? { splits.first { $0.tabs.contains(id) } }

    /// Everything in this tab's split from left to right; a tab without one is alone. (That one doesn't read all tabs: every row asks.)
    func panes(_ tab: Tab) -> [Tab] {
        guard let s = split(of: tab.id) else { return [tab] }
        return s.tabs.compactMap { id in tabs.first { $0.id == id } }
    }

    /// Those of them on screen.
    func shown(_ tab: Tab) -> [Tab] {
        guard let s = split(of: tab.id) else { return [tab] }
        return panes(tab).filter { !s.away.contains($0.id) }
    }

    /// Another tab of its split, one on screen first.
    func partner(of tab: Tab) -> Tab? { split(of: tab.id) == nil ? nil : (shown(tab) + panes(tab)).first { $0 !== tab } }

    func isAway(_ tab: Tab) -> Bool { split(of: tab.id)?.away.contains(tab.id) == true }

    // MARK: Rows

    private func inSameSection(_ a: Tab, _ b: Tab) -> Bool { a.kind == b.kind && a.agent == b.agent }

    /// What this tab's row names: the split's tabs of one section share the first one's.
    func row(_ tab: Tab) -> [Tab] { panes(tab).filter { inSameSection($0, tab) } }

    func sidebarRows(_ list: [Tab]) -> [Tab] { list.filter { t in split(of: t.id) == nil || row(t).first === t } }

    /// Two have room for their titles, three only for the sites; two pages of one site are told apart by their titles.
    func names(_ row: [Tab]) -> [String] {
        guard row.count > 2 else { return row.map { $0.chatID == nil ? $0.displayTitle : $0.shortName } }
        let short = row.map(\.shortName)
        return zip(row, short).map { t, s in short.filter { $0 == s }.count > 1 ? t.displayTitle : s }
    }

    // MARK: Putting together

    /// The width the panes of this tab have between them; nothing on screen yet: enough.
    private func room(_ tab: Tab) -> CGFloat {
        if contentWidth > 0 { return contentWidth }
        return tab.isLoaded && tab.webView.bounds.width > 0 ? tab.webView.bounds.width * CGFloat(shown(tab).count) : .infinity
    }

    /// Whether one more fits beside this tab.
    func hasRoom(_ tab: Tab) -> Bool { panes(tab).count < Split.most && room(tab) >= Split.least * 2 }

    /// `b` comes to the right of `a`, or to the left; nil: as the two stand in the sidebar.
    func split(_ a: Tab, with b: Tab, left: Bool? = nil) {
        guard a !== b else { return }
        if split(of: a.id)?.tabs.contains(b.id) == true { return bringBack(b) }
        guard panes(a).count < Split.most else { return show(L("Split View holds three at most")) }
        detach(b)
        take(over: b)
        if let i = splits.firstIndex(where: { $0.tabs.contains(a.id) }), let at = splits[i].tabs.firstIndex(of: a.id) {
            splits[i].tabs.insert(b.id, at: left == true ? at : at + 1)
        } else {
            let order = ordered, first = left ?? ((order.firstIndex { $0 === b } ?? 0) < (order.firstIndex { $0 === a } ?? 0))
            splits.append(Split(tabs: first ? [b.id, a.id] : [a.id, b.id]))
        }
        makeRoom(for: [a, b])
        b.loadIfNeeded()
        save()
    }

    /// `new` opens at the right of this tab, in its row where it can be.
    func put(_ new: Tab, beside tab: Tab) {
        if tab.kind == .today, !tab.agent { join(new.id, tab, after: tab) } else { split(tab, with: new, left: false) }
    }

    /// A chat or a note beside the page on screen.
    func open(_ url: URL, _ title: String, beside tab: Tab?) {
        let new = Tab(url: url, title: title, lazy: true)
        add(new, select: tab == nil)
        guard let tab else { return }
        put(new, beside: tab)
        selectedID = new.id
    }

    /// In a window too narrow for all of them the ones used longest ago step aside.
    private func makeRoom(for keep: [Tab]) {
        let width = room(keep[0])
        while case let on = shown(keep[0]), on.count > 2, CGFloat(on.count) * Split.least > width,
              let old = on.filter({ t in !keep.contains { $0 === t } }).min(by: { $0.lastActive < $1.lastActive }),
              let i = splits.firstIndex(where: { $0.tabs.contains(old.id) }) { splits[i].away.insert(old.id) }
    }

    func bringBack(_ tab: Tab) {
        guard let i = splits.firstIndex(where: { $0.tabs.contains(tab.id) }), splits[i].away.remove(tab.id) != nil else { return }
        makeRoom(for: [tab])
        tab.loadIfNeeded()
        save()
    }

    /// "Minimize": it stays in the row, pale; a click there brings it back.
    func putAside(_ tab: Tab) {
        guard let next = shown(tab).first(where: { $0 !== tab }), let i = splits.firstIndex(where: { $0.tabs.contains(tab.id) }) else { return }
        if selectedID == tab.id { selectedID = next.id }
        splits[i].away.insert(tab.id)
        save()
    }

    /// The two change places.
    func swap(_ a: Tab, _ b: Tab) {
        guard let i = splits.firstIndex(where: { $0.tabs.contains(a.id) }), let x = splits[i].tabs.firstIndex(of: a.id), let y = splits[i].tabs.firstIndex(of: b.id) else { return }
        splits[i].tabs.swapAt(x, y)
        for t in [a, b] where isAway(t) { bringBack(t) }
        save()
    }

    // MARK: Taking apart

    /// Out of its split; one left alone is a tab like any other.
    func detach(_ tab: Tab) {
        guard let i = splits.firstIndex(where: { $0.tabs.contains(tab.id) }) else { return }
        splits[i].tabs.removeAll { $0 == tab.id }
        splits[i].away.remove(tab.id)
        if splits[i].tabs.count < 2 { splits.remove(at: i) } else if splits[i].away.count == splits[i].tabs.count { splits[i].away = [] }
        save()
    }

    func unsplit(_ tab: Tab) {
        guard let s = split(of: tab.id) else { return }
        splits.removeAll { $0.id == s.id }
        save()
    }

    /// The row's ✕: all of it, and ⇧⌘T brings all of it back. The one on screen goes last, so that the next tab is chosen once.
    func closeRow(_ tab: Tab) {
        let all = row(tab), group = all.count > 1 ? UUID() : nil
        for t in all.filter({ $0.id != selectedID }) + all.filter({ $0.id == selectedID }) {
            t.leave { [weak self] ok in if ok { self?.shut(t, remove: true, group: group.map { ($0, all.firstIndex { $0 === t } ?? 0) }) } }
        }
    }

    // MARK: Asking for one

    /// The header's "+" and ⌃⌘\ on a tab without a split: pick what opens beside.
    func addBeside(_ tab: Tab) {
        selectedID = tab.id
        guard panes(tab).count < Split.most else { return show(L("Split View holds three at most")) }
        guard hasRoom(tab) else { return show(L("Window is too narrow for Split View")) }
        commandBar = .split
    }

    /// ⌃⌘\ and the menu: pick what opens beside this page, or take a split apart.
    func toggleSplit(_ tab: Tab? = nil) {
        guard let tab = tab ?? selected else { return }
        if split(of: tab.id) == nil { return addBeside(tab) }
        selectedID = tab.id
        unsplit(tab)
    }

    /// What "Open beside" offers before anything is typed: the other tabs, last used first.
    var splitCandidates: [Tab] {
        let mine = selected.map(panes) ?? [], order = recentOrder
        return here.filter { t in !mine.contains { $0 === t } }.enumerated()
            .sorted { (order[$0.element.id] ?? 1000 + $0.offset) < (order[$1.element.id] ?? 1000 + $1.offset) }.prefix(6).map(\.element)
    }

    /// A link beside its page. The page's next one takes its place, with Back to the one before.
    func openBeside(_ url: URL, tab: Tab) {
        if let there = panes(tab).first(where: { $0.besideOf == tab.id }), there.isLoaded, there.profile == (tab.rule(for: url)?.profile ?? tab.profile) {
            bringBack(there)
            return there.load(url)
        }
        let new = tab.linked(url)
        guard hasRoom(tab) else {
            tab.nest(new)
            add(new, select: true)
            return show(panes(tab).count < Split.most ? L("Window is too narrow for Split View") : L("Split View holds three at most"))
        }
        new.besideOf = tab.id
        add(new, select: false)
        put(new, beside: tab)
    }

    // MARK: Over a restart

    func restoreSplits(_ saved: [SavedTab], _ tabs: [Tab]) {
        var groups: [UUID: [(at: Int, tab: Tab, away: Bool)]] = [:], order: [UUID] = []
        for (s, t) in zip(saved, tabs) {
            guard let g = s.group else { continue }
            if groups[g] == nil { order.append(g) }
            groups[g, default: []].append((s.pane ?? 0, t, s.away == true))
        }
        for g in order {
            let all = groups[g]!.sorted { $0.at < $1.at }.prefix(Split.most)
            guard all.count > 1 else { continue }
            splits.append(Split(id: g, tabs: all.map(\.tab.id), away: all.allSatisfy(\.away) ? [] : Set(all.filter(\.away).map(\.tab.id))))
        }
        // Before 0.2.62 two tabs named each other, and one of them its side.
        for (i, s) in saved.enumerated() {
            guard let j = s.split, i != j, tabs.indices.contains(j), split(of: tabs[i].id) == nil, split(of: tabs[j].id) == nil else { continue }
            let first = s.left == true ? i : saved[j].left == true ? j : min(i, j)
            splits.append(Split(tabs: [tabs[first].id, tabs[first == i ? j : i].id]))
        }
    }
}

// MARK: A tab held over a pane

extension Browser {
    /// A tab dragged from the sidebar, or a pane by its name.
    private func held(_ text: String?, over tab: Tab) -> Tab? {
        text.flatMap(UUID.init).flatMap { id in tabs.first { $0.id == id && $0 !== tab } }
    }

    enum Holding { case tab(Tab), itself, other }
    func holding(_ text: String?, over tab: Tab) -> Holding { text == tab.id.uuidString ? .itself : held(text, over: tab).map(Holding.tab) ?? .other }

    /// It lands on the side it is held over; one of the same split changes places. False: there is no room.
    func hold(_ other: Tab, over tab: Tab, left: Bool) -> Bool {
        let own = split(of: tab.id)?.tabs.contains(other.id) == true
        guard own || panes(tab).count < Split.most else { return false }
        let place = Landing(tab: tab.id, left: own ? nil : left)
        if dropBeside != place { dropBeside = place }
        return true
    }

    /// AppKit's side of it, for a page and for a note's text; nil: what is dragged isn't a tab.
    func dragged(_ info: any NSDraggingInfo, over tab: Tab, in view: NSView) -> NSDragOperation? {
        switch holding(info.draggingPasteboard.string(forType: .string), over: tab) {
        case .tab(let other): hold(other, over: tab, left: view.convert(info.draggingLocation, from: nil).x < view.bounds.midX) ? .copy : []
        case .itself: [] // dragged by its name and let go over itself: nothing, and no text for the page
        case .other: nil
        }
    }
    func dropped(_ info: any NSDraggingInfo, on tab: Tab) -> Bool? {
        switch holding(info.draggingPasteboard.string(forType: .string), over: tab) {
        case .tab(let other):
            guard dropBeside != nil else { return false }
            land(other, on: tab)
            return true
        case .itself: return false
        case .other: return nil
        }
    }

    func land(_ other: Tab, on tab: Tab) {
        let left = dropBeside?.left
        dropBeside = nil
        selectedID = tab.id
        withAnimation(.snappy) { if split(of: tab.id)?.tabs.contains(other.id) == true { swap(tab, other) } else { split(tab, with: other, left: left) } }
    }
}

/// The same for panes that aren't web views.
struct DropOnPane: ViewModifier, DropDelegate {
    let browser: Browser, tab: Tab
    @State private var width: CGFloat = 0

    private var other: Tab? {
        if case .tab(let t) = browser.holding(NSPasteboard(name: .drag).string(forType: .string), over: tab) { t } else { nil }
    }

    func body(content: Self.Content) -> some View {
        content.onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .onDrop(of: [.utf8PlainText, .plainText], delegate: self)
    }
    func validateDrop(info: DropInfo) -> Bool { other != nil }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: other.map { browser.hold($0, over: tab, left: info.location.x < width / 2) } == true ? .copy : .forbidden) }
    func dropExited(info: DropInfo) { browser.dropBeside = nil }
    func performDrop(info: DropInfo) -> Bool {
        guard let other, browser.dropBeside != nil else { return false }
        browser.land(other, on: tab)
        return true
    }
}

// MARK: The bar over a pane

/// The last buttons of a pane's bar: add, separate, minimize, close.
struct PaneTools: View {
    @Environment(Browser.self) private var browser
    let tab: Tab, fg: Color
    /// A narrow pane keeps the ones used most; the rest is in the row's menu.
    let narrow: Bool

    static func count(_ panes: Int, narrow: Bool) -> Int { panes == 1 ? 1 : (panes < Split.most ? 1 : 0) + (narrow ? 2 : 3) }

    var body: some View {
        let count = browser.panes(tab).count
        if count == 1 {
            BarButton(icon: "square-split-horizontal", help: Shortcuts.shared.tip(.split), fg: fg) { browser.addBeside(tab) }
        } else {
            if count < Split.most { BarButton(icon: "plus", help: L("Add to Split View"), fg: fg) { browser.addBeside(tab) } }
            if !narrow { BarButton(icon: "arrow-square-out", help: L("Separate from Split View"), fg: fg) { browser.selectedID = tab.id; browser.detach(tab) } }
            BarButton(icon: "minus", help: L("Minimize"), fg: fg) { browser.putAside(tab) }.disabled(browser.shown(tab).count < 2)
            BarButton(icon: "x", help: L("Close this pane"), fg: fg) { browser.close(tab, remove: tab.isInternal) }
        }
    }
}

/// Over a chat or a note: its own few buttons where a page has Back and Forward, its name, and the pane's buttons.
struct PaneBar<Tools: View, Name: View>: View {
    @Environment(Browser.self) private var browser
    let tab: Tab
    let click: () -> Void
    @ViewBuilder let tools: Tools
    @ViewBuilder let name: Name
    @State private var width: CGFloat = 0
    @AppStorage("sidebarRight") private var sidebarRight = false
    @AppStorage("tabsOnTop") private var onTop = false

    var body: some View {
        let panes = browser.panes(tab).count, narrow = panes > 1 && width < AddressBar.narrow
        HStack(spacing: 4) {
            HStack(spacing: 4) { tools }.padding(.leading, sidebarRight && !onTop && browser.showSidebar ? 57 : -7)
            name.lineLimit(1).frame(maxWidth: .infinity).frame(height: 28)
                .overlay { HalfHandle(id: tab.id, name: tab.displayTitle, click: click) }
            HStack(spacing: 4) { PaneTools(tab: tab, fg: .primary, narrow: narrow) }.padding(.trailing, -7)
        }
        .font(.system(size: 14, weight: .semibold)).foregroundStyle(.primary.opacity(0.85))
        .opacity(panes > 1 && browser.selectedID != tab.id ? AddressBar.resting : 1)
        .padding(.horizontal, 14).frame(height: AddressBar.height)
        .background(Color(nsColor: .windowBackgroundColor))
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
}
