import QuickLook
import SwiftUI
import WebKit

struct SamesameApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var main = Browser()
    private var browser: Browser { main.store.front }
    // For the menu, whose keys work in every window (`target`). Ask when a command runs: the menu isn't rebuilt when another window comes to the front.
    /// For commands about a page.
    private var page: Browser? { browser.target() }
    /// For commands about tabs and the window: nothing with a little window or Settings in front.
    private var own: Browser? { page.flatMap { $0.little == nil ? $0 : nil } }
    /// For commands that open something: the browser comes to the front for them.
    private var raised: Browser { if own == nil { browser.raise() }; return browser }
    @Environment(\.openWindow) private var openWindow
    @AppStorage(Prefs.adblock) private var adblock = true
    @AppStorage(QuitGuard.key) private var warnQuit = true

    var body: some Scene {
        let _ = Quiet.openMain = { [openWindow] in openWindow(id: "main") }
        Window("Blue", id: "main") {
            window(main)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultLaunchBehavior(Quiet.on ? .suppressed : .automatic)
        .restorationBehavior(Quiet.on ? .disabled : .automatic)

        WindowGroup("Blue", id: "more", for: UUID.self) { $id in
            if let b = main.store.windows.first(where: { $0.id != nil && $0.id == id }) { window(b) }
        }
        .windowStyle(.hiddenTitleBar)
        .restorationBehavior(.disabled) // the session brings them back, with their tabs
        .defaultLaunchBehavior(.suppressed)

        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Tab") { raised.newTab() }.shortcut(.newTab)
                Button("New Window") { browser.newWindow() }.shortcut(.newWindow)
                Button("New Private Tab") { raised.newTab(isPrivate: true) }.shortcut(.newPrivateTab)
                Menu("New Tab in Profile") {
                    Button("Personal") { raised.newTab(profile: .some(nil), isPrivate: false) }
                    ForEach(browser.profiles) { p in Button(p.name) { raised.newTab(profile: p.id, isPrivate: false) } }
                }
                Button("Open Location") { (page ?? raised).commandBar = .edit }.shortcut(.openLocation)
                Button("Paste and Go") { raised.pasteAndGo() }.shortcut(.pasteAndGo)
                Button("Open File…") { raised.openFile() }.shortcut(.openFile)
                Button("Close Tab") { browser.closeFront() }.shortcut(.closeTab)
                Button("Reopen Closed Tab") { raised.reopenClosed() }.shortcut(.reopenTab)
                Divider()
                Button("Copy URL") { page?.copyURL() }.shortcut(.copyURL)
                Button("Copy Markdown Link") { page?.copyMarkdownLink() }.shortcut(.copyMarkdown)
                Button("Save Page As…") { page?.savePage(asPDF: false) }.shortcut(.savePage)
                Button("Export as PDF…") { page?.savePage(asPDF: true) }.shortcut(.savePDF)
                Button("Pin / Unpin Tab") {
                    if let t = own?.selected { browser.setKind(t, t.kind == .today ? .pinned : .today) }
                }
                .shortcut(.pinTab)
                Divider()
                Button("Ask Agent") { raised.askAgentKey() }.shortcut(.askAgent)
                Button("Commands for Selected Text…") { if let t = page?.selected { TextCommands.popUp(TextCommands.menu(t, browser), t) } }.shortcut(.textCommands)
                Button("Snippets…") { if let t = page?.selected { TextCommands.popUp(Snippets.menu(t, browser), t) } }.shortcut(.snippets)
                Button("Ask Agent in Floating Window") { browser.toggleChat(floating: true) }.shortcut(.askAgentFloating)
                Button("New Little Window") { Little.open(nil, browser: browser) }.shortcut(.newLittle)
                Button("Split View") { own?.toggleSplit() }.shortcut(.split)
                // Menu-level Esc works wherever keyboard focus is; disabled (so pages get Esc) when nothing is open.
                Button("Close Overlay") { page?.dismissOverlay() }
                    .keyboardShortcut(.escape, modifiers: [])
                    .disabled(browser.commandBar == nil && browser.peek == nil && !browser.findOpen)
            }
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { browser.openSettings() }.shortcut(.settings)
            }
            CommandGroup(after: .appSettings) {
                Toggle("Block Ads & Trackers", isOn: $adblock)
                    .onChange(of: adblock) {
                        Task { await AdBlock.apply(adblock) }
                        Web.reinstall()
                        browser.selected?.webView.reload()
                    }
                Button("Delete Browsing Data…") { browser.openSettings() }
                Toggle("Warn Before Quitting (⌘Q)", isOn: $warnQuit)
                Button("Boost This Site…") { own?.editingBoost = true }
                    .shortcut(.boost)
                    .disabled(Browser.boostHost(browser.selected?.url) == nil)
            }
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { Task { await Updates.shared.check(in: browser) } }
                Button("Set as Default Browser…") {
                    Task { try? await NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpenURLsWithScheme: "http") }
                }
            }
            CommandGroup(after: .textEditing) {
                Button("Find…") { page?.findOpen = true }.shortcut(.find)
                Button("Find Next") { page?.findAgain(1) }.shortcut(.findNext)
                Button("Find Previous") { page?.findAgain(-1) }.shortcut(.findPrevious)
            }
            CommandGroup(after: .toolbar) {
                Button("Zoom In") { page?.zoom(0.1) }.shortcut(.zoomIn)
                Button("Zoom Out") { page?.zoom(-0.1) }.shortcut(.zoomOut)
                Button("Actual Size") { page?.zoom(nil) }.shortcut(.actualSize)
                Divider()
                Button("Reader") { if let page, let tab = page.selected { Reader.toggle(tab, page) } }
                    .shortcut(.reader)
                Button(ReadAloud.shared.tab != nil && ReadAloud.shared.tab === browser.selected ? "Stop Reading" : "Read Aloud") { if let page, let t = page.selected { ReadAloud.toggle(t, page) } }.shortcut(.readAloud)
                Button("Translate Page") { if let page, let t = page.selected { Translate.toggle(t, page) } }.shortcut(.translate)
                Button("Reload Without Cache") { page?.reloadWithoutCache() }.shortcut(.hardReload)
                Button("Clear Cookies and Refresh") { page?.clearSiteDataAndReload() }.shortcut(.clearAndReload)
                Button(browser.selected.map { $0.isPlain($0.url) } == true ? "Turn Blue's Changes Back On" : "Open Without Blue's Changes") { page?.selected?.togglePlain() }
                Divider()
                Button("Capture") { page?.startCapture() }.shortcut(.capture)
                Button("Float Video") { page?.pictureInPicture() }.shortcut(.floatVideo)
                if Prefs.translatesVideos { Button("Translate Video") { if let t = page?.selected { Task { await Extensions.shared.translateVideo(in: t) } } } }
                Button(browser.selected?.muted == true ? "Unmute Tab" : "Mute Tab") { page?.toggleMute() }.shortcut(.muteTab)
                Button("Hide Elements…") { if let t = page?.selected { ElementHider.start(t) } }.shortcut(.hideElements)
                Button("Site Controls") {
                    if let t = own?.selected, !t.isInternal { browser.sitePanel = browser.sitePanel == nil ? t.id : nil }
                }
                .shortcut(.siteControls)
                Menu("Developer") {
                    Button("Web Inspector") { page?.showInspector() }.shortcut(.inspector)
                    Button("View Source") { page?.viewSource() }.shortcut(.source)
                }
                Divider()
                Button("Focus Mode") { own?.focusMode.toggle() }
                    .shortcut(.focusMode)
                Button("Toggle Sidebar") { own?.showSidebar.toggle() }.shortcut(.toggleSidebar)
                Toggle("Hide Private Things", isOn: Binding(get: { main.store.hidesByHand }, set: { main.store.hidesByHand = $0 }))
            }
            CommandGroup(after: .windowArrangement) {
                Button("Keep on Top") { own?.toggleKeepOnTop() }.shortcut(.keepOnTop)
            }
            CommandGroup(replacing: .printItem) {
                Button("Print…") { page?.printPage() }.shortcut(.printPage)
            }
            CommandGroup(replacing: .help) {
                Button("Welcome to Blue") { browser.showWelcome = true; browser.raise() }
            }
            CommandGroup(replacing: .importExport) {
                Button("Import from Another Browser…") { browser.showImport = true }
            }
            CommandMenu("Bookmarks") {
                Button("Show Bookmarks") { raised.openBookmarks() }.shortcut(.bookmarks)
                Button("Bookmark This Page") { page?.toggleBookmark() }.shortcut(.addBookmark)
                // ponytail: no per-bookmark items: SwiftUI rebuilds the whole menu bar on every state change,
                // and hundreds of bookmarks made that the app's biggest memory and CPU cost. The page and ⌘L cover it.
            }
            CommandMenu("Navigate") {
                Button("Show History") { raised.openHistory() }.shortcut(.history)
                Button("Show Agent Journal") { raised.openJournal() }
                Button("Show Archived Tabs") { raised.showArchive = true }.shortcut(.archive)
                Divider()
                Button("Back") { page?.selected?.webView.goBack() }.shortcut(.back)
                Button("Forward") { page?.selected?.webView.goForward() }.shortcut(.forward)
                Button("Reload") { page?.selected?.reload() }.shortcut(.reload)
                Divider()
                Button("Recent Tab") { own?.cycleRecent(1) }.shortcut(.recentTab)
                Button("Previous Recent Tab") { own?.cycleRecent(-1) }.shortcut(.previousRecentTab)
                Button("Next Tab") { own?.cycle(1) }.shortcut(.nextTab)
                Button("Previous Tab") { own?.cycle(-1) }.shortcut(.previousTab)
                Button("Move Tab Up") { own?.moveSelected(by: -1) }.shortcut(.moveTabUp)
                Button("Move Tab Down") { own?.moveSelected(by: 1) }.shortcut(.moveTabDown)
                Button("Duplicate Tab") { if let t = own?.selected { browser.duplicate(t) } }.shortcut(.duplicateTab)
                Button("Rename Tab…") { if let t = own?.selected { Task { await RenameTab.ask(t, browser) } } }.shortcut(.renameTab)
                Button("Close Other Tabs") { own?.closeOtherTabs() }.shortcut(.closeOthers)
                Button("Close Tabs Below") { own?.closeTabsBelow() }.shortcut(.closeBelow)
                Divider()
                Button("Stop Agent") { browser.stopAgents() }.shortcut(.stopAgent)
                Divider()
                Button("Pick Color from Screen") { ScreenColorPicker.pick(browser) }.shortcut(.color)
                ForEach(1..<10) { n in
                    Button(n == 9 ? "Last Tab" : "Tab \(n)") { own?.select(number: n) }
                        .keyboardShortcut(KeyEquivalent(Character("\(n)")))
                }
            }
        }
    }
}

