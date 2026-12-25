import SwiftUI

/// Highlight: active items sit on a solid white chip with a soft shadow; idle ones are translucent.
/// In dark mode a white chip would sit under white text, so it becomes a light frosted tint instead.
struct SidebarChip: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    let active: Bool
    let idle: Double

    func body(content: Self.Content) -> some View {
        let dark = scheme == .dark
        content.background {
            RoundedRectangle(cornerRadius: 8)
                .fill(.white.opacity(active ? (dark ? 0.3 : 0.92) : (dark ? idle * 0.4 : idle)))
                .shadow(color: .black.opacity(active && !dark ? 0.08 : 0), radius: 2, y: 1)
                // On a white window a white chip has only its edge.
                .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.black.opacity(dark || active || idle > 0 ? (dark ? 0 : 0.07) : 0), lineWidth: 0.5) }
        }
    }
}

extension View {
    /// A tab for VoiceOver: its name, whether it is the one on screen, and as actions what its buttons do, most of which
    /// come only under the pointer.
    func spoken(_ tab: Tab, _ browser: Browser, active: Bool, inside: Int = 0) -> some View {
        let row = browser.row(tab), notes = [tab.isPrivate ? L("Private") : nil] + row.map(\.recordingNow) + [tab.isSiteMuted ? L("Site muted") : tab.muted ? L("Muted") : nil, row.count == 1 ? browser.partner(of: tab).map { L("Split View with \($0.displayTitle)") } : nil]
        return accessibilityElement(children: .ignore)
            .accessibilityLabel(row.map(\.displayTitle).joined(separator: ", "))
            .accessibilityValue(notes.compactMap(\.self).joined(separator: ", "))
            .accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { browser.click(tab, []) }
            .accessibilityActions {
                ForEach(row.filter(\.isRecording)) { t in Button(t.recordingAction) { t.toggleRecording() } }
                if row.count > 1 { ForEach(row) { t in Button("Open \(t.displayTitle)") { browser.click(t, []) } } }
                if tab.isPlaying || tab.pausedByUs { Button(tab.isPlaying ? "Pause" : "Resume") { tab.toggleMedia() } }
                if inside > 0 { Button(tab.collapsed ? "Show nested tabs" : "Hide nested tabs") { tab.collapsed.toggle(); browser.save() } }
                Button("Close tab") { browser.closeRow(tab) }
            }
    }

    func sidebarChip(active: Bool, idle: Double = 0) -> some View { modifier(SidebarChip(active: active, idle: idle)) }
}

struct Sidebar: View {
    @Environment(Browser.self) private var browser
    @State private var showDownloads = false
    @State private var tabsEnd: CGFloat = 0
    private var look = Look()
    @AppStorage(Prefs.newTabPlace) private var place = "top"

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            NavRow()

            ScrollViewReader { scroll in ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    FavoritesGrid()
                    ForEach(browser.subfolders(of: nil)) { FolderRow(folder: $0) }
                    ForEach(browser.sidebarRows(browser.pinned(in: nil))) { TabRow(tab: $0) }
                    TodayDivider()
                    if place != "bottom" { NewTabRow() }
                    ForEach(browser.todayRows) { r in TabRow(tab: r.tab, inside: r.inside).padding(.leading, CGFloat(min(r.depth, 4)) * 14) }
                    if place == "bottom" { NewTabRow() }
                    // Drop below the last Today tab.
                    Color.clear.frame(height: 40).dropTabs { browser.move($0, before: nil, kind: .today) }
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { tabsEnd = $0 + 48 - 44 } // NavRow above, the drop zone below
                .padding([.top, .trailing], TileMark.over)
            }
            .padding([.top, .trailing], -TileMark.over) // room for the marks that stand out of the tiles: a list cuts at its edges
            .background { FollowTab(scroll: scroll) }
            }

            NowPlaying()
            HiddenSign()
            AgentPill()
            if Updates.replaces, let r = Updates.shared.new { UpdateBar(version: r.version, stage: Updates.shared.ready != nil ? .ready : Updates.shared.checking ? .coming : .failed) }
            else if let r = Updates.shared.news { WhatsNew(release: r) }

            // Bottom bar: downloads on the left, new tab on the right.
            HStack {
                Button { showDownloads.toggle() } label: {
                    DownloadsIcon()
                }
                .buttonStyle(Lit())
                .tip(L("Downloads"))
                .popover(isPresented: $showDownloads, arrowEdge: .top) { DownloadList().appScheme() }
                Spacer()
                if let r = Updates.shared.new, !Updates.replaces {
                    Button { browser.add(Tab(url: r.page), select: true) } label: {
                        Text("Blue \(r.version)").font(.system(size: 11, weight: .medium)).foregroundStyle(.white)
                            .padding(.horizontal, 7).frame(height: 18).background(AgentMark.blue, in: .capsule)
                    }
                    .tip(L("A new version is out"))
                    Spacer()
                }
                Button { browser.newTab() } label: { Icon("plus") }.buttonStyle(Lit()).tip(L("New tab"))
            }
            .buttonStyle(.plain).foregroundStyle(.secondary)
            .padding(.bottom, 6)
        }
        .font(.system(size: look.text))
        .environment(\.rowHeight, look.rowHeight)
        .padding(.leading, 12).padding(.trailing, 8)
        .background { SidebarArt(under: tabsEnd) }
    }
}

