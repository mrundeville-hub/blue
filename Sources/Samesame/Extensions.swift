import CryptoKit
import SwiftUI
import WebKit

/// Web extensions via WebKit's WKWebExtension (macOS 15.4+): Safari web extensions (.appex, or an app
/// containing one) and unpacked / zipped WebExtensions with a manifest.json (MV2/MV3, e.g. Chrome ones).
@Observable @MainActor
final class Extensions: NSObject {
    static let shared = Extensions()

    struct Entry: Codable, Hashable {
        var path: String
        var enabled = true
        /// Works in private tabs too; sites it must stay off. Optional, so lists saved before these decode.
        var privateTabs: Bool?
        var offSites: [String]?
    }

    let controller = WKWebExtensionController(configuration: .default())
    private(set) var entries: [Entry] = []
    private(set) var contexts: [String: WKWebExtensionContext] = [:] // by path
    private(set) var errors: [String: String] = [:]
    /// Bumped when an extension's toolbar action changes (icon, badge), so buttons re-render.
    private(set) var actionsVersion = 0
    @ObservationIgnored weak var browser: Browser?
    @ObservationIgnored let window = ExtensionWindow()
    /// Where the Site Controls button is (window coordinates): extension popups point at it.
    @ObservationIgnored var buttonFrame: CGRect?
    @ObservationIgnored private var votReady = false

    private override init() {
        super.init()
        controller.delegate = self
        entries = Kept.value("extensions") ?? []
    }

