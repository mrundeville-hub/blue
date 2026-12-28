import SwiftUI
import Network

// Several windows over one browser. Favorites, pinned tabs, folders, agents, history and downloads are the same in all
// of them; Today's tabs, the page on screen, the panels and the chat are each window's own. A page is on screen in one
// window at a time (it is one web view): choosing it elsewhere brings that window forward.

/// What every window shares. Each `Browser` (one window) reads and writes it through properties of the same names.
@Observable @MainActor
final class Store {
    let persist: Bool
    /// Where its data is; nil = nowhere.
    let dir: URL?
    /// How the files in it were read.
    @ObservationIgnored var files: [String: Kept.State] = [:]
    var splits: [Split] = []
    /// The page in the card over a tab (PeekView): it waits there while another tab is on screen.
    var peeks: [Tab.ID: Tab] = [:] { didSet { lookWhoShares() } }
    /// Conversations in tabs of their own (samesame://chat/…).
    var paneChats: [UUID: ChatSession] = [:]
    @ObservationIgnored var notes: [UUID: Note] = [:]
    var tabs: [Tab] = [] { didSet { if sharesScreen { lookWhoShares() } } }
    /// Something private in the window is out of sight (Concealed.swift): the user's own switch, and a page that shares the screen.
    var hidesByHand = false
    /// A little window has the keys: the browser is a little darker behind it.
    var littleInFront = false
    var sharesScreen = false
    var folders: [Folder] = []
    var profiles: [Profile] = []
    var linkRules: [LinkRule] = []
    var downloads: [DownloadItem] = []
    var boosts: [String: Boost] = [:]
    var archive: [Archived] = []
    var bookmarks: [Importer.Bookmark] = []
    var watches: [Watch] = []
    var historyVersion = 0
    var feedTrouble: [Folder.ID: String] = [:]
    @ObservationIgnored var feedsRead: [Folder.ID: Date] = [:]
    var siteVersion = 0
    var tasks: [ChatSession] = []
    var agentVisits: [AgentVisit] = []
    var agentsWorking = false
    var agentApprovals: [ChatSession.Approval] = []
    /// The journal page follows it.
    var journalVersion = 0
    var handoffs: [Handoff] = []
    /// The main window first; it stays when closed, with its tabs.
    var windows: [Browser] = []
    /// The window used last: menus, agents and links from other apps mean this one.
    var frontID: UUID?
    var front: Browser { windows.first { $0.id == frontID } ?? windows[0] }

    @ObservationIgnored lazy var historyStore = HistoryStore(path: dir?.appending(path: "history.db").path ?? ":memory:")
    /// A damaged file isn't put aside like the other lists: a copy would outlive the days and the clearing this one is under.
    @ObservationIgnored lazy var drafts: [Draft] = dir.flatMap { try? Data(contentsOf: $0.appending(path: Drafts.file)) }.flatMap([Draft].read)?.0 ?? []
    @ObservationIgnored var agentsRest: Task<Void, Never>?
    @ObservationIgnored var unclaimed: [Tab.ID: Handoff] = [:]
    var agentAllowedHosts: Set<String> = [] { didSet { if persist { UserDefaults.standard.set(agentAllowedHosts.sorted(), forKey: "agentAlways") } } }
    var agentNever: Set<String> = [] { didSet { if persist { UserDefaults.standard.set(agentNever.sorted(), forKey: "agentNever") } } }
    @ObservationIgnored var closed: [(url: URL, title: String, profile: Profile.ID?, group: (UUID, Int)?)] = []
    @ObservationIgnored var network: NWPathMonitor?
    /// SwiftUI's way to open a window, handed over by the first one on screen; nil = the main window.
    @ObservationIgnored var openWindow: ((UUID?) -> Void)?
    @ObservationIgnored var quitting = false

    init(persist: Bool, dir: URL? = nil) {
        self.persist = persist
        self.dir = dir ?? (persist ? Browser.dir : nil)
        guard persist else { return }
        agentAllowedHosts = Set(UserDefaults.standard.stringArray(forKey: "agentAlways") ?? [])
        agentNever = Set(UserDefaults.standard.stringArray(forKey: "agentNever") ?? [])
    }
}