extension EnvironmentValues { @Entry var rowHeight: CGFloat = 28 }

// Views of their own, so that the whole sidebar isn't drawn again for them when another tab opens.

/// Stands where the new tab will.
private struct NewTabRow: View {
    @Environment(Browser.self) private var browser
    @Environment(\.rowHeight) private var rowHeight

    var body: some View {
        Button { browser.newTab() } label: {
            Label { Text("New tab") } icon: { Icon("plus", size: 15) }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8).frame(height: rowHeight)
                .hoverChip(active: browser.commandBar == .newTab || browser.selectedID == nil)
        }
        .buttonStyle(.plain).foregroundStyle(.secondary)
    }
}

/// Keeps the open tab's row in sight.
private struct FollowTab: View {
    @Environment(Browser.self) private var browser
    let scroll: ScrollViewProxy
    var body: some View {
        Color.clear.onChange(of: browser.selectedID) { if let id = browser.selectedID { withAnimation(.snappy) { scroll.scrollTo(id) } } }
    }
}

struct NavRow: View {
    // Nav buttons live in each page's address bar now; this row is the traffic-light drag area.
    var body: some View {
        Color.clear.frame(height: 40).contentShape(.rect).gesture(WindowDragGesture())
    }
}

struct FavoritesGrid: View {
    @Environment(Browser.self) private var browser
    @AppStorage("favoriteColumns") private var columns = 4
    @AppStorage(Glance.key) private var glance = false

    var body: some View {
        let _ = glance // cards come and go with the switch
        let favorites = browser.favorites
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 9), count: columns), spacing: 9) {
            ForEach(favorites) { tab in
                let partner = browser.partner(of: tab)
                Favicon(marked: tab, browser, size: 18)
                    .frame(maxWidth: .infinity).frame(height: 34)
                    .sidebarChip(active: browser.isActive(tab), idle: 0.35)
                    .modifier(TileMark(tab: tab))
                    .overlay(alignment: .topLeading) { RecordingMark(tab: tab, size: 11).padding(3) }
                    .overlay(alignment: .bottomTrailing) {
                        if partner != nil {
                            Icon("square-split-horizontal", size: 10).foregroundStyle(.secondary).padding(4)
                        }
                    }
                    .contentShape(.rect)
                    .overlay { if browser.marked.contains(tab.id) { RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.18)).allowsHitTesting(false) } }
                    .onHover { browser.pointing(at: tab, $0) }
                    .glances(tab)
                    .onTapGesture { browser.click(tab) }
                    .contextMenu { TabMenu(tab: tab) }
                    .draggable(tab.id.uuidString)
                    .dropTabs(.before) { browser.move($0, before: tab.id, kind: .favorite) }
                    .spoken(tab, browser, active: browser.isActive(tab))
            }
        }
        // Empty grid still accepts drops so the first favorite can be dragged in.
        .frame(minHeight: favorites.isEmpty ? 8 : nil)
        .dropTabs(.into) { browser.move($0, before: nil, kind: .favorite) }
        .padding(.bottom, favorites.isEmpty ? 0 : 8)
    }
}

