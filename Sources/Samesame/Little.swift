import SwiftUI
import WebKit

/// Little window: a small quick window (⌘⌥N, and where links from other apps open).
/// Plain AppKit window so it can be opened from anywhere, including the URL event handler.
@MainActor
final class Little: NSObject, NSWindowDelegate {
    private(set) static var all: [Little] = []
    let window: NSWindow
    let tab: Tab
    /// Its own, for what the menu does to its page (find, zoom, messages). Not one of the browser's windows.
    let browser: Browser

    static func open(_ url: URL?, browser: Browser) {
        Little(url, browser).window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    init(_ url: URL?, _ owner: Browser, _ profile: Profile.ID? = nil) {
        tab = Tab(url: url, profile: profile)
        tab.browser = owner
        _ = tab.webView
        browser = Browser(store: owner.store, id: UUID(), little: tab)
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 640),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        window = w
        super.init()
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        hideLights()
        w.isReleasedWhenClosed = false
        let host = NSHostingView(rootView: LittleView(tab: tab, move: { [weak self] in self?.move(to: $0) }) { [weak w] in w?.close() }.environment(browser).textContentType(.URL))
        host.sizingOptions = [] // keep our size; otherwise SwiftUI stretches the window to the web view's ideal height
        w.contentView = host
        w.setContentSize(NSSize(width: 760, height: 640))
        w.minSize = NSSize(width: 400, height: 300)
        w.center()
        if let last = Self.all.last { w.setFrameTopLeftPoint(last.window.cascadeTopLeft(from: .zero)) }
        w.delegate = self
        browser.window = w
        Self.all.append(self)
    }

    /// The same page in another profile: a window in the place of this one, since a page can't change its profile.
    func move(to profile: Profile.ID?) {
        tab.leave { [self] ok in
            guard ok, let owner = tab.browser else { return }
            let new = Little(tab.url, owner, profile)
            new.window.setFrame(window.frame, display: true)
            if window.isVisible { new.window.makeKeyAndOrderFront(nil) }
            window.close()
        }
    }

    /// Its own ✕ closes it; the red, yellow and green ones would say the same twice.
    private func hideLights() { for b in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { window.standardWindowButton(b)?.isHidden = true } }
    func windowDidExitFullScreen(_ notification: Notification) { hideLights() } // AppKit shows them again

    /// ⌘W and ✕: a page with unsaved text asks first, as in a tab.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        tab.leave { [window] in if $0 { window.close() } }
        return false
    }

    func windowDidBecomeKey(_ notification: Notification) { browser.store.littleInFront = true }
    func windowDidResignKey(_ notification: Notification) { browser.store.littleInFront = false }

    func windowWillClose(_ notification: Notification) {
        Self.all.removeAll { $0 === self }
        if Self.all.isEmpty { browser.store.littleInFront = false }
        browser.capture?.close()
        guard !browser.tabs.contains(where: { $0 === tab }) else { return } // it goes on as a tab
        if ReadAloud.shared.tab === tab { ReadAloud.shared.stop() }
        tab.unload()
    }
}

struct LittleView: View {
    @Environment(Browser.self) private var browser
    let tab: Tab
    let move: (Profile.ID?) -> Void
    let close: () -> Void
    @State private var text = ""
    @FocusState private var focused: Bool
    @Environment(\.colorScheme) private var scheme

    /// The site; the whole address while it's being edited.
    private var shown: String { tab.url == nil ? "" : { $0.0 + $0.1 }(AddressBar.parts(tab.url)) }