extension SamesameApp {
    private func window(_ b: Browser) -> some View {
        BrowserView()
            .environment(b)
            .frame(minWidth: 700, minHeight: 450)
            // A field that doesn't say what it is for makes macOS start its AutoFill helper, 11 MB until Blue quits.
            .textContentType(.URL)
            .background(WindowReader(browser: b))
            .modifier(WindowGlass())
    }
}

struct WebViewHost: NSViewRepresentable {
    let webView: WKWebView
    func makeNSView(context: Context) -> WKWebView { webView }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}

struct BrowserView: View {
    @Environment(Browser.self) private var browser
    @State private var sidebarPeek = false
    @Environment(\.openWindow) private var openWindow
    private var look = Look()
    @Environment(\.colorScheme) private var scheme

    /// While its edge is being dragged; the setting is written once, at the end.
    @State private var dragged: Double?
    private var sidebarWidth: Double { dragged ?? look.sidebarWidth }

    /// The chosen paint, or else the current site's own color.
    private var paint: some View { WindowPaint(paint: look.paint, site: look.siteTint ? browser.selected?.themeColor : nil) }

    private var sidebar: some View {
        Sidebar().frame(width: sidebarWidth).environment(\.colorScheme, look.paint.scheme(scheme))
            .overlay(alignment: look.sidebarRight ? .leading : .trailing) {
                Color.clear.frame(width: 9).contentShape(.rect)
                    .pointerStyle(.columnResize)
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                        .onChanged { dragged = Look.width(look.sidebarWidth, dragged: $0.translation.width, right: look.sidebarRight) }
                        .onEnded { _ in if let dragged { look.sidebarWidth = dragged }; dragged = nil })
                    .onTapGesture(count: 2) { look.sidebarWidth = Look.usualWidth }
                    .offset(x: look.sidebarRight ? -4 : 4)
            }
            .zIndex(1) // its edge lies over the page's
    }

    var body: some View {
        @Bindable var browser = browser
        let sidebarRight = look.sidebarRight, margin = look.margin, top = look.onTop
        let docked = browser.showSidebar && !top
        GeometryReader { g in
            // Chat takes about a third of the window, 280–380pt, so the page keeps most of the room.
            let chatWidth = min(380, max(280, g.size.width * 0.32))
            VStack(spacing: 0) {
                if top && browser.showSidebar { TopTabs().environment(\.colorScheme, look.paint.scheme(scheme)).zIndex(1) } // its lists hang over the page
                HStack(spacing: 0) {
                    // Never animate anything that changes the page's size: WebKit lays the whole page out again on
                    // every frame (⌘S took 0.6 s and 20 relayouts; without animation 40 ms and one).
                    if docked && !sidebarRight { sidebar }
                    Content()
                        .overlay { if let peek = browser.peek { PeekView(tab: peek).id(peek.id) } }
                        .frame(minWidth: 0, maxWidth: .infinity) // squeezes instead of pushing the sidebar off-screen
                        .padding(margin)
                        .padding(sidebarRight ? .trailing : .leading, docked ? -margin : 0)
                    if browser.chatOpen, browser.chatPane == nil {
                        ChatView()
                            .frame(width: chatWidth)
                            .background(.background, in: .rect(cornerRadius: look.corners)) // a card like the page's
                            .overlay { RoundedRectangle(cornerRadius: look.corners).stroke(.black.opacity(0.1), lineWidth: 0.5) }
                            .padding(.vertical, margin)
                            .padding(.trailing, docked && sidebarRight ? 0 : margin)
                            .padding(.leading, docked && sidebarRight ? margin : 0)
                    }
                    if docked && sidebarRight { sidebar }
                }
            }
        }
        .quickLookPreview($browser.looking)
        // Hidden sidebar appears, at once, when the pointer touches its window edge.
        .overlay(alignment: top ? .top : sidebarRight ? .trailing : .leading) {
            if !browser.showSidebar {
                if sidebarPeek, top {
                    TopTabs().padding(.bottom, 6).environment(\.colorScheme, look.paint.scheme(scheme))
                        .background { paint.background(.regularMaterial) }.shadow(radius: 12)
                        .onHover { if !$0 { sidebarPeek = false } }
                } else if sidebarPeek {
                    Sidebar()
                        .frame(width: look.sidebarWidth)
                        .environment(\.colorScheme, look.paint.scheme(scheme))
                        .background { paint.background(.regularMaterial) }
                        .clipShape(.rect(cornerRadius: 12))
                        .shadow(radius: 12)
                        .padding(6)
                        .onHover { if !$0 { sidebarPeek = false } }
                } else {
                    // Wider than the gap beside the page: a quick hand leaves the window before 6 points are noticed.
                    // On the right the page's scroll bar is there.
                    WindowEdge { sidebarPeek = true }.frame(width: top ? nil : sidebarRight ? 6 : 16, height: top ? 6 : nil)
                }
            }
        }
        .overlayPreferenceValue(DownloadsSpot.self) { FlightLayer(spot: $0) }
        .overlay { Color.black.opacity(browser.store.littleInFront ? 0.25 : 0).allowsHitTesting(false) } // behind a little window
        .animation(.easeOut(duration: 0.15), value: browser.store.littleInFront)
        .overlay { CommandLayer() }
        .overlay(alignment: .bottom) {
            if let toast = browser.toast {
                Text(toast).padding(.horizontal, 16).padding(.vertical, 8)
                    .panel(.capsule)
                    .padding(.bottom, ReadAloud.shared.tab == nil ? 24 : 72)
                    .transition(.opacity)
            }
        }
        .animation(.snappy, value: browser.toast)
        .overlay(alignment: .bottom) { ReadAloudBar().padding(.bottom, 20) }
        .overlay(alignment: .bottom) {
            Group { if let r = browser.textResult { TextResultCard(result: r) } else if let p = browser.linkPreview { LinkPreviewCard(preview: p) } else if browser.askLine, !browser.hidesPrivate { AskLine() } }
                .padding(.horizontal, 12)
                .padding(sidebarRight ? .trailing : .leading, docked ? sidebarWidth : 0) // over the page, not the sidebar
        }
        // An outside agent (MCP / CLI) wants to act: a card, answered here.
        .overlay(alignment: .bottom) {
            if !browser.isFront || browser.hidesPrivate { // the sidebar says that an agent waits
            } else if let a = browser.agentApproval {
                ApprovalCard(approval: a)
                .padding(.bottom, 70)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            } else if let h = browser.handoffs.first(where: { $0.tab.id == browser.selectedID }) ?? browser.handoffs.first {
                HandoffCard(handoff: h)
                    .padding(.horizontal, 12)
                    .padding(sidebarRight ? .trailing : .leading, docked ? sidebarWidth : 0) // over the page, not the sidebar
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            } else if let t = browser.selected, !t.drafts.isEmpty {
                DraftCard(tab: t).id(t.id)
                    .padding(.horizontal, 12)
                    .padding(sidebarRight ? .trailing : .leading, docked ? sidebarWidth : 0)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.snappy, value: browser.agentApproval?.id)
        .animation(.snappy, value: browser.handoffs.map(\.id))
        .animation(.snappy, value: browser.selected?.drafts.isEmpty)
        // A click into the inactive window acts right away (tab, folder, button), not just focuses it —
        // with windows side by side, most clicks into Blue come from another app.
        .allowsWindowActivationEvents()
        .background {
            ForEach(browser.tabs.filter { $0.translation != nil }) { tab in
                Color.clear.translationTask(tab.translation) { await Translate.run($0, tab, browser) }
            }
        }
        // Traffic lights only show together with the sidebar (docked or peeking).
        .background(TrafficLights(hidden: !browser.showSidebar && !sidebarPeek))
        .background { paint }
        .sheet(isPresented: Bindable(browser).showImport) { ImportView() }
        .sheet(isPresented: Bindable(browser).showWelcome) { WelcomeView() }
        .task {
            guard browser.isMain else { return }
            if browser.store.openWindow == nil {
                browser.store.openWindow = { id in if let id { openWindow(id: "more", value: id) } else { openWindow(id: "main") } }
                for w in browser.store.windows.dropFirst() { openWindow(id: "more", value: w.id!) }
            }
            if !UserDefaults.standard.bool(forKey: ImportView.offeredKey) { browser.showWelcome = true }
            guard Bundle.main.bundleIdentifier == "app.samesame.browser" else { return } // not in tests
            try? await Task.sleep(for: .seconds(3)) // the first page comes first
            if browser.commandBar == nil, !Task.isCancelled { CommandBar.warmUp(browser) }
        }
        .sheet(isPresented: Bindable(browser).showArchive) {
            VStack(spacing: 0) {
                ArchiveList()
                HStack { Spacer(); Button("Done") { browser.showArchive = false }.keyboardShortcut(.cancelAction) }
                    .padding([.horizontal, .bottom], 12)
            }
        }
        .sheet(isPresented: Bindable(browser).editingBoost) {
            if let host = Browser.boostHost(browser.selected?.url) { BoostEditor(host: host) }
        }
        .ignoresSafeArea()
    }
}