/// The "——— ↓ Clear" line between pinned and Today tabs. Dropping on it pins.
struct TodayDivider: View {
    @Environment(Browser.self) private var browser

    @State private var hover = false

    /// "Kept tabs above, today's below": a plain hairline; "Clear" shows only on hover.
    var body: some View {
        HStack(spacing: 6) {
            Rectangle().fill(.primary.opacity(0.1)).frame(height: 1)
            if browser.tidying { Text("Tidying…").font(.caption).foregroundStyle(.secondary) }
            else if hover, let undo = browser.undoTidy { Button("Undo", action: undo).buttonStyle(.plain).font(.caption).foregroundStyle(.secondary).tip(L("Put the tidied tabs back")) }
            else if hover, browser.today.count >= 4, Prefs.on(Browse.tabs), AI.level != .off {
                Button("Tidy") { Task { await browser.tidyTabs() } }.buttonStyle(.plain).font(.caption).foregroundStyle(.secondary).tip(L("Into folders by subject"))
            }
            if hover, !browser.today.isEmpty {
                Button("Clear") { withAnimation { browser.clearToday() } }
                    .buttonStyle(.plain).font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(height: 14)
        .onHover { hover = $0 }
        .padding(.horizontal, 8)
        .contentShape(.rect)
        .dropTabs { browser.move($0, before: nil, kind: .pinned) }
        .contextMenu { Button("New Folder") { browser.newFolder() } }
        // Its buttons come only under the pointer.
        .accessibilityElement(children: .ignore).accessibilityLabel("Today")
        .accessibilityActions {
            if let undo = browser.undoTidy { Button("Undo", action: undo) }
            else if browser.today.count >= 4, Prefs.on(Browse.tabs), AI.level != .off { Button("Tidy") { Task { await browser.tidyTabs() } } }
            if !browser.today.isEmpty { Button("Clear") { browser.clearToday() } }
            Button("New Folder") { browser.newFolder() }
        }
    }
}

/// Asks only whether the tab is the one on screen: another tab opened, and just the two rows that changed are drawn again.
struct TabRow: View {
    @Environment(Browser.self) private var browser
    let tab: Tab
    /// Tabs standing under it.
    var inside = 0
    var body: some View { Row(tab: tab, inside: inside, selected: browser.isActive(tab)) }
}

private struct Row: View {
    @Environment(Browser.self) private var browser
    let tab: Tab
    let inside: Int, selected: Bool
    @State private var hover = false
    @Environment(\.rowHeight) private var rowHeight

    var body: some View {
        let row = browser.row(tab)
        let partner = browser.partner(of: tab)
        HStack(spacing: row.count > 1 ? 0 : 8) {
            if row.count > 1 {
                SplitNames(row: row).frame(maxWidth: .infinity, alignment: .leading) // under the pointer the buttons lie over the row's end: the names keep their places
                    .mask { HStack(spacing: 0) { Color.black; if hover { LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 14); Color.clear.frame(width: 40) } } }
                    .overlay(alignment: .trailing) { HStack(spacing: 0) { buttons(split: true) }.buttonStyle(Lit(side: 22, inRow: true)).padding(.trailing, -5) }
            } else {
                TabIcon(tab: tab)
                    .overlay(alignment: .bottomTrailing) { ProfileDot(tab: tab) }
                if tab.isPrivate { Icon("eye-slash", size: 13).foregroundStyle(.secondary).tip(L("Private")) }
                Title(tab.displayTitle).concealed(browser.hides(tab))
                    .foregroundStyle(.primary)
            }
            if row.count == 1, let partner {
                // Split partner sits in another section (e.g. a favorite): mark the row instead.
                Icon("square-split-horizontal", size: 13).foregroundStyle(.secondary)
                    .tip(browser.hides(partner) ? L("Split View") : L("Split View with \(partner.displayTitle)"))
            }
            Spacer(minLength: 0)
            ForEach(row.count > 1 ? row : [tab]) { RecordingMark(tab: $0) }
            if row.count == 1 { HStack(spacing: 0) { buttons(split: partner != nil) }.buttonStyle(Lit(side: 22, inRow: true)).padding(.trailing, -5) }
        }
        .buttonStyle(.plain).foregroundStyle(.secondary)
        .padding(.horizontal, 8).frame(height: rowHeight)
        .sidebarChip(active: selected, idle: hover ? 0.35 : 0)
        .overlay {
            let _ = browser.siteVersion
            if SiteControls.has(.developer, tab.url) {
                RoundedRectangle(cornerRadius: 8).strokeBorder(.yellow.opacity(0.8), style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
            }
        }
        .overlay { if browser.marked.contains(tab.id) { RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.18)).allowsHitTesting(false) } }
        .contentShape(.rect)
        .onHover { hover = $0; if row.count > 1 { return }; browser.pointing(at: tab, $0); if $0 { browser.pointed = tab.id } else if browser.pointed == tab.id { browser.pointed = nil } }
        .tabPreview(tab, on: row.count == 1)
        .onTapGesture { browser.click(tab) }
        .contextMenu { TabMenu(tab: tab) }
        .draggable(tab.id.uuidString) { Text(tab.displayTitle).concealed(browser.hides(tab)).padding(6) }
        .modifier(DropOnTab(tab: tab))
        .spoken(tab, browser, active: selected, inside: inside)
    }