extension Browser {
    var tabs: [Tab] { get { store.tabs } set { store.tabs = newValue } }
    var folders: [Folder] { get { store.folders } set { store.folders = newValue } }
    var profiles: [Profile] { get { store.profiles } set { store.profiles = newValue } }
    var downloads: [DownloadItem] { get { store.downloads } set { store.downloads = newValue } }
    var boosts: [String: Boost] { get { store.boosts } set { store.boosts = newValue } }
    var archive: [Archived] { get { store.archive } set { store.archive = newValue } }
    /// SQLite; tests get an in-memory one. `historyVersion` ticks on every change so the History page refreshes.
    var historyStore: HistoryStore { store.historyStore }
    var historyVersion: Int { get { store.historyVersion } set { store.historyVersion = newValue } }
    /// Ticks when a per-site switch changes (they live in UserDefaults).
    var siteVersion: Int { get { store.siteVersion } set { store.siteVersion = newValue } }
    /// Conversations going on or done out of sight, newest first.
    var tasks: [ChatSession] { get { store.tasks } set { store.tasks = newValue } }
    /// Pages agents had open lately, and whether one is busy right now (AgentWork.swift).
    var agentVisits: [AgentVisit] { get { store.agentVisits } set { store.agentVisits = newValue } }
    var agentsWorking: Bool { get { store.agentsWorking } set { store.agentsWorking = newValue } }
    /// Agents' actions waiting for the user's OK, oldest first: the card at the bottom of the window shows one at a time.
    var agentApprovals: [ChatSession.Approval] { get { store.agentApprovals } set { store.agentApprovals = newValue } }
    /// Pages agents handed to the user (Handoff.swift).
    var handoffs: [Handoff] { get { store.handoffs } set { store.handoffs = newValue } }
    /// Pages Blue looks at by itself (Watching.swift).
    var watches: [Watch] { get { store.watches } set { store.watches = newValue; write(newValue, to: "watches.json") } }
    var persist: Bool { store.persist }

    var isMain: Bool { id == nil }
    var isFront: Bool { store.front === self }

    /// On screen in some window.
    func isShown(_ tab: Tab) -> Bool { store.windows.contains { $0.isActive(tab) } && !isAway(tab) }

    /// The other window a tab has to be looked at in: it is on screen there, or is one of its own.
    func otherWindow(for tab: Tab) -> Browser? {
        store.windows.first { $0 !== self && $0.isActive(tab) && $0.isOpen } ?? (tab.kind == .today && !tab.agent && tab.windowID != id ? store.windows.first { $0.id == tab.windowID } : nil)
    }

    /// Without a window (tests) it counts as open.
    var isOpen: Bool { window.map { $0.isVisible || $0.isMiniaturized } ?? !persist }

    // MARK: Opening & closing

    /// ⌘N. The main window comes back first when it was closed.
    func newWindow(with tab: Tab? = nil) {
        let main = store.windows[0]
        if tab == nil, !main.isOpen { return main.raise() }
        let b = Browser(store: store, id: UUID())
        store.windows.append(b)
        b.becameFront()
        if let tab { b.take(over: tab); b.selectedID = tab.id } else { b.commandBar = .newTab }
        store.openWindow?(b.id)
        save()
    }

    func raise() {
        if let window, isOpen { window.makeKeyAndOrderFront(nil) } else { store.openWindow?(id) }
        NSApp.activate()
    }

    /// The tab becomes this window's; the one it was on screen in goes on to its next tab.
    func take(over tab: Tab) {
        for w in store.windows where w !== self && w.isActive(tab) { w.leave(tab) }
        for t in panes(tab) { t.windowID = id; t.browser = self }
    }

    private func leave(_ tab: Tab) {
        let gone = Set(panes(tab).map(\.id))
        selectedID = next(after: tab).flatMap { gone.contains($0.id) ? nil : $0.id } ?? here.first { $0.isLoaded && !gone.contains($0.id) }?.id
    }

    /// What ⌘W and ⌃⌥ arrows walk through: the sidebar without pages that are on screen in other windows.
    var here: [Tab] { ordered.filter { otherWindow(for: $0) == nil } }

    func next(after tab: Tab) -> Tab? {
        let order = here
        return partner(of: tab) ?? order.firstIndex { $0.id == tab.id }.flatMap { i in
            order[(i + 1)...].first { $0.isLoaded } ?? order[..<i].last { $0.isLoaded }
        }
    }