    func start(_ browser: Browser) {
        self.browser = browser
        controller.didOpenWindow(window)
        controller.didFocusWindow(window)
        for e in entries where e.enabled { Task { await load(e.path) } }
        // Extensions' own keys, where Blue has none of its own.
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            let used = MainActor.assumeIsolated {
                guard let self, !e.modifierFlags.isDisjoint(with: [.command, .control, .option]), let ctx = self.loaded.first(where: { $0.command(for: e) != nil }),
                      let keys = Keys.written(e), !Command.allCases.contains(where: { Shortcuts.shared[$0] == keys }) else { return false }
                return ctx.performCommand(for: e)
            }
            return used ? nil : e
        }
    }

    /// Toolbar actions of loaded extensions, in install order.
    var loaded: [WKWebExtensionContext] { entries.compactMap { contexts[$0.path] } }

    func add(_ url: URL) async {
        let path = Self.resolve(url).path
        guard !entries.contains(where: { $0.path == path }) else { return }
        entries.append(Entry(path: path))
        persist()
        await load(path)
    }

    // MARK: Video translation (VOT, built in)

    /// Voice-over translation by the open-source VOT extension (MIT, Resources/vot), shipped with the app and
    /// loaded like any other. It works on YouTube, Twitch, Vimeo and dozens more; the work is done by Yandex, which gets
    /// the video's address when a translation is asked for. Until then only Blue's own button is there.
    static var vot = Bundle.main.url(forResource: "vot", withExtension: nil)?.path

    func translateVideos(_ on: Bool) {
        guard let path = Self.vot else { return }
        if on { Task { for t in browser?.tabs ?? [] where t.isLoaded { await video(t.url, in: t) } } } else { unload(path) }
    }

    /// Its sites, from the manifest: "*://*.host/*", and a few narrower patterns.
    private static let videoSites: (hosts: Set<String>, patterns: [WKWebExtension.MatchPattern]) = {
        guard let vot, let m = try? JSONSerialization.jsonObject(with: Data(contentsOf: URL(filePath: vot + "/manifest.json"))) as? [String: Any],
              let scripts = m["content_scripts"] as? [[String: Any]] else { return ([], []) }
        var hosts = Set<String>(), rest = Set<String>()
        for p in scripts.flatMap({ $0["matches"] as? [String] ?? [] }) {
            if p.hasPrefix("*://*."), p.hasSuffix("/*"), !p.dropFirst(6).dropLast(2).contains(where: { "/*".contains($0) }) { hosts.insert(String(p.dropFirst(6).dropLast(2))) } else { rest.insert(p) }
        }
        return (hosts, rest.compactMap { try? .init(string: $0) })
    }()

    static func hasVideos(_ url: URL) -> Bool {
        guard url.scheme?.hasPrefix("http") == true, let host = url.host()?.lowercased() else { return false }
        let parts = host.split(separator: ".")
        return parts.indices.contains { videoSites.hosts.contains(parts[$0...].joined(separator: ".")) } || videoSites.patterns.contains { $0.matches(url) }
    }

    /// A tab (or a frame in it) goes to one of its sites. The extension takes processes and memory, so it is loaded only where a
    /// translation was asked for, or before the page starts for those who want it always; and unloaded when no such tab is left.
    func video(_ url: URL?, in tab: Tab, frame: Bool = false) async {
        guard let vot = Self.vot, let url, Prefs.translatesVideos, Self.hasVideos(url) else { return }
        if frame || Prefs.keepsTranslator { tab.hasVideos = true } // for the page itself `didCommit` says it
        if tab.translatesVideos || Prefs.keepsTranslator { await load(vot) }
    }

    func dropVideos() {
        if let vot = Self.vot, contexts[vot] != nil,
           !(browser?.tabs.contains { $0.isLoaded && ($0.translatesVideos || $0.hasVideos && Prefs.keepsTranslator) } ?? false) { unload(vot) }
    }

    /// "Translate Video". WebKit puts a new extension into the pages already open, so the video goes on; then its button is pressed for the user.
    func translateVideo(in tab: Tab) async {
        guard let vot = Self.vot, Prefs.translatesVideos, tab.hasVideos, !tab.isPrivate, !tab.isPlain(tab.url) else { return nothing(tab) }
        let commits = tab.commits
        tab.translatesVideos = true
        await load(vot)
        var found = false
        let until = Date.now + 10 // the button comes with the video
        while Date.now < until {
            for frame in [nil] + (await tab.frameInfos()).map(Optional.some) {
                switch (try? await tab.webView.callAsyncJavaScript(Self.pressJS, in: frame, contentWorld: .defaultClient)) as? String {
                case "started": return
                case "pressed": found = true
                default: break
                }
            }
            try? await Task.sleep(for: .milliseconds(250))
            guard tab.isLoaded, tab.commits == commits else { return }
        }
        guard !found else { return } // its button is there to be pressed by hand
        tab.translatesVideos = false
        nothing(tab)
    }

    private func nothing(_ tab: Tab) { tab.browser?.show(L("There's no video here that Blue can translate")) }

    /// The button over the video that plays, by its keyboard way: the other one needs a pointer. The page doesn't hear the key.
    /// Pressed before VOT knows the video it comes to nothing, so this says whether it goes on.
    private static let pressJS = """
        const buttons = [], walk = q => { for (const e of q.querySelectorAll('*')) { if (e.classList.contains('vot-translate-button')) buttons.push(e); if (e.shadowRoot) walk(e.shadowRoot); } };
        const videos = [...document.querySelectorAll('video')], video = videos.find(v => !v.paused) || videos.find(v => v.currentTime > 0) || videos[0];
        if (!video) return '';
        walk(document);
        const r = video.getBoundingClientRect(), over = b => { const s = b.getBoundingClientRect(), x = s.x + s.width / 2, y = s.y + s.height / 2; return x > r.left && x < r.right && y > r.top && y < r.bottom; };
        const button = buttons.find(over) || (buttons.length === 1 && buttons[0]);
        if (!button) return '';
        const state = button.closest('[data-status]')?.dataset, began = () => !!state && (state.status !== 'none' || state.loading === 'true');
        if (began()) return 'started';
        button.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', code: 'Enter' }));
        await new Promise(done => setTimeout(done, 1000)); // it may begin and stop at once
        return began() ? 'started' : 'pressed';
        """

    func setEnabled(_ path: String, _ on: Bool) {
        guard let i = entries.firstIndex(where: { $0.path == path }) else { return }
        entries[i].enabled = on
        persist()
        if on { Task { await load(path) } } else { unload(path) }
    }

    /// Private tabs and sites, from its details in Settings.
    func change(_ path: String, _ edit: (inout Entry) -> Void) {
        guard let i = entries.firstIndex(where: { $0.path == path }) else { return }
        edit(&entries[i])
        persist()
        if let ctx = contexts[path] { apply(entries[i], to: ctx) }
    }

    private func apply(_ e: Entry?, to ctx: WKWebExtensionContext) {
        ctx.hasAccessToPrivateData = e?.privateTabs ?? false
        // ponytail: a private tab's choice goes for the site in every tab while that tab is open, and only for extensions that work in private tabs.
        // Frames of other sites on the page keep theirs: WebKit asks by address, not by page.
        let plain = SiteControls.hosts(.plain) + (e?.privateTabs == true ? (browser?.tabs ?? []).flatMap { $0.plainHere.filter(\.value).keys } : [])
        let denied: [WKWebExtension.MatchPattern: Date] = ((e?.offSites ?? []).map { "*." + $0 } + plain.flatMap { [$0, "www." + $0] }).reduce(into: [:]) { out, host in
            if let p = try? WKWebExtension.MatchPattern(string: "*://\(host)/*") { out[p] = .distantFuture }
        }
        if ctx.deniedPermissionMatchPatterns != denied { ctx.deniedPermissionMatchPatterns = denied }
    }

    /// "Open Without Blue's Changes" was switched for a site.
    func sitesChanged() { for (path, ctx) in contexts { apply(entries.first { $0.path == path }, to: ctx) } }

    func remove(_ path: String) {
        unload(path)
        entries.removeAll { $0.path == path }
        persist()
    }

    private func load(_ path: String) async {
        guard contexts[path] == nil else { return }
        do {
            let url = URL(filePath: path)
            let ext = if url.pathExtension == "appex", let bundle = Bundle(url: url) {
                try await WKWebExtension(appExtensionBundle: bundle)
            } else {
                try await WKWebExtension(resourceBaseURL: url)
            }
            let ctx = WKWebExtensionContext(for: ext)
            // Stable between launches (hashValue isn't), so the extension keeps its storage and settings.
            ctx.uniqueIdentifier = path == Self.vot ? "samesame-vot" : "samesame-" + SHA256.hash(data: Data(path.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
            ctx.isInspectable = true
            // The user chose to install it: grant what its manifest declares. Runtime requests still prompt.
            for p in ext.requestedPermissions { ctx.setPermissionStatus(.grantedExplicitly, for: p) }
            for m in ext.allRequestedMatchPatterns { ctx.setPermissionStatus(.grantedExplicitly, for: m) }
            apply(entries.first { $0.path == path }, to: ctx)
            // VOT reads its settings as it comes into a page, so it waits for what shim.js puts there the first time.
            if path == Self.vot { ctx.deniedPermissionMatchPatterns = [.allHostsAndSchemes(): .distantFuture] }
            try controller.load(ctx)
            contexts[path] = ctx
            // Tell it about tabs that already exist, before it comes into their pages: what a page of an unknown tab asks is lost.
            for tab in browser?.tabs ?? [] where tab.isLoaded { ctx.didOpenTab(tab) }
            if path == Self.vot {
                votReady = false
                try? await ctx.loadBackgroundContent()
                for _ in 0..<40 where !votReady { try? await Task.sleep(for: .milliseconds(25)) }
                apply(nil, to: ctx)
            }
            errors[path] = nil
        } catch {
            errors[path] = error.localizedDescription
        }
    }

    private func unload(_ path: String) {
        if let ctx = contexts.removeValue(forKey: path) { try? controller.unload(ctx) }
    }

    private func persist() {
        Kept.set(entries, "extensions")
    }

    /// An app ("1Password for Safari.app") → the Safari web extension inside it.
    // MARK: Chrome Web Store

    /// The extension id on a chromewebstore.google.com/detail/<name>/<id> page.
    static func storeID(_ url: URL?) -> String? {
        guard let url, url.host() == "chromewebstore.google.com", url.pathComponents.count >= 3,
              url.pathComponents[1] == "detail", let id = url.pathComponents.last,
              id.count == 32, id.allSatisfy({ ("a"..."p").contains($0) }) else { return nil }
        return id
    }

    /// Downloads the extension's CRX from Google's update server, unpacks it into
    /// Application Support/Samesame/Extensions/<id> and loads it like a manually added folder.
    func installFromStore(_ id: String) async {
        let src = "https://clients2.google.com/service/update2/crx?response=redirect&prodversion=140.0&acceptformat=crx3"
            + "&x=id%3D\(id)%26installsource%3Dondemand%26uc"
        let dir = URL.applicationSupportDirectory.appending(path: "Samesame/Extensions/\(id)")
        do {
            let (data, _) = try await URLSession.shared.data(from: URL(string: src)!)
            // CRX3: "Cr24", version, header length (little-endian), signed header, then a plain zip.
            guard data.count > 12, data.prefix(4) == Data("Cr24".utf8) else { throw URLError(.cannotDecodeContentData) }
            let headerLength = data[8..<12].enumerated().reduce(0) { $0 | Int($1.element) << (8 * $1.offset) }
            let zip = FileManager.default.temporaryDirectory.appending(path: "\(id).zip")
            try data.dropFirst(12 + headerLength).write(to: zip)
            try? FileManager.default.removeItem(at: dir)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let unzip = try Process.run(URL(filePath: "/usr/bin/ditto"), arguments: ["-x", "-k", zip.path, dir.path])
            unzip.waitUntilExit()
            try? FileManager.default.removeItem(at: zip)
            guard unzip.terminationStatus == 0 else { throw URLError(.cannotDecodeContentData) }
            if entries.contains(where: { $0.path == dir.path }) { unload(dir.path); await load(dir.path) } else { await add(dir) }
            browser?.show(errors[dir.path] == nil ? L("Added \(name(dir.path))") : L("Couldn't load: \(errors[dir.path]!)"))
        } catch {
            browser?.show(L("Couldn't download the extension"))
        }
    }

    static func resolve(_ url: URL) -> URL {
        guard url.pathExtension == "app" else { return url }
        let plugins = url.appending(path: "Contents/PlugIns")
        let appexes = (try? FileManager.default.contentsOfDirectory(at: plugins, includingPropertiesForKeys: nil)) ?? []
        return appexes.first(where: isSafariExtension) ?? url
    }

    static func isSafariExtension(_ appex: URL) -> Bool {
        let info = NSDictionary(contentsOf: appex.appending(path: "Contents/Info.plist"))
        return (info?["NSExtension"] as? [String: Any])?["NSExtensionPointIdentifier"] as? String == "com.apple.Safari.web-extension"
    }

    /// Safari web extensions already installed with apps on this Mac.
    static func discover() -> [URL] {
        let apps = ["/Applications", NSHomeDirectory() + "/Applications"].flatMap {
            (try? FileManager.default.contentsOfDirectory(at: URL(filePath: $0), includingPropertiesForKeys: nil)) ?? []
        }
        return apps.filter { $0.pathExtension == "app" }.map(resolve).filter { $0.pathExtension == "appex" }
    }

    func name(_ path: String) -> String {
        contexts[path]?.webExtension.displayName ?? URL(filePath: path).deletingPathExtension().lastPathComponent
    }

    // MARK: Tab lifecycle → extensions (chrome.tabs events)

    func opened(_ tab: Tab) { controller.didOpenTab(tab) }
    func closed(_ tab: Tab) { controller.didCloseTab(tab) }
    func activated(_ tab: Tab, previous: Tab?) { controller.didActivateTab(tab, previousActiveTab: previous) }
    func changed(_ tab: Tab) { controller.didChangeTabProperties([.URL, .title, .loading], for: tab) }
}

extension Extensions: WKWebExtensionControllerDelegate {
    /// VOT's translator wants headers WebKit won't let an extension set, so its background asks us to send those
    /// requests (Resources/vot/shim.js). Only for VOT, only to sites in its manifest, without the user's cookies.
    func webExtensionController(_ controller: WKWebExtensionController, sendMessage message: Any, toApplicationWithIdentifier applicationIdentifier: String?,
                                for extensionContext: WKWebExtensionContext, replyHandler: @escaping (Any?, (any Error)?) -> Void) {
        guard let vot = Self.vot, contexts[vot] === extensionContext, let m = message as? [String: Any] else {
            return replyHandler(nil, CocoaError(.featureUnsupported))
        }
        if m["ready"] != nil { votReady = true; return replyHandler(nil, nil) }
        if m["ask"] as? String == "language" {
            // Into the user's own language: the first of theirs VOT speaks that isn't English, which most videos are in.
            let known = Locale.preferredLanguages.compactMap { Locale.Language(identifier: $0).languageCode?.identifier }.filter { ["ru", "kk"].contains($0) }
            return replyHandler(known.first ?? "ru", nil)
        }
        guard let url = (m["url"] as? String).flatMap(URL.init(string:)), url.scheme == "https", extensionContext.hasAccess(to: url) else {
            return replyHandler(["error": "not allowed"], nil)
        }
        var request = URLRequest(url: url, timeoutInterval: 60)
        request.httpMethod = m["method"] as? String ?? "GET"
        for (k, v) in m["headers"] as? [String: String] ?? [:] { request.setValue(v, forHTTPHeaderField: k) }
        request.httpBody = (m["body"] as? String).flatMap { Data(base64Encoded: $0) }
        let ready = request
        Task {
            do {
                let (data, response) = try await Self.votSession.data(for: ready)
                let http = response as? HTTPURLResponse
                replyHandler(["status": http?.statusCode ?? 0, "url": response.url?.absoluteString ?? "", "headers": http?.allHeaderFields as? [String: String] ?? [:],
                              "body": data.base64EncodedString()], nil)
            } catch { replyHandler(["error": error.localizedDescription], nil) }
        }
    }

    private static let votSession = URLSession(configuration: .ephemeral)

    func webExtensionController(_ controller: WKWebExtensionController, openWindowsFor extensionContext: WKWebExtensionContext) -> [any WKWebExtensionWindow] {
        [window]
    }

    func webExtensionController(_ controller: WKWebExtensionController, focusedWindowFor extensionContext: WKWebExtensionContext) -> (any WKWebExtensionWindow)? {
        window
    }

    func webExtensionController(_ controller: WKWebExtensionController, openNewTabUsing configuration: WKWebExtension.TabConfiguration,
                                for extensionContext: WKWebExtensionContext) async throws -> (any WKWebExtensionTab)? {
        guard let browser else { return nil }
        let own = configuration.url.map { $0.scheme == extensionContext.baseURL.scheme && $0.host() == extensionContext.baseURL.host() } == true
        // Extension pages need the extension's own configuration to load.
        let tab = own ? Tab(url: nil, configuration: extensionContext.webViewConfiguration) : Tab(url: configuration.url)
        browser.add(tab, select: configuration.shouldBeActive)
        if own, let url = configuration.url { tab.load(url) }
        return tab
    }

    func webExtensionController(_ controller: WKWebExtensionController, openOptionsPageFor extensionContext: WKWebExtensionContext) async throws {
        openOptions(extensionContext)
    }

    func openOptions(_ extensionContext: WKWebExtensionContext) {
        guard let url = extensionContext.optionsPageURL, let browser else { return }
        // Extension pages need the extension's own configuration to load.
        let tab = Tab(url: nil, configuration: extensionContext.webViewConfiguration)
        browser.add(tab, select: true)
        tab.load(url)
    }

    func webExtensionController(_ controller: WKWebExtensionController, didUpdate action: WKWebExtension.Action,
                                forExtensionContext context: WKWebExtensionContext) {
        actionsVersion += 1
    }

    func webExtensionController(_ controller: WKWebExtensionController, presentActionPopup action: WKWebExtension.Action,
                                for context: WKWebExtensionContext) async throws {
        guard let popover = action.popupPopover, let view = (browser?.selected?.webView.window ?? NSApp.keyWindow)?.contentView else { return }
        // SwiftUI's hosting view is flipped (y grows down), matching the frame the button reports.
        let anchor = buttonFrame
            ?? NSRect(x: view.bounds.maxX - 60, y: view.isFlipped ? 10 : view.bounds.maxY - 40, width: 1, height: 30)
        popover.show(relativeTo: anchor, of: view, preferredEdge: .minY)
    }

    func webExtensionController(_ controller: WKWebExtensionController, promptForPermissions permissions: Set<WKWebExtension.Permission>,
                                in tab: (any WKWebExtensionTab)?, for extensionContext: WKWebExtensionContext) async -> (Set<WKWebExtension.Permission>, Date?) {
        await Self.ask(L("\(extensionContext.webExtension.displayName ?? L("An extension")) wants: \(permissions.map(\.rawValue).sorted().joined(separator: ", "))"))
            ? (permissions, nil) : ([], nil)
    }

    func webExtensionController(_ controller: WKWebExtensionController, promptForPermissionToAccess urls: Set<URL>,
                                in tab: (any WKWebExtensionTab)?, for extensionContext: WKWebExtensionContext) async -> (Set<URL>, Date?) {
        await Self.ask(L("\(extensionContext.webExtension.displayName ?? L("An extension")) wants access to \(urls.compactMap { $0.host() }.sorted().joined(separator: ", "))"))
            ? (urls, nil) : ([], nil)
    }

    private static func ask(_ message: String) async -> Bool {
        let alert = NSAlert()
        alert.messageText = message
        alert.addButton(withTitle: L("Allow"))
        alert.addButton(withTitle: L("Don't Allow"))
        return await alert.ask() == .alertFirstButtonReturn
    }
}

/// The main window as extensions see it (`chrome.windows`). With several, extensions see the one used last.
@MainActor
final class ExtensionWindow: NSObject, WKWebExtensionWindow {
    private var browser: Browser? { Extensions.shared.browser }

    func tabs(for context: WKWebExtensionContext) -> [any WKWebExtensionTab] {
        (browser?.ordered ?? []).filter { $0.chatID == nil && $0.noteID == nil }.filter { !$0.isPrivate || context.hasAccessToPrivateData }
    }

    func activeTab(for context: WKWebExtensionContext) -> (any WKWebExtensionTab)? { browser?.selected }
    func windowType(for context: WKWebExtensionContext) -> WKWebExtension.WindowType { .normal }
    func windowState(for context: WKWebExtensionContext) -> WKWebExtension.WindowState { .normal }
    func isPrivate(for context: WKWebExtensionContext) -> Bool { false }
    func frame(for context: WKWebExtensionContext) -> CGRect { browser?.window?.frame ?? .zero }
    func screenFrame(for context: WKWebExtensionContext) -> CGRect { NSScreen.main?.frame ?? .zero }

    func focus(for context: WKWebExtensionContext) async throws { NSApp.activate() }
}

/// Each tab as extensions see it (`chrome.tabs`).
extension Tab: WKWebExtensionTab {
    func window(for context: WKWebExtensionContext) -> (any WKWebExtensionWindow)? { Extensions.shared.window }
    func indexInWindow(for context: WKWebExtensionContext) -> Int { browser?.ordered.firstIndex { $0.id == id } ?? 0 }
    func webView(for context: WKWebExtensionContext) -> WKWebView? { isLoaded ? webView : nil }
    func title(for context: WKWebExtensionContext) -> String? { chatID ?? noteID == nil ? displayTitle : nil }
    func url(for context: WKWebExtensionContext) -> URL? { url }
    func isSelected(for context: WKWebExtensionContext) -> Bool { browser?.selectedID == id }
    func isPinned(for context: WKWebExtensionContext) -> Bool { kind != .today }
    func isPlayingAudio(for context: WKWebExtensionContext) -> Bool { isPlaying }
    func isLoadingComplete(for context: WKWebExtensionContext) -> Bool { !isLoading }

    func activate(for context: WKWebExtensionContext) async throws { browser?.selectedID = id }
    func close(for context: WKWebExtensionContext) async throws { browser?.close(self) }
    func loadURL(_ url: URL, for context: WKWebExtensionContext) async throws { load(url) }
    func reload(fromOrigin: Bool, for context: WKWebExtensionContext) async throws { webView.reload() }
    func goBack(for context: WKWebExtensionContext) async throws { webView.goBack() }
    func goForward(for context: WKWebExtensionContext) async throws { webView.goForward() }
}

// MARK: UI

/// An extension's toolbar button (icon + badge) in the address bar.
struct ExtensionsSettings: View {
    @State private var ext = Extensions.shared
    @State private var found = Extensions.discover()
    @State private var open: String?

    var body: some View {
        Form {
            Section {
                if ext.entries.isEmpty {
                    Text("No extensions yet. Add a Safari extension, or a folder / .zip with a manifest.json (e.g. a Chrome MV3 extension).")
                        .foregroundStyle(.secondary)
                }
                ForEach(ext.entries, id: \.path) { e in
                    HStack {
                        if let icon = ext.contexts[e.path]?.webExtension.icon(for: CGSize(width: 18, height: 18)) {
                            Image(nsImage: icon)
                        }
                        VStack(alignment: .leading) {
                            Text(ext.name(e.path))
                            if let err = ext.errors[e.path] {
                                Text(err).font(.caption).foregroundStyle(.red)
                            } else if let v = ext.contexts[e.path]?.webExtension.version {
                                Text("Version \(v)").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Button("Details") { open = open == e.path ? nil : e.path }.disabled(!e.enabled)
                        Toggle("", isOn: Binding(get: { e.enabled }, set: { ext.setEnabled(e.path, $0) })).labelsHidden()
                        Button { ext.remove(e.path) } label: { Icon("trash", size: 14) }.buttonStyle(.plain).tip(L("Remove"))
                    }
                    if open == e.path, let ctx = ext.contexts[e.path] { ExtensionDetails(entry: e, context: ctx) }
                }
            }
            let available = found.filter { f in !ext.entries.contains { $0.path == f.path } }
            if !available.isEmpty {
                Section("Safari extensions on this Mac") {
                    ForEach(available, id: \.self) { url in
                        HStack {
                            Text(url.deletingPathExtension().lastPathComponent)
                            Spacer()
                            Button("Add") { Task { await ext.add(url) } }
                        }
                    }
                }
            }
            Button("Add Extension…") {
                let panel = NSOpenPanel()
                panel.canChooseDirectories = true
                panel.allowedContentTypes = [.zip, .applicationBundle, .directory]
                panel.message = L("Choose a Safari extension app, or a folder / .zip containing manifest.json")
                if panel.runModal() == .OK, let url = panel.url { Task { await ext.add(url) } }
            }
        }
        .formStyle(.grouped)
    }
}

/// Under an extension's row: what it may do and where, and its keys.
private struct ExtensionDetails: View {
    let entry: Extensions.Entry
    let context: WKWebExtensionContext
    @State private var site = ""

    var body: some View {
        let ext = Extensions.shared
        if context.optionsPageURL != nil {
            LabeledContent("Its own settings") { Button("Open") { ext.openOptions(context); ext.browser?.raise() } }
        }
        if let about = context.webExtension.displayDescription { Text(about).font(.callout).foregroundStyle(.secondary) }
        if !context.webExtension.requestedPermissions.isEmpty {
            LabeledContent("May use") {
                Text(context.webExtension.requestedPermissions.map(\.rawValue).sorted().joined(separator: ", ")).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            }
        }
        LabeledContent("Sites") {
            let patterns = context.webExtension.allRequestedMatchPatterns
            Text(patterns.isEmpty ? L("Only when asked") : patterns.contains { $0.matchesAllHosts || $0.matchesAllURLs } ? L("Every site") : patterns.compactMap(\.host).sorted().joined(separator: ", "))
                .font(.callout).foregroundStyle(.secondary)
        }
        ForEach(entry.offSites ?? [], id: \.self) { host in
            Removable(remove: { ext.change(entry.path) { $0.offSites?.removeAll { $0 == host } } }) { Text("Off on \(host)"); Spacer() }
        }
        HStack {
            TextField("Site", text: $site, prompt: Text("Turn off on a site: bank.com").foregroundStyle(.tertiary)).labelsHidden().onSubmit(add)
            Button("Add", action: add).disabled(site.isEmpty)
        }
        Toggle("Work in private tabs", isOn: Binding(get: { entry.privateTabs ?? false }, set: { on in ext.change(entry.path) { $0.privateTabs = on } }))
        ForEach(context.commands.filter { $0.activationKey != nil }, id: \.id) { c in
            LabeledContent(c.title.isEmpty ? c.id : c.title) { Text(Keys.shown(c.activationKey!, c.modifierFlags)).foregroundStyle(.secondary) }
        }
    }

    private func add() {
        let host = (URL(string: site.contains("://") ? site : "https://" + site)?.host() ?? "").replacingOccurrences(of: "www.", with: "")
        guard !host.isEmpty, entry.offSites?.contains(host) != true else { return }
        Extensions.shared.change(entry.path) { $0.offSites = ($0.offSites ?? []) + [host] }
        site = ""
    }
}