    @ViewBuilder private func buttons(split: Bool) -> some View {
        if !tab.isRecording, tab.isPlaying || tab.pausedByUs {
            Button { tab.toggleMedia() } label: { Icon(tab.isPlaying ? "speaker-high-fill" : "speaker-slash", size: 14) }
                .tip(tab.isPlaying ? L("Pause") : L("Resume"))
        }
        if inside > 0, hover || tab.collapsed {
            Button { withAnimation(.snappy) { tab.collapsed.toggle() }; browser.save() } label: {
                HStack(spacing: 2) { if tab.collapsed { Text("\(inside)").font(.caption).monospacedDigit() }; Icon(tab.collapsed ? "caret-down" : "caret-up", size: 12) }
            }
            .tip(tab.collapsed ? L("Show nested tabs") : L("Hide nested tabs"))
        }
        if hover {
            // Pinned: ✕ unloads, "−" resets a pinned tab that wandered from its home URL.
            if tab.kind != .today, tab.homeURL != nil, tab.url != tab.homeURL {
                Button { browser.resetToHome(tab) } label: { Icon("arrow-u-up-left", size: 14) }
                    .tip(L("Back to pinned URL"))
            }
            if split {
                Button { withAnimation(.snappy) { browser.unsplit(tab) } } label: { Icon("arrow-square-out", size: 14) }
                    .tip(L("Separate"))
            }
            Button { browser.closeRow(tab) } label: { Icon("x", size: 14) }
                .tip(browser.row(tab).count > 1 ? L("Close Split View") : L("Close tab"))
        }
    }
}

/// The site's icon, or the agent's face for a chat: it looks about while it works.
struct TabIcon: View {
    @Environment(Browser.self) private var browser
    let tab: Tab
    var body: some View {
        if let id = tab.chatID { AgentMark(working: browser.store.paneChats[id]?.running == true, size: 14).frame(width: 16, height: 16) } else { Favicon(tab: tab) }
    }
}

/// A split's tabs in its one row: the icon and the name of each. One of them opens on a click; a minimized one is pale.
struct SplitNames: View {
    @Environment(Browser.self) private var browser
    let row: [Tab]
    var icons = false
    var edge = Edge.trailing
    private let look = Look()

    init(row: [Tab], icons: Bool = false, edge: Edge = .trailing) { (self.row, self.icons, self.edge) = (row, icons, edge) }

