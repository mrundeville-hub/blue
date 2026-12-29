import SwiftUI
import UniformTypeIdentifiers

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
            return panes(selected).compactMap { t in t.kind == .today ? tabs.firstIndex { $0 === t } : nil }.max()! + 1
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

    /// The tabs of a split in one row go together.
    var markedTabs: [Tab] {
        ordered.filter { t in marked.contains(t.id) || row(t).contains { marked.contains($0.id) } }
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
                    case .above: DropLine().offset(y: -1)
                    case .before: DropLine(across: true).offset(x: -6)
                    case .into: RoundedRectangle(cornerRadius: 8).fill(.primary.opacity(0.14)).strokeBorder(.primary.opacity(0.75), lineWidth: 1.5).allowsHitTesting(false)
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

/// The gap a dropped tab goes into. Not in the accent colour: on a window of that colour it can't be seen.
struct DropLine: View {
    /// Between tabs standing in a row, not under each other.
    var across = false
    var body: some View {
        let ring = Circle().strokeBorder(.primary, lineWidth: 2).frame(width: 8, height: 8)
        Group {
            if across { VStack(spacing: 0) { ring; Capsule().fill(.primary).frame(width: 3) }.padding(.top, -6) }
            else { HStack(spacing: 0) { ring; Capsule().fill(.primary).frame(height: 3) }.frame(height: 3) }
        }
        .allowsHitTesting(false)
    }
}

/// A tab held over a tab's row goes between the rows, above or below. Held still over the middle for a moment, the two will open side by side:
/// a tab on its way to another place never does that by accident.
struct DropOnTab: ViewModifier {
    enum Place { case before, beside, after }
    static let moment = Duration.milliseconds(450)
    @Environment(Browser.self) private var browser
    let tab: Tab
    /// Tabs standing in a row, not under each other.
    var across = false
    @State private var size = CGSize.zero
    @State private var place: Place?
    @State private var wait: Task<Void, Never>?

    static func place(_ part: CGFloat, joins: Bool) -> Place { joins && (0.12...0.88).contains(part) ? .beside : part < 0.5 ? .before : .after }
    static func waits(_ part: CGFloat) -> Bool { (0.2...0.8).contains(part) }

    private func held(_ at: CGPoint, _ dragged: String?) {
        let part = across ? at.x / max(size.width, 1) : at.y / max(size.height, 1)
        let joins = dragged.flatMap(UUID.init).map { browser.canJoin($0, tab) } ?? (tab.kind != .favorite && browser.panes(tab).count < Split.most)
        place = Self.place(part, joins: joins && place == .beside)
        if place == .beside || !joins || !Self.waits(part) { stopWaiting() } else if wait == nil {
            wait = Task {
                try? await Task.sleep(for: Self.moment)
                guard !Task.isCancelled else { return }
                place = .beside
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            }
        }
    }

    private func stopWaiting() { wait?.cancel(); wait = nil }

    func body(content: Self.Content) -> some View {
        content
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
            .onDrop(of: [.utf8PlainText, .plainText], delegate: Held(place: $place, held: held, leave: stopWaiting) { text, place in
                guard let ids = browser.dropped(text) else { return false }
                withAnimation(.snappy) { browser.drop(ids, place, tab) }
                return true
            })
            .overlay(alignment: across ? (place == .after ? .trailing : .leading) : (place == .after ? .bottom : .top)) {
                // In the middle of the gap from either side of it.
                if let place, place != .beside { DropLine(across: across).offset(x: across ? place == .after ? 6 : -6 : 0, y: across ? 0 : place == .after ? 2.5 : -2.5) }
            }
            .overlay { if place == .beside { DropBeside(short: across) } }
            .zIndex(place == nil ? 0 : 1)
    }

    private struct Held: DropDelegate {
        @Binding var place: Place?
        let held: (CGPoint, String?) -> Void, leave: () -> Void
        let drop: (String, Place) -> Bool
        /// What is held, known before it is let go.
        private var text: String? { NSPasteboard(name: .drag).string(forType: .string) }
        func dropEntered(info: DropInfo) { place = nil; held(info.location, text) }
        func dropUpdated(info: DropInfo) -> DropProposal? { if place != nil { held(info.location, text) }; return nil } // comes once more after the drop
        func dropExited(info: DropInfo) { leave(); place = nil }
        /// It lands where the mark was.
        func performDrop(info: DropInfo) -> Bool {
            defer { leave(); place = nil }
            guard let text, let place else { return false }
            return drop(text, place)
        }
    }
}

/// Over the row of a tab that another will open beside.
struct DropBeside: View {
    var short = false
    var body: some View {
        RoundedRectangle(cornerRadius: 8).fill(.primary.opacity(0.14)).strokeBorder(.primary, lineWidth: 2)
            .overlay(alignment: .trailing) {
                HStack(spacing: 4) { Icon("square-split-horizontal", size: 12); if !short { Text("Side by side") } }
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(.background)
                    .padding(.horizontal, 6).frame(height: 18).background(.primary, in: .rect(cornerRadius: 5)).padding(.trailing, 4)
            }
            .allowsHitTesting(false)
    }
}

extension Browser {
    /// A tab without a split of its own, where there is a place left: nobody is pushed out. What is dropped on a favorite becomes one.
    func canJoin(_ id: Tab.ID, _ tab: Tab) -> Bool {
        guard id != tab.id, tab.kind != .favorite, panes(tab).count < Split.most, !marked.contains(id) || markedTabs.count < 2 else { return false }
        guard let other = tabs.first(where: { $0.id == id }) else { return true } // a link: its tab is yet to come
        return split(of: other.id) == nil && (!other.isPrivate || tab.kind == .today)
    }

    func drop(_ ids: [Tab.ID], _ place: DropOnTab.Place, _ tab: Tab) {
        if place == .beside, ids.count == 1, canJoin(ids[0], tab) { return join(ids[0], tab) }
        let target = place == .before ? tab.id : rowAfter(tab)?.id
        for id in ids where id != tab.id { move(id, before: target, kind: tab.kind, folder: tab.folder) }
    }

    /// The dropped tab opens on the right and moves into the same row.
    func join(_ id: Tab.ID, _ tab: Tab, after: Tab? = nil) {
        move(id, before: rowAfter(row(tab).first ?? tab)?.id, kind: tab.kind, folder: tab.folder)
        guard let other = tabs.first(where: { $0.id == id }) else { return }
        other.parent = tab.parent
        split(after ?? row(tab).last!, with: other, left: false) // dropped on a row it comes last: the row stands for all of them
        selectedID = tab.id
    }

    /// The row under this one in the same section.
    private func rowAfter(_ tab: Tab) -> Tab? {
        let list = tab.kind == .today ? todayRows.map(\.tab) : sidebarRows(tab.kind == .favorite ? favorites : pinned(in: tab.folder))
        return list.firstIndex { $0 === tab }.flatMap { $0 + 1 < list.count ? list[$0 + 1] : nil }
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