struct Content: View {
    @Environment(Browser.self) private var browser
    private var look = Look()

    var body: some View {
        if let tab = browser.selected {
            let panes = browser.shown(tab), split = browser.split(of: tab.id) != nil
            HStack(spacing: max(2, look.margin)) {
                ForEach(panes) { t in // changing places, each keeps its page
                    Pane(tab: t, split: split)
                        .frame(maxWidth: t.chatID != nil && panes.contains { $0.chatID == nil } ? 440 : .infinity) // a chat needs less than a page
                }
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { (browser.contentFrame, browser.contentWidth) = ($0, $0.width) }
        } else {
            Color(nsColor: .windowBackgroundColor)
                .overlay { CommandBar(home: true) }
                .clipShape(.rect(cornerRadius: look.corners))
                .overlay { RoundedRectangle(cornerRadius: look.corners).stroke(.black.opacity(0.1), lineWidth: 0.5) }
        }
    }
}

/// One web page card. In a split the bars of the others are dimmed.
struct Pane: View {
    @Environment(Browser.self) private var browser
    let tab: Tab
    let split: Bool
    @State private var revealBar = false
    @AppStorage("pageCorners") private var corners = 12.0
    @AppStorage(Prefs.bookmarksBar) private var bookmarksBar = false

    var body: some View {
        let active = tab.id == browser.selectedID
        let barSpace = browser.focusMode ? 0 : AddressBar.height
        VStack(spacing: 0) {
            if !browser.focusMode { bar.zIndex(1) } // its tooltips hang over the page
            if bookmarksBar, !browser.focusMode, !split { BookmarksBar(tab: tab) }
            if tab.isInternal {
                Group {
                    if tab.chatID != nil { ChatPane(tab: tab) } else if let id = tab.noteID { NoteView(tab: tab, note: browser.store.note(id)) } else if tab.url == Tab.historyURL { HistoryView() } else if tab.url == Tab.bookmarksURL { BookmarksView() } else if tab.url == Tab.journalURL { JournalView() } else { SettingsView() }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity).background(.background)
                .modifier(DropOnPane(browser: browser, tab: tab))
            } else {
                WebViewHost(webView: tab.webView).id(tab.id)
                    .overlay { if let c = tab.cover { PageCover(image: c) } }
                    .overlay { if let e = tab.loadError { LoadErrorView(error: e, retry: { tab.reload() }, trust: {
                        Task { if await Certificates.ask(e, isPrivate: tab.isPrivate, in: tab.webView.window) { tab.reload() } }
                    }, copy: tab.copyHere?.day) { tab.copy?.shown = true } } }
                    .overlay { if let c = tab.copyHere, c.shown { CopyView(copy: c) { tab.copy?.shown = false } } }
            }
        }
            .overlay(alignment: .top) {
                if tab.isLoading {
                    GeometryReader { g in
                        Rectangle().fill(Color.accentColor).frame(width: g.size.width * tab.progress, height: 2)
                    }
                    .frame(height: 2)
                    .animation(.linear(duration: 0.2), value: tab.progress)
                    .padding(.top, barSpace)
                }
            }
            .overlay { if let c = browser.capture, c.tab === tab { CaptureOverlay(capture: c).padding(.top, barSpace) } }
            .overlay(alignment: .topTrailing) { if active, browser.findOpen, !tab.isInternal { FindBar(tab: tab).padding(.top, barSpace) } }
            .overlay(alignment: .topTrailing) { if let n = tab.newsHere, n.at != nil { NewsBar(tab: tab, news: n).padding(.top, barSpace + (active && browser.findOpen ? 48 : 0)) } }
            // Focus mode: the address bar slides in over the page when the pointer reaches the top edge.
            .overlay(alignment: .top) {
                if browser.focusMode {
                    if revealBar {
                        bar
                            .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
                            .onHover { if !$0, browser.keeping == nil { withAnimation(.snappy) { revealBar = false } } }
                            .onChange(of: browser.keeping) { if browser.keeping == nil { withAnimation(.snappy) { revealBar = false } } }
                            .transition(.move(edge: .top).combined(with: .opacity))
                    } else {
                        Color.clear.frame(height: 6).contentShape(.rect)
                            .onHover { if $0 { withAnimation(.snappy) { revealBar = true } } }
                    }
                }
            }
            .clipShape(.rect(cornerRadius: corners))
            .overlay { RoundedRectangle(cornerRadius: corners).stroke(.black.opacity(0.1), lineWidth: 0.5) } // hairline edge
            .overlay {
                if let place = browser.dropBeside, place.tab == tab.id {
                    HStack(spacing: 0) {
                        if place.left == false { Color.clear }
                        RoundedRectangle(cornerRadius: corners).fill(Color.accentColor.opacity(0.18))
                            .overlay { Text(place.left == nil ? "Swap Places" : "Open Beside").font(.headline).fixedSize().padding(.horizontal, 16).padding(.vertical, 8).panel(.capsule) }
                        if place.left == true { Color.clear }
                    }
                    .allowsHitTesting(false)
                }
            }
    }

    @ViewBuilder private var bar: some View {
        if tab.chatID != nil { ChatBar(tab: tab) } else if let id = tab.noteID { NoteBar(tab: tab, note: browser.store.note(id)) } else { AddressBar(tab: tab, split: split) }
    }
}

/// Peek: a link opened in a card over its page. The sidebar stays as it is; another tab leaves the card waiting on this one.
struct PeekView: View {
    @Environment(Browser.self) private var browser
    @Environment(\.colorScheme) private var scheme
    let tab: Tab
    /// It is on its way to being a tab.
    @State private var grows = false
    private let look = Look()

    /// A tenth of the page is left on each side, and nearly nothing above and below.
    static func card(in size: CGSize) -> CGRect { CGRect(origin: .zero, size: size).insetBy(dx: (size.width * 0.1).rounded(), dy: 6) }

    private func expand() {
        if browser.growsPeeks { grows = true } else { browser.expandPeek() }
    }

    /// The tab is already where it belongs: the card goes at once.
    private func arrive() {
        guard browser.peek === tab else { return grows = false } // another page came into the card meanwhile
        browser.expandPeek()
    }

    var body: some View {
        Group { // the shade only fades, the card comes up too
            Color.black.opacity(grows ? 0 : 0.45).animation(.snappy(duration: 0.3), value: grows)
                .clipShape(.rect(cornerRadius: look.corners))
                .onTapGesture { if !grows { browser.closePeek() } }
                .transition(.opacity)
            if grows {
                let size = browser.contentFrame.size
                GrowingPane(tab: tab, from: Self.card(in: size), to: CGRect(origin: .zero, size: size), done: arrive)
            } else {
                GeometryReader { g in
                    let r = Self.card(in: g.size)
                    page.frame(width: r.width, height: r.height).position(x: r.midX, y: r.midY)
                }
                .transition(.scale(scale: 0.96).combined(with: .opacity))
            }
        }
    }

    private var page: some View {
        let (color, dark) = AddressBar.paint(tab, scheme)
        let fg = dark ? Color.white : Color.black, name = AddressBar.parts(tab.url)
        return VStack(spacing: 0) {
            CardBar(tab: tab) {
                Text("\(Text(name.0).foregroundStyle(fg.opacity(0.45)))\(Text(name.1).foregroundStyle(fg.opacity(0.92)))")
                    .font(.system(size: 14)).lineLimit(1).padding(.leading, 6)
                Spacer(minLength: 8)
                BarButton(icon: "arrows-out-simple", help: L("Open as Tab"), fg: fg) { expand() }
                BarButton(icon: "square-split-horizontal", help: L("Open in Split View"), fg: fg) { browser.peekBeside() }
                BarButton(icon: "x", help: L("Close (Esc)"), fg: fg) { browser.closePeek() }
            }
            WebViewHost(webView: tab.webView).id(tab.id)
        }
        .background(color)
        .clipShape(.rect(cornerRadius: look.corners))
        .overlay { RoundedRectangle(cornerRadius: look.corners).stroke(fg.opacity(0.12), lineWidth: 0.5) }
        .shadow(color: .black.opacity(0.35), radius: 24, y: 6)
    }
}

/// The bar of a page on its own, a peek's or a little window's, in the page's colour: the way back, forward and again, then what is given.
struct CardBar<Rest: View>: View {
    @Environment(\.colorScheme) private var scheme
    let tab: Tab
    @ViewBuilder let rest: Rest