    var body: some View {
        let names = browser.names(row), crowded = row.count > 2, gap: CGFloat = crowded ? 5 : 7
        HStack(spacing: 0) {
            ForEach(Array(row.enumerated()), id: \.element.id) { i, t in
                if i > 0 { Rectangle().fill(.secondary.opacity(0.35)).frame(width: 1, height: 14) }
                HStack(spacing: crowded ? 4 : 6) {
                    TabIcon(tab: t).overlay(alignment: .bottomTrailing) { ProfileDot(tab: t) }
                    if t.isPrivate { Icon("eye-slash", size: 12).foregroundStyle(.secondary) }
                    if !icons { Title(names[i], fade: crowded ? 10 : 24).font(crowded ? .system(size: look.text - 1.5) : nil).concealed(browser.hides(t)).foregroundStyle(.primary) }
                }
                .opacity(browser.isAway(t) ? 0.4 : 1)
                .padding(.leading, i > 0 ? gap : 0).padding(.trailing, i < row.count - 1 ? gap : 0)
                .frame(maxHeight: .infinity).contentShape(.rect)
                .onHover { browser.pointing(at: t, $0); if $0 { browser.pointed = t.id } else if browser.pointed == t.id { browser.pointed = nil } }
                .tabPreview(t, edge: edge)
                .onTapGesture { browser.click(t) }
                .contextMenu { TabMenu(tab: t) }
            }
        }
        .layoutPriority(1)
    }
}

struct TabMenu: View {
    @Environment(Browser.self) private var browser
    let tab: Tab

    var body: some View {
        if browser.marked.count > 1, browser.marked.contains(tab.id) { MarkedMenu() } else { one }
    }

    @ViewBuilder private var one: some View {
        Button("Copy Link") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(tab.url.map(CleanLinks.shared)?.absoluteString ?? "", forType: .string)
        }
        Button("Duplicate") { browser.duplicate(tab) }
        Button("Rename…") { Task { await RenameTab.ask(tab, browser) } }
        let panes = browser.panes(tab)
        if panes.count > 1 {
            if panes.count == 2 { Button("Swap Places") { withAnimation(.snappy) { browser.swap(panes[0], panes[1]) } } }
            else { Button("Separate from Split View") { withAnimation(.snappy) { browser.detach(tab) } } }
            Button("Separate All") { withAnimation(.snappy) { browser.unsplit(tab) } }
            Button("Close Split View") { browser.closeRow(tab) }
        } else if let current = browser.selected, current.id != tab.id, browser.panes(current).count < Split.most {
            Button("Open in Split View") { browser.split(current, with: tab, left: false) }
        }
        Divider()
        Button(tab.kind == .favorite ? "Remove from Favorites" : "Add to Favorites") {
            browser.setKind(tab, tab.kind == .favorite ? .today : .favorite)
        }
        Button(tab.kind == .pinned ? "Unpin" : "Pin") { browser.setKind(tab, tab.kind == .pinned ? .today : .pinned) }
        Menu("Move to Folder") {
            ForEach(browser.folders) { f in
                Button(browser.path(f)) { browser.move(tab.id, before: nil, kind: .pinned, folder: f.id) }
            }
            if !browser.folders.isEmpty { Divider() }
            Button("New Folder") { browser.newFolder(with: tab) }
        }
        if tab.folder != nil {
            Button("Remove from Folder") { browser.move(tab.id, before: nil, kind: .pinned) }
        }
        if tab.kind != .today, tab.url != tab.homeURL {
            Button("Back to Pinned URL") { browser.resetToHome(tab) }
        }
        Divider()
        if !tab.isInternal, tab.url?.host() != nil {
            Button(tab.muted ? "Unmute Tab" : "Mute Tab") { browser.toggleMute(tab) }
            Button(tab.isSiteMuted ? "Unmute Site" : "Mute Site") { browser.toggleSiteMute(tab) }
            Divider()
        }
        if tab.kind != .today, tab.isLoaded {
            Button("Unload") { browser.close(tab) } // keep it in the sidebar, free its memory
        }
        RuleMenu(tab: tab)
        if !tab.agent, tab.url != nil { Button("Move to New Window") { browser.newWindow(with: tab) } }
        if tab.agent { Button("Keep (move to Today)") { (tab.agent, tab.windowID) = (false, browser.id); browser.save() } }
        Button("Close") { browser.close(tab, remove: true) }
        let nested = tab.kind == .today ? browser.nested(in: tab) : []
        if !nested.isEmpty { Button("Close with Nested Tabs") { (nested.reversed() + [tab]).forEach { browser.close($0) } } }
        if tab.kind == .today, !tab.agent, browser.today.count > 1 {
            Button("Close Other Tabs") { browser.closeOtherTabs(than: tab) }
            if browser.today.last !== tab { Button("Close Tabs Below") { browser.closeTabsBelow(tab) } }
        }
    }
}

