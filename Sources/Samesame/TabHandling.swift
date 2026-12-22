import SwiftUI

// Tabs under the hand: where a new one goes, several at once, dropping, the middle button.

extension Browser {
    /// Settings → Tabs: a new tab goes to the top, to the bottom, or after the one on screen.
    func place(for tab: Tab, _ where: String? = UserDefaults.standard.string(forKey: Prefs.newTabPlace)) -> Int {
        // Under the page it came from, after the ones already there.
        if let parent = tab.parent, let i = tabs.lastIndex(where: { $0.parent == parent || $0.id == parent }) { return i + 1 }
        switch `where` {
        case "bottom": return tabs.count
        case "after":
            guard let selected, selected.kind == .today, !selected.agent, !tab.agent else { return 0 }
            // Links opened one after another keep their order.
            if let opened, opened.from == selected.id, let i = tabs.firstIndex(where: { $0.id == opened.last }) { return i + 1 }
            return [selected, partner(of: selected)].compactMap { t in t?.kind == .today ? tabs.firstIndex { $0 === t } : nil }.max()! + 1
        default: return 0
        }
    }

    // MARK: Several at once

    /// A click on a tab in the sidebar: ⌘ adds it to the marked ones, ⇧ marks everything up to it.
    func click(_ tab: Tab, _ flags: NSEvent.ModifierFlags = NSEvent.modifierFlags) {
        if flags.contains(.command) {
            if marked.isEmpty, let selected, rows.contains(where: { $0 === selected }) { marked = [selected.id] }
            if marked.remove(tab.id) == nil { marked.insert(tab.id) }
        } else if flags.contains(.shift), let from = rows.firstIndex(where: { $0.id == selectedID }), let to = rows.firstIndex(where: { $0 === tab }) {
            marked = Set(rows[min(from, to)...max(from, to)].map(\.id))
        } else {
            marked = []
            selectedID = tab.id
        }
        if marked.count == 1, marked.first == selectedID { marked = [] }
    }

    /// Pinned tabs as the sidebar shows them: folders first, each with its own folders first.
    func pinnedRows(in folder: Folder.ID? = nil, closed: Bool) -> [Tab] {
        subfolders(of: folder).filter { closed || $0.open }.flatMap { pinnedRows(in: $0.id, closed: closed) } + pinned(in: folder)
    }

    /// What the sidebar shows, top to bottom: nothing out of sight gets marked.
    private var rows: [Tab] { favorites + pinnedRows(closed: false) + todayRows.map(\.tab) }

    /// Both sides of a split in one row go together.
    var markedTabs: [Tab] {
        ordered.filter { t in marked.contains(t.id) || splitPair(t).map { $0.1 === t && rowPartner($0.0) === t && marked.contains($0.0.id) } == true }
    }

    func closeMarked(remove: Bool = true) {
        let gone = markedTabs
        marked = []
        // The one on screen last, so that the next one is chosen once.
        for t in gone.filter({ !isActive($0) }) + gone.filter({ isActive($0) }) { close(t, remove: remove) }
    }

    /// The middle button over a tab closes it, as in every other browser.
    func middleClick(in window: NSWindow?) -> Bool {
        guard let b = store.windows.first(where: { $0.window != nil && $0.window === window }), let tab = b.tabs.first(where: { $0.id == b.pointed }) else { return false }
        b.close(tab)
        return true
    }

    func copyLinks(_ tabs: [Tab]) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(tabs.compactMap { $0.url.map(CleanLinks.shared)?.absoluteString }.joined(separator: "\n"), forType: .string)
    }
}

/// The menu of several marked tabs.
struct MarkedMenu: View {
    @Environment(Browser.self) private var browser

    var body: some View {
        let tabs = browser.markedTabs, keepable = tabs.filter { !$0.isPrivate }
        Button("Copy Links") { browser.copyLinks(tabs) }
        Button("Bookmark") { browser.bookmark(keepable) }
        Divider()
        Button("Add to Favorites") { put(keepable, .favorite) }
        Button("Pin") { put(keepable, .pinned) }
        if tabs.contains(where: { $0.kind != .today }) { Button("Unpin") { put(tabs, .today) } }
        Menu("Move to Folder") {
            ForEach(browser.folders.filter { $0.feed == nil }) { f in Button(browser.path(f)) { put(keepable, .pinned, f.id) } }
            if !browser.folders.isEmpty { Divider() }
            Button("New Folder") { put(keepable, .pinned, browser.newFolder()) }
        }
        Divider()
        Button("Close \(tabs.count) Tabs") { withAnimation(.snappy) { browser.closeMarked() } }
    }

    private func put(_ tabs: [Tab], _ kind: TabKind, _ folder: Folder.ID? = nil) {
        browser.marked = []
        withAnimation(.snappy) { for t in tabs { browser.move(t.id, before: nil, kind: kind, folder: folder) } }
    }
}

/// Takes tabs dragged from the sidebar (all marked ones together) and links from a page, and shows where they will land.
struct DropTabs: ViewModifier {
    enum Mark { case above, before, into }
    @Environment(Browser.self) private var browser
    let mark: Mark
    let perform: (UUID) -> Void
    @State private var over = false

    func body(content: Self.Content) -> some View {
        content
            .dropDestination(for: String.self) { items, _ in
                guard let ids = items.first.flatMap(browser.dropped) else { return false }
                withAnimation(.snappy) { ids.forEach(perform) }
                return true
            } isTargeted: { over = $0 }
            .overlay(alignment: mark == .above ? .top : .leading) {
                if over {
                    switch mark {
                    case .above: Capsule().fill(Color.accentColor).frame(height: 2).padding(.horizontal, 4).offset(y: -1)
                    case .before: Capsule().fill(Color.accentColor).frame(width: 2).padding(.vertical, 2).offset(x: -5)
                    case .into: RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.18)).allowsHitTesting(false)
                    }
                }
            }
    }
}

extension Browser {
    /// What a dropped text stands for: a tab, all marked ones if it is among them, or a link, which gets a tab.
    func dropped(_ text: String) -> [Tab.ID]? {
        if let id = UUID(uuidString: text) { return marked.contains(id) ? markedTabs.map(\.id) : [id] }
        guard let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)), ["http", "https"].contains(url.scheme), url.host() != nil else { return nil }
        let tab = Tab(url: url)
        add(tab, select: false)
        return [tab.id]
    }
}

/// Right click on Back or Forward: the pages there.
struct StepsMenu: View {
    let tab: Tab
    let back: Bool

    var body: some View {
        if tab.isLoaded {
            let list = tab.webView.backForwardList
            ForEach(Array((back ? list.backList.reversed() : list.forwardList).prefix(15).enumerated()), id: \.offset) { _, item in
                Button(item.title.flatMap { $0.isEmpty ? nil : $0 } ?? item.url.host() ?? item.url.absoluteString) { tab.webView.go(to: item) }
            }
        }
    }
}