    var body: some View {
        let (color, dark) = AddressBar.paint(tab, scheme)
        let fg = dark ? Color.white : Color.black
        HStack(spacing: 4) {
            BarButton(icon: "arrow-left", help: L("Back"), fg: fg) { tab.webView.goBack() }.disabled(!tab.canGoBack)
            BarButton(icon: "arrow-right", help: L("Forward"), fg: fg) { tab.webView.goForward() }.disabled(!tab.canGoForward)
            BarButton(icon: tab.isLoading ? "x" : "arrow-clockwise", help: tab.isLoading ? L("Stop") : L("Reload"), fg: fg) { if tab.isLoading { tab.webView.stopLoading() } else { tab.reload() } }
            rest
        }
        .foregroundStyle(fg.opacity(0.85))
        .padding(.horizontal, 7).frame(height: AddressBar.height)
        .background(color)
        .animation(.easeInOut(duration: 0.25), value: tab.themeColor)
        .overlay(alignment: .bottomLeading) {
            GeometryReader { g in
                fg.opacity(0.1)
                if tab.isLoading { Color.accentColor.frame(width: g.size.width * tab.progress, height: 2).offset(y: -1).animation(.linear(duration: 0.2), value: tab.progress) }
            }
            .frame(height: 1)
        }
        .zIndex(1) // its tooltips hang over the page
    }
}

struct FindBar: View {
    @Environment(Browser.self) private var browser
    let tab: Tab
    @State private var query = ""
    @State private var count: Int?
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            TextField("Find on page", text: $query)
                .textFieldStyle(.plain).frame(width: 200)
                .focused($focused)
                .onKeyPress(.return, phases: .down) { press in
                    find(backwards: press.modifiers.contains(.shift))
                    return .handled
                }
                .onExitCommand { browser.findOpen = false }
                .onChange(of: query) { browser.findText = query; find(backwards: false) }
                .onChange(of: browser.findStep) { find(backwards: $1 < $0) }
            if let count { Text(count == 0 ? L("Not found") : count > 999 ? "999+" : "\(count)").font(.caption).monospacedDigit().foregroundStyle(.secondary) }
            HStack(spacing: 0) {
                Button { find(backwards: true) } label: { Icon("caret-up", size: 13) }.tip(L("Previous match")).disabled(count ?? 0 == 0)
                Button { find(backwards: false) } label: { Icon("caret-down", size: 13) }.tip(L("Next match")).disabled(count ?? 0 == 0)
                Button { browser.findOpen = false } label: { Icon("x", size: 13) }.tip(L("Close find"))
            }
        }
        .buttonStyle(Lit(side: 26))
        .padding(.leading, 12).padding(.trailing, 6).frame(height: 38)
        .panel(.rect(cornerRadius: 12))
        .padding(10)
        .onAppear { query = browser.findText; focused = true }
    }

    private func find(backwards: Bool) {
        guard !query.isEmpty else { count = nil; return }
        let config = WKFindConfiguration()
        config.backwards = backwards
        config.wraps = true
        Task {
            let query = query
            let found = (try? await tab.webView.find(query, configuration: config))?.matchFound == true
            let n = found ? await Self.count(query, in: tab.webView) : 0
            if query == self.query { count = n }
        }
    }
}

extension FindBar {
    /// How often it is on the page. WebKit finds, but doesn't count.
    static func count(_ text: String, in page: WKWebView) async -> Int {
        let js = "const t = document.body.innerText.toLowerCase(), q = text.toLowerCase(); let n = 0; for (let i = t.indexOf(q); i >= 0 && n < 1000; i = t.indexOf(q, i + q.length)) n++; return n"
        // At least the one found: it may be in a field or a frame.
        return max(1, (try? await page.callAsyncJavaScript(js, arguments: ["text": text], contentWorld: .defaultClient)) as? Int ?? 1)
    }
}

/// A view of its own: the window isn't drawn again when the bar opens.
private struct CommandLayer: View {
    @Environment(Browser.self) private var browser
    var body: some View { if browser.commandBar != nil, browser.selected != nil { CommandBar() } } // without a tab the start page has the field
}

struct CommandBar: View {
    /// On the start page (StartPage.swift), not over a page.
    var home = false
    @Environment(Browser.self) private var browser
    @State private var text = ""
    @State private var highlighted = 0 // 0 = the typed text itself, 1... = suggestions
    @State private var searches: [String] = []
    /// Web servers on this Mac, when the text asks for them (LocalServers.swift).
    @State private var servers: [LocalServer] = []
    /// The tallest the list has been since it opened: centered by that, the field stays put while typing shortens the list.
    @State private var tallest: CGFloat = 0
    @State private var room: CGFloat = 0
    /// Tab: the list shows every command.
    @State private var acting = false
    /// Where the pointer was: a row that appears under a resting pointer isn't chosen.
    @State private var pointer = NSEvent.mouseLocation
    @FocusState private var focused: Bool