struct ArchiveList: View {
    @Environment(Browser.self) private var browser
    @State private var query = ""

    var body: some View {
        let items = browser.archive.filter {
            query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) || $0.url.absoluteString.localizedCaseInsensitiveContains(query)
        }
        VStack(alignment: .leading, spacing: 8) {
            SearchField(prompt: "Search archive", text: $query)
            if items.isEmpty {
                EmptyNote(icon: "archive", title: query.isEmpty ? "Nothing archived" : "Nothing found", text: query.isEmpty ? "Tabs you haven't opened for a while come here." : nil).padding(.top, 60)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(items) { item in
                        HStack(spacing: 8) {
                            Favicon(url: item.url.host().flatMap { URL(string: "https://\($0)/favicon.ico") })
                            Text(item.title).lineLimit(1)
                            Spacer()
                            Text(item.date, format: .relative(presentation: .named)).font(.caption).foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 8).frame(height: 32)
                        .hoverRow()
                        .onTapGesture { browser.unarchive(item) }
                        .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton).accessibilityAction { browser.unarchive(item) }
                    }
                }
            }
        }
        .padding(12)
        .frame(width: 360, height: 400)
    }
}

/// Small colored dot marking a tab's profile (none for the default profile).
struct ProfileDot: View {
    @Environment(Browser.self) private var browser
    let tab: Tab

    var body: some View {
        if let p = browser.profile(tab.profile) {
            Circle().fill(Color(hex: p.color) ?? .gray).frame(width: 7, height: 7)
                .overlay { Circle().stroke(.white, lineWidth: 1) }
                .offset(x: 3, y: 3)
                .tip(p.name)
        }
    }
}

struct Favicon: View {
    let url: URL?
    /// Private tabs: keep the icon in memory only (no disk cache, no shared URL cache).
    var ephemeral = false
    var size: CGFloat = 16
    /// What the page itself shows now, before the site's icon (LiveIcon.swift).
    var live: Favicons.SiteIcon?
    @Environment(\.colorScheme) private var scheme
    @AppStorage(Prefs.tabIcons) private var icons = "site"

    var body: some View {
        Group {
            if icons == "letters", let letter = Self.letter(url) {
                Text(letter.0).font(.system(size: size * 0.68, weight: .semibold, design: .rounded)).foregroundStyle(.white)
                    .frame(width: size, height: size).background(letter.1, in: .rect(cornerRadius: size * 0.25))
            } else if url?.scheme == "samesame" {
                Icon(["history": "clock-counter-clockwise", "bookmarks": "bookmark-simple", "agents": "file-text", "note": "note", "chat": "chat-circle"][url?.host()] ?? "gear")
            } else if let icon = live ?? Favicons.shared.icon(for: url, ephemeral: ephemeral) {
                // A black mark on a dark window (GitHub's) turns white, a white one on a light window black.
                let lost = icon.tone == (scheme == .dark ? .dark : .light)
                Image(nsImage: icon.image).renderingMode(lost ? .template : .original).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                    .foregroundStyle(scheme == .dark ? Color.white.opacity(0.92) : Color.black.opacity(0.85))
                    .clipShape(.rect(cornerRadius: size * 0.2))
            } else {
                Icon("globe-simple").foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
    }

    /// The site's first letter on a color of its own, the same every time (Settings → Appearance).
    static func letter(_ url: URL?) -> (String, Color)? {
        guard url?.scheme?.hasPrefix("http") == true, let c = Tab.site(url).first else { return nil }
        let hue = Double(Tab.site(url).unicodeScalars.reduce(7) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF } % 360) / 360
        return (c.uppercased(), Color(hue: hue, saturation: 0.55, brightness: 0.68))
    }
}

extension View {
    func dropTabs(_ mark: DropTabs.Mark = .above, _ perform: @escaping (UUID) -> Void) -> some View { modifier(DropTabs(mark: mark, perform: perform)) }
}

/// A pinned folder: collapsible, drop tabs on it, rename inline.
struct FolderRow: View {
    @Environment(Browser.self) private var browser
    let folder: Folder
    @State private var renaming = false
    @State private var choosing = false
    @State private var name = ""
    @FocusState private var focused: Bool
    private let look = Look()