    /// The window in front when it isn't one of the browser's: a little one, Settings, the chat, a sheet…
    private func other(_ key: NSWindow?) -> NSWindow? {
        guard var w = key else { return nil }
        while let owner = w.parent { w = owner } // a popover belongs to its window
        // A video in full screen has a window of its own around the page.
        return store.windows.contains { $0.window === w } || tabs.contains { $0.isLoaded && $0.webView.window === w } ? nil : w
    }

    /// Whose page the menu's commands are about: a little window in front has its own, Settings has none.
    func target(_ key: NSWindow? = NSApp.keyWindow) -> Browser? {
        guard let w = other(key) else { return self }
        return Little.all.first { $0.window === w || $0.tab.webView.window === w }?.browser ?? (ChatPanel.isIt(w) ? self : nil)
    }

    /// ⌘W closes what is in front, whatever it is.
    func closeFront(_ key: NSWindow? = NSApp.keyWindow) {
        if let w = other(key) { w.performClose(nil) } else { closeTabOrWindow() }
    }

    /// ⌘W: the page; an extra window with nothing on screen goes itself.
    func closeTabOrWindow() {
        if !marked.isEmpty { return closeMarked(remove: false) }
        if peek != nil { return closePeek() }
        if let selected { close(selected) } else if leaveStartPage() { return }
        if !isMain, selected == nil, commandBar == nil { window?.close() }
    }

    /// Called by the window's own view once it is in a window.
    func attach(_ w: NSWindow) {
        guard window !== w else { return }
        window = w
        w.title = "Blue"
        if let frame { w.setFrame(from: frame) }
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = [
            NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: w, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.becameFront() }
            },
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.windowClosed() }
            },
        ]
        // Reopened while its page went on screen elsewhere.
        if let selected, otherWindow(for: selected) != nil { selectedID = nil }
    }

    private func becameFront() {
        store.frontID = id
        if Agent.browser?.store === store { Agent.browser = self }
        if extensionsOn { Extensions.shared.browser = self }
    }

    /// The main window only hides. Another one goes for good: its tabs to the archive and to ⇧⌘T, those with unfinished text to the main window.
    func windowClosed() {
        guard !store.quitting else { return }
        if store.front === self, let other = store.windows.last(where: { $0 !== self && $0.isOpen }) ?? store.windows.first(where: { $0 !== self }) { other.becameFront() }
        guard !isMain else { return }
        closePeek()
        if let selected { selected.lastActive = .now }
        selectedID = nil
        store.windows.removeAll { $0 === self }
        let own = tabs.filter { $0.windowID == id && $0.kind == .today && !$0.agent }
        let main = store.windows[0]
        main.unlessUnfinished(own, still: { t in !main.isShown(t) && main.today.contains { $0 === t } }, stays: { main.show(L("A page with unfinished text moved to this window")) }) { list in
            // A split's tabs side by side, or ⇧⌘T wouldn't bring it back whole.
            let rows = list.reduce(into: [Tab]()) { out, t in if !out.contains(where: { $0 === t }) { out += main.panes(t).filter { p in list.contains { $0 === p } } } }
            main.store.closed += rows.reversed().compactMap { t in t.isPrivate ? nil : t.url.map { ($0, t.title, t.profile, main.split(of: t.id).map { s in (s.id, s.tabs.firstIndex(of: t.id) ?? 0) }) } }
            main.archiveTabs(list)
            if list.contains(where: \.isPrivate), !main.tabs.contains(where: \.isPrivate) { Web.resetPrivate() }
        }
        for t in tabs where t.windowID == id { t.windowID = nil }
        for t in tabs where t.browser === self { t.browser = store.windows[0] }
        if chat.running { addTask(chat) } else if !tasks.contains(where: { $0 === chat }) { chat.rest() }
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        save()
    }
}

/// Tells the browser which NSWindow it is in.
struct WindowReader: NSViewRepresentable {
    let browser: Browser

    final class Reader: NSView {
        weak var browser: Browser?
        override func viewDidMoveToWindow() { if let window { browser?.attach(window) } }
    }

    func makeNSView(context: Context) -> Reader { let v = Reader(); v.browser = browser; return v }
    func updateNSView(_ view: Reader, context: Context) {}
}