    var body: some View {
        let splitting = !home && browser.commandBar == .split, resting = text.isEmpty && !acting
        let commands = !splitting && Prefs.on(Prefs.fieldCommands)
        let local = browser.hidesPrivate ? (splitting || text.isEmpty ? [] : Self.answers(browser, text) + Self.actions(browser, matching: text))
            : splitting ? Self.beside(browser, text) : home && resting ? browser.newTabPrivate ? [] : browser.recentTabs() : browser.commandBar == .newTab && text.isEmpty ? browser.startSuggestions()
            : Self.answers(browser, text) + Self.actions(browser, matching: text) + Self.with(servers, browser.suggestions(for: text)) + (text.count > 1 ? Self.notes(browser, text.lowercased()) : [])
        let suggestions = acting ? Self.commands(browser, matching: text) : local + searches.prefix(max(3, 8 - local.count)).map {
            Suggestion(url: Prefs.engine.url($0), title: $0, isSearch: true)
        }
        let ask = splitting || acting ? nil : askRow
        ZStack(alignment: .top) {
            if !home { Color.black.opacity(0.12).onTapGesture { browser.commandBar = nil } }
            VStack(spacing: 6) {
                TextField("", text: $text, prompt: Text(acting ? "Find an action" : splitting ? "Add to Split View" : home && browser.newTabPrivate ? "Private tab: search or enter URL" : home && AI.level != .off ? "Search, enter URL or ask" : "Search or enter URL").foregroundStyle(Color.primary.opacity(0.3)))
                    .textFieldStyle(.plain).font(.system(size: 20))
                    .accessibilityLabel(acting ? "Find an action" : "Search or enter URL")
                    .focused($focused)
                    .onSubmit { choose(suggestions + [ask].compactMap(\.self)) }
                    .onKeyPress(.tab) {
                        if commands { act(!acting) }
                        return .handled
                    }
                    .onKeyPress(.return, phases: .down) { press in
                        guard press.modifiers.contains(.shift), !splitting, !acting, Prefs.on(Browse.instant), let url = SearchEngine.topResult(text) else { return .ignored }
                        browser.go(url)
                        return .handled
                    }
                    .onExitCommand { if !home { browser.commandBar = nil } else if !resting { act(false) } else { browser.leaveStartPage() } }
                    .onKeyPress(.downArrow) { highlighted = min(highlighted + 1, suggestions.count + (ask == nil ? 0 : 1)); return .handled }
                    .onKeyPress(.upArrow) { highlighted = max(highlighted - 1, 0); return .handled }
                    // "pri" → Print is preselected; anything else keeps Enter = go to what was typed.
                    .onChange(of: text) {
                        pointer = NSEvent.mouseLocation
                        if acting { return highlighted = 1 }
                        let first = Self.actions(browser, matching: text).first?.title.lowercased()
                        let typed = text.trimmingCharacters(in: .whitespaces).lowercased()
                        highlighted = !typed.isEmpty && first?.hasPrefix(typed) == true || !Self.answers(browser, text).isEmpty ? 1 : 0
                        if splitting { highlighted = Self.firstBeside(browser, text) }
                        else if text.isEmpty { highlighted = atRest }
                    }
                    .padding(.trailing, commands ? 110 : 0)
                    .overlay(alignment: .trailing) {
                        if commands {
                            Button { act(!acting) } label: {
                                HStack(spacing: 8) { Text(acting ? "Back" : "Actions").font(.system(size: 14)); KeyCap("⇥") }.contentShape(.rect)
                            }
                            .buttonStyle(.plain).foregroundStyle(Color.primary.opacity(0.75)).fixedSize()
                        }
                    }
                    .padding(.leading, 11).padding(.trailing, 10).frame(height: 46)
                if !suggestions.isEmpty {
                    ScrollViewReader { scroll in
                        ScrollView {
                            VStack(spacing: 0) {
                                ForEach(Array(suggestions.enumerated()), id: \.element.id) { i, s in
                                    CommandRow(suggestion: s, chosen: highlighted == i + 1, splitting: splitting)
                                        .onTapGesture { highlighted = i + 1; choose(suggestions) }
                                        .onContinuousHover { phase in
                                            guard case .active = phase, NSEvent.mouseLocation != pointer else { return }
                                            pointer = NSEvent.mouseLocation
                                            highlighted = i + 1
                                        }
                                }
                            }
                        }
                        .scrollIndicators(.never).scrollBounceBehavior(.basedOnSize)
                        .frame(height: CGFloat(min(suggestions.count, 8)) * CommandRow.height)
                        .onChange(of: highlighted) {
                            // Rows under the pointer move when the list scrolls: that isn't a choice.
                            pointer = NSEvent.mouseLocation
                            if suggestions.indices.contains(highlighted - 1) { scroll.scrollTo(suggestions[highlighted - 1].id) }
                        }
                    }
                }
                if let ask {
                    Button { choose([ask], at: 1) } label: { CommandRow(suggestion: ask, chosen: highlighted == suggestions.count + 1, splitting: false) }
                        .buttonStyle(.plain).keyboardShortcut(.return, modifiers: .command)
                }
            }
            .task(id: text) {
                // The engine's own suggestions, only when that setting is on; typing on cancels the fetch.
                let q = text.trimmingCharacters(in: .whitespaces)
                guard !acting, Prefs.suggestsSearches, q.count > 1, !q.contains(".") || q.contains(" ") else { searches = []; return }
                try? await Task.sleep(for: .milliseconds(120))
                guard !Task.isCancelled else { return }
                let found = await Prefs.engine.suggestions(q)
                if !Task.isCancelled { searches = found }
            }
            .task(id: acting ? nil : LocalServer.ports(for: text)) {
                let ports = acting || splitting ? nil : LocalServer.ports(for: text), found = if let ports { await LocalServer.find(ports) } else { [LocalServer]() }
                if !Task.isCancelled { servers = found }
            }
            .padding(6).frame(maxWidth: 560)
            .panel(.rect(cornerRadius: 20), shadow: home ? 8 : 24)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { if !acting { tallest = max(tallest, $0) } }
            // An address being edited starts with a short list that grows: room for it is kept from the start.
            .padding(.top, home ? 0 : max(12, (room - max(tallest, browser.commandBar == .edit ? 360 : 0)) / 2))
            .modifier(Home(on: home, room: room, below: resting && !browser.newTabPrivate && !browser.hidesPrivate))
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { room = $0 }
        .onChange(of: browser.commandBar, initial: true) { old, new in
            if home {
                if new != nil { browser.commandBar = nil } else if old != nil { return } // asked for again: only the keyboard goes there
            }
            text = browser.commandBar == .edit ? browser.selected?.url?.absoluteString ?? "" : ""
            highlighted = browser.commandBar == .split ? Self.firstBeside(browser, "") : atRest
            focused = true
            // On the bar's first frame the field may not be in the window yet and the request is lost
            // (the page keeps the keyboard): ask again on the next pass.
            DispatchQueue.main.async { focused = false; focused = true }
        }
    }

    /// Its first opening took twice as long as the next ones: macOS gets glass and text input ready then. This does it
    /// ahead, in a window that is never shown.
    static func warmUp(_ browser: Browser) {
        let host = NSHostingView(rootView: CommandBar().environment(browser))
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 700), styleMask: .borderless, backing: .buffered, defer: true)
        w.isReleasedWhenClosed = false
        w.contentView = host
        host.layoutSubtreeIfNeeded()
        func field(_ v: NSView) -> NSTextField? { v as? NSTextField ?? v.subviews.lazy.compactMap(field).first }
        w.makeFirstResponder(field(host))
        w.close()
    }

    /// Before anything is typed: the tab you were in last, one ↩ away.
    private var atRest: Int { !home && !browser.hidesPrivate && browser.commandBar == .newTab && browser.startSuggestions().first?.tab != nil ? 1 : 0 }

    /// Last under what is typed: the agent gets it.
    private var askRow: Suggestion? {
        let q = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard home || browser.commandBar == .newTab, q.count > 1, !browser.newTabPrivate, AI.level != .off else { return nil }
        return Suggestion(url: URL(string: "samesame://ask")!, title: L("Ask “\(q)”"), action: { [browser] in
            browser.ask(q, about: nil)
        }, section: "Ask")
    }

    private func act(_ on: Bool) {
        (acting, text, searches, highlighted) = (on, "", [], on ? 1 : atRest)
        focused = true
    }

    /// What may open beside this page: a chat, a note, the other tabs last used first; typed words look through all of it and the history.
    static func beside(_ b: Browser, _ text: String) -> [Suggestion] {
        guard let tab = b.selected else { return [] }
        let q = text.trimmingCharacters(in: .whitespaces).lowercased(), mine = b.panes(tab)
        var out: [Suggestion] = []
        func own(_ url: String, _ name: String, _ icon: String, _ open: @escaping @MainActor () -> Void) {
            if q.isEmpty || name.lowercased().hasPrefix(q) { out.append(Suggestion(url: URL(string: url)!, title: name, action: open, section: icon)) }
        }
        if AI.level != .off, !mine.contains(where: { $0.chatID != nil }) { own("samesame://chat", L("Chat"), "Ask") { b.openChatPane(beside: tab) } }
        own("samesame://note", L("New note"), "Note") { b.newNote(beside: tab) }
        let open = q.isEmpty ? b.splitCandidates.compactMap { t in t.url.map { Suggestion(url: $0, title: t.displayTitle, tab: t) } }
            : b.suggestions(for: text).filter { s in !mine.contains { $0 === s.tab } }
        return out + open + notes(b, q).filter { n in !(mine.map(\.url) + open.map(\.url)).contains(n.url) }
    }
    /// The last used tab is one ↩ away; what is typed goes by its own words unless one of ours is meant.
    static func firstBeside(_ b: Browser, _ text: String) -> Int {
        let all = beside(b, text)
        return text.isEmpty ? (all.firstIndex { $0.tab != nil } ?? 0) + 1 : all.first?.action != nil ? 1 : 0
    }
    /// Notes that aren't open too: their tab is the only other way to them.
    static func notes(_ b: Browser, _ q: String) -> [Suggestion] {
        b.hidesPrivate || q.count == 1 ? [] : b.store.recentNotes(q).filter { n in !b.tabs.contains { $0.noteID == n.id } }.map { Suggestion(url: Tab.noteURL($0.id), title: $0.title) }
    }

    static func answers(_ b: Browser, _ text: String) -> [Suggestion] {
        guard b.commandBar == .newTab || b.selectedID == nil, Prefs.on(Prefs.fieldAnswers) else { return [] }
        return Answers.for(text).map { a in
            Suggestion(url: URL(string: "samesame://answer/" + (a.copied.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""))!, title: a.shown, action: {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(a.copied, forType: .string)
                b.show(L("Copied \(a.copied)"))
            }, glyph: a.glyph)
        }
    }

    /// The servers over the pages; one that is open in a tab, or a page of history at the same address, isn't there twice.
    static func with(_ servers: [LocalServer], _ pages: [Suggestion]) -> [Suggestion] {
        let open = Set(pages.filter { $0.tab != nil }.map(\.url))
        let new = servers.filter { !open.contains($0.url) }.map { Suggestion(url: $0.url, title: "localhost:\($0.port)", section: "Server", place: $0.place) }
        return new + pages.filter { p in !new.contains { $0.url == p.url } }
    }

    /// Commands matching the typed text ("read", "split", "print"…), shown above pages.
    static func actions(_ b: Browser, matching text: String) -> [Suggestion] {
        let q = text.trimmingCharacters(in: .whitespaces).lowercased()
        guard q.count >= 2, b.commandBar != .edit, Prefs.on(Prefs.fieldCommands) else { return [] }
        return Array(commands(b, matching: text).prefix(3))
    }

    /// Every command, or those with the typed text in their name.
    static func commands(_ b: Browser, matching text: String) -> [Suggestion] {
        let q = text.trimmingCharacters(in: .whitespaces).lowercased()
        let tab = b.selected
        let all: [(String, @MainActor () -> Void)] = [
            ("New Private Tab", { b.newTab(isPrivate: true) }),
            ("Start Page", { b.openStartPage() }),
            ("New Note", { b.newNote() }),
            ("Reopen Closed Tab", { b.reopenClosed() }),
            ("Close Tab", { if let tab { b.close(tab) } }),
            ("Copy Link", { b.copyURL() }),
            ("Send to iPhone via Safari", { if let tab { b.sendToPhone(tab) } }),
            ("Pin / Unpin Tab", { if let tab { b.setKind(tab, tab.kind == .today ? .pinned : .today) } }),
            ("Add to Favorites", { if let tab { b.setKind(tab, .favorite) } }),
            ("Split View", { if let tab { DispatchQueue.main.async { b.toggleSplit(tab) } } }),
            ("Capture", { b.startCapture() }),
            ("Site Controls", { b.sitePanel = tab?.id }),
            ("Reader", { if let tab { Reader.toggle(tab, b) } }),
            ("Read Aloud", { if let tab { ReadAloud.toggle(tab, b) } }),
            ("Translate Page", { if let tab { Translate.toggle(tab, b) } }),
            ("Translate Video", { if let tab { Task { await Extensions.shared.translateVideo(in: tab) } } }),
            ("Boost This Site", { b.editingBoost = true }),
            ("Watch This Page", { if let tab { Watching.start(tab, b) } }),
            (tab.map { $0.isPlain($0.url) } == true ? "Turn Blue's Changes Back On" : "Open Without Blue's Changes", { tab?.togglePlain() }),
            ("Print", { b.printPage() }),
            ("Find in Page", { b.findOpen = true }),
            ("Focus Mode", { b.focusMode.toggle() }),
            (b.store.hidesByHand ? "Show Private Things" : "Hide Private Things", { b.toggleHiding() }),
            ("Toggle Sidebar", { b.showSidebar.toggle() }),
            ("Pick Color from Screen", { ScreenColorPicker.pick(b) }),
            ("New Little Window", { Little.open(nil, browser: b) }),
            ("History", { b.openHistory() }),
            ("Agent Journal", { b.openJournal() }),
            ("Settings", { b.openSettings() }),
            ("Clear History", { b.clearHistory() }),
            ("Clear the Last Hour of History", { b.clearHistory(since: .now - 3600) }),
        ]
        return all.filter { q.isEmpty || $0.0.lowercased().contains(q) || named($0.0).lowercased().contains(q) }.map {
            Suggestion(url: URL(string: "samesame://action/" + $0.0.replacingOccurrences(of: " ", with: "-"))!, title: named($0.0), action: $0.1)
        }
    }

    private func choose(_ suggestions: [Suggestion], at row: Int? = nil) {
        let highlighted = row ?? highlighted
        guard highlighted > 0, suggestions.indices.contains(highlighted - 1) else {
            if !text.isEmpty { browser.go(Browser.url(from: text)) }
            return
        }
        let s = suggestions[highlighted - 1]
        if let action = s.action {
            browser.commandBar = nil
            if home { act(false) } // the start page stays
            action()
        } else if let tab = s.tab {
            if browser.commandBar == .split, let current = browser.selected { browser.split(current, with: tab, left: false) }
            browser.selectedID = tab.id
            browser.commandBar = nil
        } else {
            browser.go(s.url)
        }
    }
}