    var body: some View {
        // A collapsed folder still shows its selected tab.
        let tabs = browser.pinned(in: folder.id).filter { folder.open || $0.id == browser.selectedID }
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Icon(folder.icon ?? (folder.open ? "folder-open" : "folder-fill")).frame(width: 16)
                if renaming {
                    TextField("Folder", text: $name).textFieldStyle(.plain).focused($focused)
                        .onSubmit { commit() }
                        .onChange(of: focused) { if !focused { commit() } }
                } else {
                    Title(folder.name).concealed(browser.hidesPrivate)
                }
                Spacer(minLength: 0)
                if let n = folder.items?.filter({ !$0.read }).count, n > 0 { Text("\(n)").font(.caption).monospacedDigit() }
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8).frame(height: look.rowHeight)
            .hoverChip()
            // Single tap only (a double-tap handler would delay every click); rename is in the context menu.
            .onTapGesture { withAnimation(.snappy) { browser.updateFolder(folder.id) { $0.open.toggle() } } }
            .contextMenu {
                Button("Rename") { startRename() }
                Button("Change Icon…") { choosing = true }
                if AI.level != .off, folder.feed == nil, !browser.pinned(in: folder.id).isEmpty { Button("Name from Its Tabs") { Task { await browser.nameFolder(folder.id) } } }
                if folder.feed != nil {
                    Button("Refresh") { browser.refreshFeeds(only: folder.id) }
                    Button("Mark All as Read") { browser.updateFolder(folder.id) { f in f.items = f.items?.map { var i = $0; i.read = true; return i } } }
                }
                Button("New Folder Inside") { browser.newFolder(in: folder.id) }
                Button("Delete Folder") { browser.deleteFolder(folder.id) }
            }
            .dropTabs(.into) { browser.move($0, before: nil, kind: .pinned, folder: folder.id) }
            .accessibilityElement(children: renaming ? .contain : .combine).accessibilityAddTraits(renaming ? [] : .isButton)
            .accessibilityValue(renaming ? "" : folder.open ? L("Expanded") : L("Collapsed"))
            .accessibilityAction { browser.updateFolder(folder.id) { $0.open.toggle() } }
            .popover(isPresented: $choosing, arrowEdge: .trailing) {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(32), spacing: 4), count: 6), spacing: 4) {
                    ForEach(Icon.forFolders, id: \.self) { name in
                        let own = name == "folder-fill" ? nil : name // the plain folder opens and closes
                        Button { browser.updateFolder(folder.id) { $0.icon = own }; choosing = false } label: {
                            Icon(name, size: 18).frame(width: 32, height: 32)
                                .background(folder.icon == own ? Color.primary.opacity(0.1) : .clear, in: .rect(cornerRadius: 8)).contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(10)
            }

            ForEach(browser.subfolders(of: folder.id).filter { folder.open || browser.folder($0.id, holds: browser.selectedID) }) {
                FolderRow(folder: $0).padding(.leading, 14)
            }
            ForEach(browser.sidebarRows(tabs)) { TabRow(tab: $0).padding(.leading, 14) }
            if folder.open { ForEach(folder.items ?? []) { FeedRow(item: $0, folder: folder.id).padding(.leading, 14) } }
        }
        .onAppear {
            if browser.freshFolder == folder.id {
                browser.freshFolder = nil
                startRename()
            }
        }
    }

    private func startRename() {
        name = folder.name
        renaming = true
        focused = true
    }

    private func commit() {
        guard renaming else { return }
        renaming = false
        let n = name.trimmingCharacters(in: .whitespaces)
        if !n.isEmpty { browser.updateFolder(folder.id) { $0.name = n } }
    }
}

struct DownloadList: View {
    @Environment(Browser.self) private var browser

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Downloads").font(.headline)
                Spacer()
                if browser.downloads.contains(where: \.done) { Button("Clear") { browser.downloads.removeAll(where: \.done) }.buttonStyle(.bordered) }
            }
            .frame(height: 24)
            if browser.downloads.isEmpty { EmptyNote(icon: "download-simple", title: "No downloads") }
            ForEach(browser.downloads) { DownloadRow(item: $0) }
        }
        .padding(12)
        .frame(width: 320)
    }
}