    var body: some View {
        let (color, dark) = AddressBar.paint(tab, scheme)
        let fg = dark ? Color.white : Color.black
        VStack(spacing: 0) {
            CardBar(tab: tab) {
                TextField("Search or enter URL", text: $text)
                    .textFieldStyle(.plain).font(.system(size: 14)).foregroundStyle(fg.opacity(0.92))
                    .focused($focused)
                    .onSubmit { if !text.isEmpty { tab.load(Browser.url(from: text)); focused = false } }
                    .frame(maxHeight: .infinity)
                    .overlay { if !focused { TitleHandle { focused = true } } }
                    .padding(.leading, 6)
                LittleProfile(tab: tab, move: move)
                BarButton(icon: "arrows-out-simple", help: L("Open in Blue"), fg: fg) {
                    browser.add(tab, select: true)
                    close()
                }
                .disabled(tab.url == nil)
                BarButton(icon: "x", help: L("Close"), fg: fg) { browser.window?.performClose(nil) } // asks about unsaved text
            }
            .environment(\.colorScheme, dark ? .dark : .light) // the prompt, the profile and the cursor on the page's colour
            WebViewHost(webView: tab.webView)
                .overlay { if let c = browser.capture { CaptureOverlay(capture: c) } }
                .overlay(alignment: .topTrailing) { if browser.findOpen { FindBar(tab: tab) } }
                .overlay(alignment: .bottom) {
                    if let toast = browser.toast { Text(toast).padding(.horizontal, 16).padding(.vertical, 8).panel(.capsule).padding(.bottom, 24) }
                }
                .background { Color.clear.translationTask(tab.translation) { await Translate.run($0, tab, browser) } }
        }
        .background(color)
        .ignoresSafeArea(.container, edges: .top) // the URL row is the title bar
        .onChange(of: browser.commandBar) { if browser.commandBar != nil { browser.commandBar = nil; focused = true } } // ⌘L
        .onAppear { if tab.url == nil { focused = true } }
        .onChange(of: tab.url, initial: true) { if !focused { text = shown } }
        .onChange(of: focused) { text = focused ? tab.url?.absoluteString ?? "" : shown }
    }
}

/// Over the address while it isn't being edited: dragged, it moves the window; a click edits the address.
struct TitleHandle: NSViewRepresentable {
    let click: () -> Void

    final class Handle: NSView {
        var click = {}
        private var down: NSEvent?
        override var mouseDownCanMoveWindow: Bool { false } // else macOS takes the click too
        override func mouseDown(with event: NSEvent) { down = event }
        override func mouseDragged(with event: NSEvent) { if let down { self.down = nil; window?.performDrag(with: down) } }
        override func mouseUp(with event: NSEvent) { if down != nil { down = nil; click() } }
    }
    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ view: Handle, context: Context) { view.click = click }
}

/// Links from other apps (once Blue is the default browser) open in a Little window, those with a rule in their profile (LinkRules.swift).
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillTerminate(_ notification: Notification) {
        DiskWriter.shared.flushNow()
        MainActor.assumeIsolated { Updates.shared.install() }
    }

    /// Closing the window keeps Blue running (tabs stay loaded); the Dock icon brings it back.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated {
            guard QuitGuard.shouldQuit() else { return .terminateCancel }
            guard let b = Agent.browser else { return .terminateNow }
            Task {
                for t in b.tabs + Little.all.map(\.tab) where !(await withCheckedContinuation { c in t.leave { c.resume(returning: $0) } }) {
                    return sender.reply(toApplicationShouldTerminate: false) // unsaved text, and the user stays
                }
                b.store.quitting = true // windows closing now stay in the session
                b.save()
                // Never longer than a moment: a quit must quit.
                let late = Task { try? await Task.sleep(for: .seconds(3)); if !Task.isCancelled { sender.reply(toApplicationShouldTerminate: true) } }
                await KeptSignIns.keep { b.isGone($0) }
                await b.pauseDownloads()
                late.cancel()
                sender.reply(toApplicationShouldTerminate: true)
            }
            return .terminateLater
        }
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated { if Quiet.on { NSApp.setActivationPolicy(.accessory) } }
    }
    func applicationDidBecomeActive(_ notification: Notification) { MainActor.assumeIsolated { Quiet.end(Agent.browser) } }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        MainActor.assumeIsolated { Quiet.end(Agent.browser) }
        return true
    }

    // SwiftUI may install its own GetURL handler during launch; installing ours after launch wins.
    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated { Prefs.applyAppearance(); AppIcon.apply() }
        NSAppleEventManager.shared().setEventHandler(
            self, andSelector: #selector(handleURL(_:reply:)),
            forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
    }

    /// Path SwiftUI uses when it handles the event itself (e.g. URLs that arrive during launch).
    func application(_ application: NSApplication, open urls: [URL]) {
        urls.forEach(openLittle)
    }

    @objc func handleURL(_ event: NSAppleEventDescriptor, reply: NSAppleEventDescriptor) {
        guard let s = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue, let url = URL(string: s) else { return }
        openLittle(url)
    }

    private func openLittle(_ url: URL) {
        MainActor.assumeIsolated {
            guard let browser = Agent.browser else { return }
            if browser.openByRule(url) {
                browser.store.front.raise()
            } else if Prefs.linksInLittle {
                Little.open(url, browser: browser)
            } else {
                browser.add(Tab(url: url), select: true)
                browser.raise()
            }
        }
    }
}