/// One line of the command bar: icon, name, address, and what Enter does.
struct CommandRow: View {
    static let height: CGFloat = 40
    let suggestion: Suggestion
    let chosen: Bool
    let splitting: Bool
    @Environment(\.colorScheme) private var scheme
    @AppStorage(Prefs.theme) private var color = "" // not all of Look: every setting read costs each row time

    init(suggestion: Suggestion, chosen: Bool, splitting: Bool) {
        (self.suggestion, self.chosen, self.splitting) = (suggestion, chosen, splitting)
    }

    var body: some View {
        let s = suggestion
        HStack(spacing: 10) {
            icon.frame(width: 26, height: 26)
                .background(chosen && s.action == nil && !s.isSearch ? .white : .clear, in: .rect(cornerRadius: 6))
            HStack(spacing: 12) {
                Text(s.title.isEmpty ? s.url.absoluteString : s.title).lineLimit(1)
                if let address = s.place ?? Self.address(s) { Text(address).opacity(0.65).lineLimit(1) }
            }
            Spacer(minLength: 12)
            if let hint { Text(hint).font(.system(size: 13)).opacity(chosen ? 0.8 : 0.5).fixedSize() }
            if chosen { KeyCap("↵") }
        }
        .font(.system(size: 14))
        .foregroundStyle(chosen ? Color.white : Color.primary)
        .padding(.leading, 8).padding(.trailing, 10).frame(height: Self.height)
        .background(chosen ? Self.fill(color) : .clear, in: .rect(cornerRadius: 11))
        .contentShape(.rect)
        .accessibilityElement(children: .combine).accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton)
    }

    @ViewBuilder private var icon: some View {
        let s = suggestion
        if let glyph = s.glyph { Text(glyph) } else if s.section == "Ask" { AgentMark(size: 16).environment(\.colorScheme, chosen ? .dark : scheme) } else if s.section == "Note" { Icon("note", size: 16).foregroundStyle(chosen ? Color.white : Color.secondary) } else if s.action != nil { Icon("lightning-fill", size: 16) } else if s.section == "Server" { Icon("terminal-window-fill", size: 16).foregroundStyle(chosen ? Color.black : Color.secondary) } else if s.isSearch {
            Icon("magnifying-glass", size: 16).foregroundStyle(.secondary)
        } else {
            Favicon(url: s.url.scheme == "samesame" ? s.url : s.url.host().flatMap { URL(string: "https://\($0)/favicon.ico") }, ephemeral: s.tab?.isPrivate == true, size: 18, live: s.tab?.shownIcon)
                .foregroundStyle(chosen ? Color.black : Color.primary)
                .environment(\.colorScheme, chosen ? .light : scheme) // it stands on white then
        }
    }

    private var hint: LocalizedStringKey? {
        let s = suggestion
        if s.glyph != nil { return "Copy" }
        if s.section == "Now" { return "Read" }
        if splitting { return chosen ? "Add" : nil }
        if s.section == "Ask", !chosen { return "⌘↩" }
        if s.tab != nil { return chosen ? "Switch to Tab" : "Open Tab" }
        return nil
    }

    /// "github.com/apple/swift": no https, www or query.
    static func address(_ s: Suggestion) -> String? {
        guard s.action == nil, !s.isSearch, !s.title.isEmpty, let host = s.url.host(), s.url.scheme != "samesame" else { return nil }
        let path = s.url.path()
        return (host.hasPrefix("www.") ? String(host.dropFirst(4)) : host) + (path == "/" ? "" : path.removingPercentEncoding ?? path)
    }

    /// The window's own color when white text reads on it, else a calm blue.
    static func fill(_ hex: String) -> Color {
        let own = Paint.rgb(hex).flatMap { 0.299 * $0.x + 0.587 * $0.y + 0.114 * $0.z < 0.55 ? $0 : nil }
        let c = own ?? Paint.RGB(0.267, 0.4, 0.49)
        return Color(red: c.x, green: c.y, blue: c.z)
    }
}

/// Boosts: custom CSS/JS for one site (subdomains included).
struct BoostEditor: View {
    @Environment(Browser.self) private var browser
    @Environment(\.dismiss) private var dismiss
    let host: String
    @State private var boost = Boost()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label { Text("Boost \(host)") } icon: { Icon("lightning-fill") }.font(.headline)
                Spacer()
                Toggle("Enabled", isOn: $boost.enabled).toggleStyle(.switch)
            }
            Text("CSS").font(.caption).foregroundStyle(.secondary)
            code($boost.css)
            Text("JavaScript (runs when the page is ready)").font(.caption).foregroundStyle(.secondary)
            code($boost.js)
            HStack {
                if browser.boosts[host]?.isEmpty == false {
                    Button("Delete Boost", role: .destructive) { browser.setBoost(nil, for: host); dismiss() }
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { browser.setBoost(boost, for: host); dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 520, height: 460)
        .onAppear { boost = browser.boosts[host] ?? Boost() }
    }

    private func code(_ text: Binding<String>) -> some View {
        TextEditor(text: text).font(.system(.body, design: .monospaced)).scrollContentBackground(.hidden)
            .padding(8).frame(minHeight: 120).background(.primary.opacity(0.06), in: .rect(cornerRadius: 8))
    }
}

/// The bar on top of each page: nav buttons, the site name in the middle, page tools on the right.
/// Tinted with the site's own color.
struct AddressBar: View {
    static let height: CGFloat = 40
    /// A pane under this width keeps only the buttons used most.
    static let narrow: CGFloat = 560
    /// The bars of the panes that don't have the keyboard.
    static let resting = 0.45
    @Environment(Browser.self) private var browser
    let tab: Tab
    let split: Bool
    @State private var hoverURL = false
    @State private var width: CGFloat = 0
    private var narrow: Bool { split && width < Self.narrow }
    @Environment(\.colorScheme) private var scheme
    @AppStorage("sidebarRight") private var sidebarRight = false
    @AppStorage("tabsOnTop") private var onTop = false
    /// They stand over this bar.
    private var trafficLights: Bool { sidebarRight && !onTop && browser.showSidebar }

    /// The page's own color, so the bar is a part of it; Blue's pages and the one about an error have the window's.
    static func paint(_ tab: Tab, _ scheme: ColorScheme) -> (color: Color, dark: Bool) {
        guard !tab.isInternal, tab.loadError == nil, let c = tab.themeColor?.usingColorSpace(.sRGB) else { return (Color(nsColor: .windowBackgroundColor), scheme == .dark) }
        return (Color(nsColor: c), 0.299 * c.redComponent + 0.587 * c.greenComponent + 0.114 * c.blueComponent < 0.55)
    }

    var body: some View {
        let (color, dark) = Self.paint(tab, scheme)
        let fg = dark ? Color.white : Color.black
        let (sub, site) = tab.isInternal ? ("", tab.displayTitle) : Self.parts(tab.url)
        let _ = browser.siteVersion
        let dev = !tab.isInternal && SiteControls.has(.developer, tab.url), keeping = browser.keeping == tab.id, lit = hoverURL || keeping // the star's panel hangs on it
        // What the buttons take on each side. The name stands in the middle of the whole bar, or of what is left when the pane is too small for that.
        let forward = tab.canGoForward || !split || width > 420 // three pages side by side leave no room for what can't be pressed
        let left: CGFloat = (trafficLights ? 124 : 60) + (forward ? 34 : 0)
        let right = (dev ? 220 : narrow ? 94 : 120) + (split ? CGFloat(PaneTools.count(browser.panes(tab).count, narrow: narrow) - (narrow ? 2 : 1)) * 34 : 0)
        let side = max(left, right), centered = !split || width - 2 * side > 180
        ZStack {
            // The site's name in the middle. Hover reveals a pill: copy the link on its left, bookmark on its right.
            HStack(spacing: 2) {
                if lit {
                    HoverIcon(symbol: "link", fg: fg, help: L("Copy link")) { copyLink() }
                }
                HStack(spacing: 4) {
                    if tab.isPrivate { Icon("eye-slash", size: 14).tip(L("Private tab: nothing is saved")) }
                    if tab.url?.scheme == "http" { Icon("warning-fill", size: 14).tip(L("Not secure")) }
                    if dev {
                        Text(tab.url?.absoluteString ?? "").font(.system(size: 13, design: .monospaced)).foregroundStyle(fg.opacity(0.85)).lineLimit(1)
                    } else {
                        Text("\(Text(narrow ? "" : sub).foregroundStyle(fg.opacity(0.45)))\(Text(site).foregroundStyle(fg.opacity(0.92)))")
                            .font(.system(size: 14)).lineLimit(1)
                            .overlay { if split { HalfHandle(tab: tab, browser: browser) { browser.selectedID = tab.id; browser.commandBar = .edit } } }
                    }
                }
                .padding(.horizontal, 6)
                .contentShape(.rect)
                .onTapGesture {
                    browser.selectedID = tab.id
                    browser.commandBar = .edit
                }
                if lit {
                    HoverIcon(symbol: browser.bookmarked(tab) != nil ? "star-fill" : "star", fg: fg, help: L("Bookmark")) { browser.keeping = keeping ? nil : tab.id }
                        .popover(isPresented: Binding(get: { keeping }, set: { if !$0, keeping { browser.keeping = nil } }), arrowEdge: .bottom) {
                            BookmarkPanel(tab: tab) { browser.keeping = nil }.appScheme()
                                .onDisappear { if browser.keeping == tab.id { browser.keeping = nil } } // another tab was opened
                        }
                }
            }
            .padding(3)
            .frame(height: 28)
            .background(fg.opacity(lit ? 0.06 : 0), in: .rect(cornerRadius: 8))
            .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hoverURL = h } }
            .padding(.leading, centered ? side : left).padding(.trailing, centered ? side : right)