/// The downloads button's picture: while something comes, a ring that fills.
struct DownloadsIcon: View {
    @Environment(Browser.self) private var browser

    var body: some View {
        let running = browser.downloads.filter(\.running)
        if running.isEmpty { Icon("download-simple") } else {
            let part = running.map { min(max($0.progress, 0), 1) }.reduce(0, +) / Double(running.count)
            Icon("arrow-left", size: 10).rotationEffect(.degrees(-90)).frame(width: 18, height: 18)
                .background { Circle().stroke(.primary.opacity(0.2), lineWidth: 2) }
                .overlay { Circle().trim(from: 0, to: max(0.03, part)).stroke(.primary, style: StrokeStyle(lineWidth: 2, lineCap: .round)).rotationEffect(.degrees(-90)) }
        }
    }
}

/// Hover card: rest the pointer on a tab and its title and site show beside it.
struct TabPreview: ViewModifier {
    @Environment(Browser.self) private var browser
    let tab: Tab
    var edge = Edge.trailing
    var on = true
    @State private var shown = false
    @State private var overTab = false
    @State private var overCard = false
    @State private var pending: Task<Void, Never>?

    /// Opens after a rest on the tab; stays while the pointer travels into the card (its Play/Pause is clickable).
    private func update() {
        pending?.cancel()
        let want = on && (overTab || overCard) && !browser.hides(tab)
        guard want != shown else { return }
        pending = Task {
            try? await Task.sleep(for: .milliseconds(want ? 650 : 250))
            if !Task.isCancelled { shown = want }
        }
    }

    func body(content: Self.Content) -> some View { // Self.: `Content` alone is our page view
        content
            .onHover { overTab = $0; update() }
            .popover(isPresented: $shown, arrowEdge: edge) {
                VStack(alignment: .leading, spacing: 6) {
                    if let kind = Glance.kind(tab) { GlanceCard(tab: tab, kind: kind) } else {
                        Text(tab.displayTitle).font(.system(size: 14, weight: .medium)).lineLimit(2)
                        HStack(spacing: 6) {
                            Favicon(tab: tab)
                            Text(tab.url.map { AddressBar.parts($0) }.map { $0.0 + $0.1 } ?? "")
                                .font(.callout).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    if tab.hasMedia || tab.isPlaying || tab.pausedByUs { MediaRow(tab: tab) }
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                .frame(maxWidth: 320, alignment: .leading)
                // Lies over the painted sidebar, where words on glass are lost; larger than the card, for the arrow too.
                .background { if Glance.kind(tab) != nil { Color(nsColor: .windowBackgroundColor).padding(-40) } }
                .onHover { overCard = $0; update() }
                .onDisappear { overCard = false }
                .appScheme()
            }
    }
}

/// "Paused · 3m left" + Play/Pause, read from the page when the card opens.
private struct MediaRow: View {
    let tab: Tab
    @State private var state: (playing: Bool, left: Double)?

    var body: some View {
        HStack {
            if let state {
                Text(state.playing ? "Playing" : "Paused") + Text(Self.left(state.left).map { " · \($0)" } ?? "")
            }
            Spacer(minLength: 16)
            Button(state?.playing == true ? "Pause" : "Play") {
                tab.playPause()
                Task { try? await Task.sleep(for: .milliseconds(250)); state = await tab.mediaState() }
            }
            .buttonStyle(.bordered).controlSize(.large)
        }
        .font(.callout).foregroundStyle(.secondary)
        .padding(.top, 8)
        .task { state = await tab.mediaState() }
    }

    static func left(_ s: Double) -> String? {
        guard s >= 0 else { return nil }
        let m = Int(s / 60)
        return m >= 60 ? L("\(m / 60)h \(m % 60)m left") : m > 0 ? L("\(m)m left") : L("\(Int(s))s left")
    }
}

extension View {
    func tabPreview(_ tab: Tab, edge: Edge = .trailing, on: Bool = true) -> some View { modifier(TabPreview(tab: tab, edge: edge, on: on)) }

    /// Of the favorites only those that have something to say get a card.
    @ViewBuilder func glances(_ tab: Tab) -> some View { if Glance.kind(tab) == nil { self } else { tabPreview(tab, edge: .bottom) } }
}