            HStack(spacing: 0) {
                HStack(spacing: 4) {
                    Button { tab.webView.goBack() } label: { Icon("arrow-left", size: 17) }.accessibilityLabel("Back").modifier(KeyTip(Shortcuts.shared.tip(.back), leading: true))
                        .contextMenu { StepsMenu(tab: tab, back: true) }
                        .disabled(!tab.canGoBack)
                        .padding(.leading, trafficLights ? 57 : -7)
                    if forward {
                        Button { tab.webView.goForward() } label: { Icon("arrow-right", size: 17) }.accessibilityLabel("Forward").modifier(KeyTip(Shortcuts.shared.tip(.forward), leading: true))
                            .contextMenu { StepsMenu(tab: tab, back: false) }
                            .disabled(!tab.canGoForward)
                    }
                    Button { if tab.isLoading { tab.webView.stopLoading() } else { tab.reload() } } label: {
                        Icon(tab.isLoading ? "x" : "arrow-clockwise", size: tab.isLoading ? 17 : 15) // a whole circle looks larger than an arrow
                    }
                    .accessibilityLabel(tab.isLoading ? "Stop" : "Reload").modifier(KeyTip(tab.isLoading ? "Stop" : Shortcuts.shared.tip(.reload), leading: true))
                    .disabled(tab.isInternal)
                }
                .buttonStyle(Lit(side: 30, fg: fg)) // only these: the panels below would take it on too
                Spacer()
                // Page tools act on a web page; Blue's own pages (Settings) have none.
                HStack(spacing: 4) {
                    if !tab.isInternal { pageTools(fg, dev: dev) }
                    if !tab.isInternal || split { PaneTools(tab: tab, fg: fg, narrow: narrow) }
                }
                .padding(.trailing, -7)
            }
        }
        .buttonStyle(.plain)
        .font(.system(size: 13))
        .foregroundStyle(fg.opacity(0.85))
        .opacity(browser.selectedID != tab.id && browser.shown(tab).count > 1 ? Self.resting : 1)
        .padding(.horizontal, 14)
        .frame(height: Self.height)
        .onGeometryChange(for: CGFloat.self) { split ? $0.size.width : 0 } action: { width = $0 }
        .background { if dev { Hatching() } }
        .background(color)
        .animation(.easeInOut(duration: 0.25), value: tab.themeColor)
    }

    /// Three: Capture, Site Controls, Split View. Developer Mode adds Measure, the inspector and Copy URL.
    @ViewBuilder private func pageTools(_ fg: Color, dev: Bool) -> some View {
        if let id = Extensions.storeID(tab.url) {
            Button("Add to Blue") { Task { await Extensions.shared.installFromStore(id) } }
                .buttonStyle(.borderedProminent).controlSize(.small)
        }
        if let c = tab.copyHere, tab.loadError == nil, !c.shown { // the page is gone
            Button("What It Said") { tab.copy?.shown = true }.controlSize(.small).fixedSize().help("This page is gone. Blue has its text from \(c.day).")
        }
        if let n = tab.newsHere {
            BarButton(icon: "clock-counter-clockwise", help: L("Changed since \(n.day)"), fg: fg, active: n.at != nil) {
                if n.at == nil { Task { await browser.showNews(tab) } } else { browser.closeNews(tab) }
            }
            .overlay(alignment: .topTrailing) { if n.at == nil { Circle().fill(Color.accentColor).frame(width: 6, height: 6).padding(5).allowsHitTesting(false) } }
        }
        if tab.reader {
            BarButton(icon: "book-open-text-fill", help: L("Close Reader"), fg: fg) { Reader.toggle(tab, browser) }
        }
        if tab.offersTranslation {
            BarButton(icon: "translate", help: L("Translate Video"), fg: fg) { Task { await Extensions.shared.translateVideo(in: tab) } }
                .contextMenu { Button("Keep the Translator Ready") { UserDefaults.standard.set(true, forKey: Prefs.videosAlways); Extensions.shared.translateVideos(true) } }
                .onAppear { // it used to stand on the video
                    guard !UserDefaults.standard.bool(forKey: Prefs.videoHint) else { return }
                    UserDefaults.standard.set(true, forKey: Prefs.videoHint)
                    browser.show(L("The button that translates this video is in the address bar"))
                }
        }
        if tab.isPlain(tab.url) {
            BarButton(icon: "eraser-fill", help: L("Turn Blue's Changes Back On"), fg: fg) { tab.togglePlain() }
        }
        if dev {
            BarButton(icon: "ruler", help: L("Measure"), fg: fg) { Capture.measure(tab) }
            BarButton(icon: "code", help: Shortcuts.shared.tip(.inspector, L("Developer Tools")), fg: fg) { browser.selectedID = tab.id; browser.showInspector() }
            BarButton(icon: "link", help: Shortcuts.shared.tip(.copyURL), fg: fg) { copyLink() }
        }
        if !narrow { BarButton(icon: "camera", help: Shortcuts.shared.tip(.capture), fg: fg, active: browser.capture?.tab === tab) { browser.startCapture(tab) } }
        BarButton(icon: "site-controls", help: Shortcuts.shared.tip(.siteControls), fg: fg, active: browser.sitePanel == tab.id) {
            browser.selectedID = tab.id
            browser.sitePanel = browser.sitePanel == tab.id ? nil : tab.id
        }
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { Extensions.shared.buttonFrame = $0 }
        .popover(isPresented: Binding(get: { browser.sitePanel == tab.id }, set: { if !$0, browser.sitePanel == tab.id { browser.sitePanel = nil } }),
                 arrowEdge: .bottom) { SitePanel(tab: tab) }
        .popover(isPresented: Binding(get: { browser.qrTab == tab.id }, set: { if !$0 { browser.qrTab = nil } }), arrowEdge: .bottom) {
            if let url = tab.url { QRCodeView(url: CleanLinks.shared(url)) }
        }
    }

    /// The system share picker, opened where the pointer is (the menu it came from has closed).
    static func share(_ tab: Tab) {
        guard let url = tab.url, let window = tab.webView.window, let view = window.contentView else { return }
        let point = view.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        NSSharingServicePicker(items: [CleanLinks.shared(url)]).show(relativeTo: NSRect(origin: point, size: .zero), of: view, preferredEdge: .minY)
    }

    private func copyLink() {
        guard let url = tab.url else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(CleanLinks.shared(url).absoluteString, forType: .string)
        browser.show(L("Copied link"))
    }

    /// "https://calendar.google.com/x" → ("calendar.", "google.com"); www. dropped.
    static func parts(_ url: URL?) -> (String, String) {
        guard let url, url.host() != nil else { return ("", url?.absoluteString ?? L("Search or enter URL")) }
        let host = readable(url)
        let h = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        let site = host.split(separator: ".").suffix(Tab.site(url).split(separator: ".").count).joined(separator: ".")
        guard h.count > site.count, h.hasSuffix("." + site), Double(site.split(separator: ".").last ?? "") == nil else { return ("", h) }
        return (String(h.dropLast(site.count)), site)
    }

    /// Cyrillic names as they are written, "xn--…" for the rest: for a name that mixes alphabets, and for one that could be
    /// read as Latin ("сосо.com"), unless its ending is Cyrillic too.
    private nonisolated static func readable(_ url: URL) -> String {
        guard let plain = url.host(percentEncoded: false), let host = URLComponents(url: url, resolvingAgainstBaseURL: false)?.host else { return url.host() ?? "" }
        let labels = plain.split(separator: "."), names = host.split(separator: ".")
        guard labels.count == names.count else { return plain }
        let cyrillic = /[\p{Script=Cyrillic}0-9-]+/
        let own = names.last?.wholeMatch(of: cyrillic) != nil
        return zip(labels, names).map { label, name in
            name.wholeMatch(of: cyrillic) != nil && (own || name.contains { $0.isLetter && !"асԁеһіјӏорԛѕԝхуъьҽпгѵѡ".contains($0) }) ? name : label
        }.joined(separator: ".")
    }
}

/// Under the address bar (Settings → Appearance, off at first): single bookmarks as links, folders as menus.
struct BookmarksBar: View {
    @Environment(Browser.self) private var browser
    @Environment(\.colorScheme) private var scheme
    let tab: Tab

    var body: some View {
        let (color, dark) = AddressBar.paint(tab, scheme)
        let marks = browser.bookmarks
        let folders = marks.reduce(into: [String]()) { if !$0.contains($1.folder) { $0.append($1.folder) } }
        ScrollView(.horizontal) {
            HStack(spacing: 2) {
                ForEach(marks.filter { Self.loose($0.folder) }.prefix(40), id: \.url) { b in
                    Button { browser.go(b.url) } label: { chip { Favicon(url: b.url, size: 14); Text(b.title.isEmpty ? b.url.host() ?? "" : b.title).lineLimit(1).frame(maxWidth: 130, alignment: .leading).fixedSize() } }
                        .contextMenu {
                            Button("Open in New Tab") { browser.add(Tab(url: b.url), select: true) }
                            Button("Remove") { browser.deleteBookmarks([b.url]) }
                        }
                }
                ForEach(folders.filter { !Self.loose($0) }, id: \.self) { f in
                    Menu {
                        ForEach(marks.filter { $0.folder == f }, id: \.url) { b in Button(b.title.isEmpty ? b.url.host() ?? "" : b.title) { browser.go(b.url) } }
                    } label: { chip { Icon("folder", size: 14); Text(f).lineLimit(1) } }
                    .menuStyle(.button).menuIndicator(.hidden).fixedSize()
                }
                if marks.isEmpty { Text("\(Shortcuts.shared[.addBookmark]) puts the page you're on here").foregroundStyle(.secondary).padding(.horizontal, 8) }
            }
            .padding(.horizontal, 8)
        }
        .scrollIndicators(.never)
        .buttonStyle(.plain).font(.system(size: 12))
        .frame(height: 28)
        .background(color)
        .environment(\.colorScheme, dark ? .dark : .light) // the bar goes with the page, not the window
    }

    /// What browsers keep on their bar itself, and our own ⇧⌘D.
    static func loose(_ folder: String) -> Bool { folder == "Bookmarks" || folder.hasSuffix(" Bookmarks") }

    private func chip(@ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: 5, content: content).padding(.horizontal, 7).frame(height: 22).hoverRow()
    }
}

/// A toolbar button: 30pt square that lights up under the pointer and while its panel is open.
struct BarButton: View {
    let icon: String, help: String
    let fg: Color
    var active = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Icon(icon, size: 17)
        }
        .buttonStyle(Lit(side: 30, fg: fg, active: active)).modifier(KeyTip(help, off: active)).accessibilityLabel(help)
    }
}

/// A tooltip: the name and its shortcut as keys ("Split View, ⌃⌘\\"), below the button.
struct KeyTip: ViewModifier {
    let title: String, keys: [String]
    let off: Bool, leading: Bool
    @State private var shown = false
    @State private var pending: Task<Void, Never>?
    @Environment(\.colorScheme) private var scheme

    init(_ help: String, off: Bool = false, leading: Bool = false) {
        let parts = help.components(separatedBy: ", ")
        title = parts[0]
        keys = parts.count > 1 ? parts[1].map(String.init) : []
        self.off = off
        self.leading = leading
    }

    func body(content: Self.Content) -> some View {
        content
            .onHover { inside in
                pending?.cancel()
                shown = false
                guard inside else { return }
                pending = Task {
                    try? await Task.sleep(for: .milliseconds(450))
                    if !Task.isCancelled { shown = true }
                }
            }
            .simultaneousGesture(TapGesture().onEnded { pending?.cancel(); shown = false })
            .overlay(alignment: leading ? .topLeading : .topTrailing) {
                if shown, !off {
                    HStack(spacing: 8) {
                        Text(title).font(.system(size: 13, weight: .medium))
                        if !keys.isEmpty { HStack(spacing: 2) { ForEach(Array(keys.enumerated()), id: \.offset) { KeyCap($1) } } }
                    }
                    .foregroundStyle(Color.primary)
                    .padding(.leading, 9).padding(.trailing, keys.isEmpty ? 9 : 5).frame(height: 30).fixedSize()
                    .background(scheme == .dark ? Color(white: 0.13) : Color(white: 0.98), in: .rect(cornerRadius: 8))
                    .overlay { RoundedRectangle(cornerRadius: 8).stroke(.primary.opacity(0.12), lineWidth: 0.5) }
                    .shadow(color: .black.opacity(0.3), radius: 6, y: 2)
                    .offset(y: 36).allowsHitTesting(false).transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.1), value: shown)
    }
}

/// Small icon button that gets its own rounded highlight on hover.
struct HoverIcon: View {
    let symbol: String
    let fg: Color
    let help: String
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Icon(symbol)
                .frame(width: 24, height: 22)
                .background(fg.opacity(hover ? 0.08 : 0), in: .rect(cornerRadius: 6))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(fg.opacity(0.7))
        .onHover { hover = $0 }
        .tip(help)
    }
}

/// Shows or hides the window's close / minimize / zoom buttons.
/// Notices the pointer and lets every click through to the page under it.
struct WindowEdge: NSViewRepresentable {
    let touched: () -> Void

    func makeNSView(context: Context) -> Strip { Strip() }
    func updateNSView(_ view: Strip, context: Context) { view.touched = touched }

    final class Strip: NSView {
        var touched = {}
        override init(frame: NSRect) {
            super.init(frame: frame)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
        }
        required init?(coder: NSCoder) { nil }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func mouseEntered(with event: NSEvent) { touched() }
    }
}

struct TrafficLights: NSViewRepresentable {
    let hidden: Bool
    /// 8pt page inset + half the 36pt address bar: the lights sit on one line with the page's
    /// back/forward buttons.
    static let center: CGFloat = 26

    func makeNSView(context: Context) -> Keeper { Keeper() }
    func updateNSView(_ view: Keeper, context: Context) { view.lightsHidden = hidden }

    /// AppKit lays the titlebar out again whenever it likes (a new title, another screen, a resize, fullscreen exit),
    /// putting the bar or the buttons back: this follows them, not the reasons.
    final class Keeper: NSView {
        var lightsHidden = false { didSet { if lightsHidden != oldValue { follow() } } }
        private var observers: [any NSObjectProtocol] = []

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            guard let window, let titlebar = window.standardWindowButton(.closeButton)?.superview, let container = titlebar.superview else { return }
            let views = [container, titlebar] + TrafficLights.buttons(window)
            for v in views { v.postsFrameChangedNotifications = true }
            let watched: [(Notification.Name, NSObject)] = views.map { (NSView.frameDidChangeNotification, $0) } + [(NSWindow.didExitFullScreenNotification, window)]
            observers = watched.map { name, object in
                NotificationCenter.default.addObserver(forName: name, object: object, queue: nil) { [weak self] _ in MainActor.assumeIsolated { self?.follow() } }
            }
            follow()
        }

        private var again = false
        /// At once, and when AppKit is done with this turn: the rest of its moves come without a word.
        private func follow() {
            guard !TrafficLights.applying else { return }
            TrafficLights.apply(lightsHidden, to: window)
            guard !again else { return }
            again = true
            RunLoop.main.perform(inModes: [.common]) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.again = false
                    TrafficLights.apply(self.lightsHidden, to: self.window)
                }
            }
        }
    }

    private static var applying = false

    private static func apply(_ hidden: Bool, to window: NSWindow?) {
        guard !applying, let window, !window.styleMask.contains(.fullScreen),
              let titlebar = window.standardWindowButton(.closeButton)?.superview, let container = titlebar.superview else { return }
        applying = true // its own moves are told about too
        defer { applying = false }
        let height = center * 2, buttons = buttons(window)
        for b in buttons where b.isHidden != hidden { b.isHidden = hidden } // first: showing one makes AppKit lay the bar out
        container.frame = NSRect(x: 0, y: window.frame.height - height, width: window.frame.width, height: height)
        titlebar.frame = container.bounds
        for (i, b) in buttons.enumerated() { b.setFrameOrigin(NSPoint(x: 16 + 23 * CGFloat(i), y: (height - b.frame.height) / 2)) }
    }

    private static func buttons(_ window: NSWindow) -> [NSButton] {
        [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap { window.standardWindowButton($0) }
    }
}

/// The site's name in a split: a click is as ever, and dragged onto the other half it changes places with it.
/// The bar lies where a title bar would be, so without a view that says no, macOS would move the window instead.
struct HalfHandle: NSViewRepresentable {
    let tab: Tab, browser: Browser, click: () -> Void

    final class Handle: NSView, NSDraggingSource {
        var half: HalfHandle?
        private var from: NSPoint?
        override var mouseDownCanMoveWindow: Bool { false }
        override func mouseDown(with event: NSEvent) { from = event.locationInWindow; half.map { Press.shared.hold($0.tab, $0.browser) } }
        override func mouseUp(with event: NSEvent) { if from != nil { from = nil; half?.click() } }
        override func mouseDragged(with event: NSEvent) {
            guard let half, let start = from, hypot(event.locationInWindow.x - start.x, event.locationInWindow.y - start.y) > 4 else { return }
            from = nil
            let card = ImageRenderer(content: DragCard(tab: half.tab, browser: half.browser).environment(\.colorScheme, effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .dark : .light))
            card.scale = window?.backingScaleFactor ?? 2
            let image = card.nsImage ?? NSImage(), size = image.size
            let item = NSDraggingItem(pasteboardWriter: half.tab.id.uuidString as NSString), at = convert(event.locationInWindow, from: nil)
            item.setDraggingFrame(NSRect(x: at.x - size.width / 2, y: at.y - size.height / 2, width: size.width, height: size.height),
                                  contents: image)
            beginDraggingSession(with: [item], event: event, source: self)
        }
        /// Only Blue knows what to do with it.
        func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { context == .withinApplication ? [.copy, .move] : [] }
    }
    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ view: Handle, context: Context) { view.half = self }
}
