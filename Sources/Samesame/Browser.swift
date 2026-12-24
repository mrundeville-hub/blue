import SwiftUI
import Network
import WebKit
import Translation

/// The sidebar's sections: favorites grid, pinned list, and "Today" tabs that auto-archive.
enum TabKind: String, Codable { case favorite, pinned, today }

@Observable @MainActor
final class Tab: NSObject, Identifiable {
    let id = UUID()
    /// Short number agents use to address tabs; kept across restarts.
    let num: Int
    private(set) static var lastNum = 0
    /// Opened by an agent: listed under the sidebar's agent pill, not saved, until handed to the user.
    var agent = false
    /// Whose it is, the step under way, and when the last one was (AgentWork.swift).
    var agentName = ""
    var agentDoing: String?
    @ObservationIgnored var agentAt = Date.now
    @ObservationIgnored weak var browser: Browser?
    /// Waits for the page's word on whether it may be closed (SiteAsks.swift).
    @ObservationIgnored var leaving: (@MainActor (Bool) -> Void)?
    @ObservationIgnored var left = false
    /// The last address taken clean of tracking marks here, and whether a script opened this tab (CleanLinks.swift).
    @ObservationIgnored var cleanedLast: (url: URL, at: Date)?
    @ObservationIgnored var scripted = false
    /// The number of the tab whose page opened it.
    @ObservationIgnored var openedBy: Int?
    @ObservationIgnored var asking = false
    @ObservationIgnored var leavings = 0
    /// The window whose Today it is in; nil = the main one.
    var windowID: UUID?
    /// Profile (separate cookies/logins); nil = the default "Personal" profile.
    let profile: Profile.ID?
    /// Private tabs keep data in memory only and never touch history, session or archive.
    let isPrivate: Bool
    var kind = TabKind.today
    /// Favorites/pinned: the URL closing or "reset" returns to.
    var homeURL: URL?
    var title: String
    var url: URL?
    var lastActive = Date.now
    /// When its site last notified while nobody looked at it.
    var notified = Date.distantPast
    var isLoaded = false
    var isLoading = false
    var progress = 0.0
    var canGoBack = false
    var canGoForward = false
    /// Split View partner (two panes side by side).
    var splitWith: Tab.ID?
    /// Put on the left by the user. Where neither half was, the sidebar's order says.
    var onLeft = false
    /// Opened beside this tab by a link of it: its next link comes in the same place.
    @ObservationIgnored var besideOf: Tab.ID?
    /// Pinned tabs can live in a folder.
    var folder: Folder.ID?
    /// The tab it stands under (Nesting.swift), and whether what stands under this one is out of sight.
    var parent: Tab.ID?
    var collapsed = false
    var isPlaying = false
    /// A video/audio has started here (still true while paused) — the hover card shows its controls.
    var hasMedia = false
    /// What each frame plays (Frames.swift).
    @ObservationIgnored var media: [String: FrameMedia] = [:]
    /// Frames someone typed in since the page came, and whether one is being asked about it (Unfinished.swift).
    @ObservationIgnored var typed: [WKFrameInfo] = []
    @ObservationIgnored var isAskedForText = false
    /// Text lost with this page before, offered back; the documents here whose text is kept in case; and the page (by `commits`) from which
    /// none is, because an agent wrote on it (Drafts.swift).
    var drafts: [Draft] = []
    @ObservationIgnored var docs: Set<String> = []
    @ObservationIgnored var draftsOff = -1
    /// The user's last click that nothing came of yet, the site they last touched here, and what the page (and the one on its way) was opened with (SiteLimits.swift).
    @ObservationIgnored var clicked: Date?
    @ObservationIgnored var touched: String?
    @ObservationIgnored var preferences: WKWebpagePreferences?
    @ObservationIgnored var coming: WKWebpagePreferences?
    /// Sites switched to "Without Blue's Changes" or back in this private tab (Plain.swift).
    @ObservationIgnored var plainHere: [String: Bool] = [:]
    /// Typed into a sign-in form, until it is known whether it worked (Passwords.swift).
    @ObservationIgnored var signIn: Passwords.Attempt?
    @ObservationIgnored private var crashes: [Date] = []
    /// Where the text last taken from the page was selected; nil = the page itself.
    @ObservationIgnored var selectionFrame: WKFrameInfo?
    /// Navigations started and committed, and the last agent ref used: how agents know a page moved on.
    @ObservationIgnored var starts = 0
    @ObservationIgnored var commits = 0
    @ObservationIgnored var refs = 0
    @ObservationIgnored var frameCount = 0
    /// What the agent should hear with its next answer: alerts, tabs that opened, files the page asked for.
    @ObservationIgnored var notes: [String] = []
    /// The next menu of the page is an agent's doing.
    @ObservationIgnored var menuless = false
    /// Files the user let an agent give this page, and what answers its next file chooser with them (AgentFiles.swift).
    @ObservationIgnored var given: [GivenFiles] = []
    @ObservationIgnored var chooser: ((WKOpenPanelParameters, WKFrameInfo) -> [URL]?)?
    /// The last file an agent's work here made the page give.
    @ObservationIgnored var saving: Saving?
    @ObservationIgnored var dialog: PageDialog? { didSet { if dialog != nil { for f in Array(onDialog.values) { f() } } } }
    @ObservationIgnored var onDialog: [UUID: () -> Void] = [:]
    /// Why the last page didn't load; shown instead of it.
    var loadError: LoadError?
    /// On a site of the video translation, or with a frame of one, and whether it was asked for here (Extensions.video).
    var hasVideos = false
    var translatesVideos = false
    /// Blue's own button for it: where a video has started and the extension isn't there with its own.
    var offersTranslation: Bool { hasVideos && hasMedia && !translatesVideos && !isPrivate && Prefs.translatesVideos && !Prefs.keepsTranslator && !isPlain(url) }
    var pausedByUs = false
    /// The page's color for the address bar (PageColor.swift).
    var themeColor: NSColor?
    @ObservationIgnored var declaredColor: NSColor?
    @ObservationIgnored var coloredHost: String?
    @ObservationIgnored var topDue = Date.distantPast
    @ObservationIgnored var topTask: Task<Void, Never>?
    /// The page's own icon, which it may change while it is open (LiveIcon.swift).
    var icon: PageIcon?
    @ObservationIgnored var iconAsked: String?
    /// Last look of the page, for the sidebar hover preview.
    /// Reader overlay showing (Reader.swift); a new page drops it.
    var reader = false
    /// Page text replaced by a translation (Translate.swift); a new page drops it.
    var translated = false
    /// Set while it is being translated, text that comes later too.
    var translation: TranslationSession.Configuration?
    /// Chats the user let into this tab of theirs → the site it was on then (AgentSafety.swift).
    @ObservationIgnored var lent: [String: String] = [:]
    /// Media muted from View → Mute Tab.
    var muted = false
    /// What the page records (Recording.swift).
    var microphone = WKMediaCaptureState.none
    var camera = WKMediaCaptureState.none
    /// Whether it shares the screen or a window (Concealed.swift).
    var sharesScreen = false { didSet { if sharesScreen != oldValue { browser?.store.lookWhoShares() } } }
    @ObservationIgnored private var screenWatch: ScreenWatch?
    /// Cut off from the network since an agent's script ran on the page (AgentSafety.swift).
    @ObservationIgnored var cutOff: WKContentRuleList?
    @ObservationIgnored var ended = false
    var offline: Bool { cutOff != nil }
    /// What changed on the page since the last visit (PageChanges.swift), and what one that is gone said then (GonePage.swift).
    var news: PageNews?
    /// Lies over the page while it says what site this could be taken for (FirstTime.swift).
    @ObservationIgnored var firstTime: NSView?
    var copy: PageCopy?
    @ObservationIgnored var copyFor: URL?
    /// Pages that answered with an error, and which. By address: Back shows them again without asking.
    @ObservationIgnored var refused: [String: Int] = [:]
    /// The watched page this was opened for (Watching.swift).
    @ObservationIgnored var awaited: PageNews?
    /// What the page waits for from the network, while an agent works on it (AgentPage.swift).
    @ObservationIgnored let loads = Loads()
    @ObservationIgnored private var _webView: WKWebView?
    @ObservationIgnored private var popupConfig: WKWebViewConfiguration?
    @ObservationIgnored private var observers: [NSKeyValueObservation] = []

    /// `lazy`: no web view until first shown (fast restore). `configuration`: popup that must exist now.
    init(url: URL?, title: String = "", lazy: Bool = false, configuration: WKWebViewConfiguration? = nil,
         profile: Profile.ID? = nil, isPrivate: Bool = false, num: Int? = nil) {
        self.profile = profile
        self.isPrivate = isPrivate
        Self.lastNum = max(Self.lastNum, num ?? 0) + (num == nil ? 1 : 0)
        self.num = num ?? Self.lastNum
        self.url = url
        self.title = title
        super.init()
        if let configuration {
            popupConfig = configuration
            _ = webView
        } else if let url, !lazy {
            clicked = .now // someone chose to open it
            load(url)
        }
    }

    /// Where a sleeping tab was: its pages back and forward, and how far each was scrolled.
    @ObservationIgnored private(set) var asleep: Any?
    /// Waking.swift: what it was woken from, the page's picture, whether one is being taken, and whether it is awake before it was opened.
    @ObservationIgnored private var slept: Any?
    @ObservationIgnored var picture: Data?
    @ObservationIgnored var dozing = false
    @ObservationIgnored var ahead = false
    /// Lies over the page until it has drawn itself.
    var cover: CGImage?
    /// WebKit's number for the middle mouse button.
    static let middle = 4

    /// Created on first use; `unload()` drops it to free the page's memory.
    var webView: WKWebView {
        if let _webView { return _webView }
        let config = popupConfig ?? Web.configuration(profile: profile, isPrivate: isPrivate)
        popupConfig = nil
        let wv = FocusWebView(frame: .zero, configuration: config)
        wv.tab = self
        wv.onFocus = { [weak self] in
            guard let self, let browser = self.browser else { return true }
            return browser.focus(self)
        }
        wv.allowsBackForwardNavigationGestures = true
        wv.allowsMagnification = true
        wv.isInspectable = true
        wv.uiDelegate = self
        wv.navigationDelegate = self
        if agent { loads.watch(wv); PageConsole.listen(config.userContentController) }
        observers = [
            wv.observe(\.title) { [weak self] _, _ in MainActor.assumeIsolated { self?.sync(); self?.settle(.milliseconds(500), again: false) } },
            wv.observe(\.url) { [weak self] _, _ in MainActor.assumeIsolated { self?.sync() } },
            wv.observe(\.isLoading) { [weak self] _, _ in MainActor.assumeIsolated { self?.sync() } },
            wv.observe(\.estimatedProgress) { [weak self] _, _ in MainActor.assumeIsolated { self?.sync() } },
            wv.observe(\.canGoBack) { [weak self] _, _ in MainActor.assumeIsolated { self?.sync() } },
            wv.observe(\.canGoForward) { [weak self] _, _ in MainActor.assumeIsolated { self?.sync() } },
            wv.observe(\.themeColor) { [weak self] _, _ in MainActor.assumeIsolated { self?.sync() } },
            wv.observe(\.underPageBackgroundColor) { [weak self] _, _ in MainActor.assumeIsolated { self?.sync() } },
        ] + watchRecording(wv)
        screenWatch = ScreenWatch(wv) { [weak self] in self?.sharesScreen = $0 }
        _webView = wv
        isLoaded = true
        applyMute()
        return wv
    }

    private func sync() {
        guard let wv = _webView else { return }
        if let t = wv.title, !t.isEmpty, t != title { title = t }
        let changed = wv.url != url || (wv.title.map { !$0.isEmpty && $0 != title } ?? false) || wv.isLoading != isLoading
        if let u = wv.url, u != url, loadError == nil { url = u; lookAtTop(after: 0.5); settle(.seconds(2), again: true) }
        if wv.isLoading != isLoading { isLoading = wv.isLoading }
        if changed, browser?.extensionsOn == true { Extensions.shared.changed(self) }
        if wv.estimatedProgress != progress { progress = wv.estimatedProgress }
        if wv.canGoBack != canGoBack { canGoBack = wv.canGoBack }
        if wv.canGoForward != canGoForward { canGoForward = wv.canGoForward }
        pageColored(wv.themeColor ?? wv.underPageBackgroundColor)
    }

    /// The page history has last: its step in Back and Forward, its address, and when it got there.
    @ObservationIgnored private var noted: (step: WKBackForwardListItem?, url: URL?, at: Date)?
    @ObservationIgnored private var settling: Task<Void, Never>?

    private func note(_ wv: WKWebView) {
        noted = (wv.backForwardList.currentItem, wv.url, .now)
        browser?.didVisit(self, title: wv.title ?? "") // `title` may still be the one of the page before
    }

    /// Sites that change their address without loading (their own script does, on Back too) are visits once the address has stood still
    /// for a moment. Not when the step stays the same: maps and long pages rewrite it as you move. Titles come late, some after the page.
    private func settle(_ wait: Duration, again: Bool) {
        guard again || settling == nil else { return }
        settling?.cancel()
        settling = Task { [weak self] in
            try? await Task.sleep(for: wait)
            guard !Task.isCancelled, let self else { return }
            settling = nil
            guard let wv = _webView, !wv.isLoading, let noted else { return } // still loading: `didFinish` notes it
            if wv.backForwardList.currentItem !== noted.step, Self.place(wv.url) != Self.place(noted.url) { note(wv) }
            else if wv.url == noted.url, noted.at.timeIntervalSinceNow > -10, let t = wv.title, !t.isEmpty { browser?.didTitle(self, t) }
        }
    }

    /// "#notes" is a place on the page, "#inbox/42" a page of its own.
    static func place(_ url: URL?) -> String? {
        url?.fragment()?.contains("/") == true ? url?.absoluteString : url?.absoluteString.split(separator: "#", maxSplits: 1).first.map(String.init)
    }

    func load(_ url: URL) {
        let url = isPlain(url) ? url : CleanLinks.opened(url)
        self.url = url
        asleep = nil
        guard !isInternal else { return }
        webView.load(URLRequest(url: url))
    }

    static let settingsURL = URL(string: "samesame://settings")!
    static let historyURL = URL(string: "samesame://history")!
    static let bookmarksURL = URL(string: "samesame://bookmarks")!
    static let journalURL = URL(string: "samesame://agents")!

    /// Blue's own pages (samesame://settings) render SwiftUI instead of a web view.
    var isInternal: Bool { url?.scheme == "samesame" }

    func loadIfNeeded() {
        if ahead { // woken by the pointer, and now it is opened
            ahead = false
            webView.setAllMediaPlaybackSuspended(false)
            if !webView.isLoading { note(webView) }
            return
        }
        guard _webView == nil, !isInternal, let url else { return }
        slept = asleep
        guard let asleep else { return load(url) }
        self.asleep = nil
        putCover()
        webView.interactionState = asleep // the page, and everything behind Back
        if webView.url == nil { load(url) }
    }

    /// A new tab in the same profile / private mode as this one (links, popups, Peek).
    func sibling(_ url: URL?, configuration: WKWebViewConfiguration? = nil) -> Tab {
        let tab = Tab(url: url, configuration: configuration, profile: profile, isPrivate: isPrivate)
        tab.touched = touched
        return tab
    }

    func owns(_ webView: WKWebView) -> Bool { _webView === webView }

    func pictureInPicture(_ on: Bool) {
        guard isLoaded else { return }
        FloatingVideo.prepare()
        webView.evaluateJavaScript(on
            ? "(() => { const v = [...document.querySelectorAll('video')].find(v => !v.paused && !v.ended && v.videoWidth); if (v && document.pictureInPictureEnabled && !document.pictureInPictureElement) v.requestPictureInPicture().catch(() => {}); })()"
            : "document.pictureInPictureElement && document.exitPictureInPicture().catch(() => {})", in: mediaFrame, in: .page) { _ in }
    }

    /// Sidebar media control: pause whatever plays, or resume what we paused.
    func toggleMedia() {
        let js = isPlaying
            ? "window.__ssPaused = [...document.querySelectorAll('video,audio')].filter(m => !m.paused); window.__ssPaused.forEach(m => m.pause());"
            : "(window.__ssPaused || []).forEach(m => m.play());"
        if isPlaying { pausedByUs = true } // over when the page says it plays: until then the sidebar's player stays
        for frame in media.values.map(\.info) { _webView?.evaluateJavaScript(js, in: frame, in: .defaultClient) { _ in } }
    }

    /// The page's main video/audio (the playing one, else the longest started): "playing|seconds left" (-1 = live).
    private static let mainMediaJS = "const ms = [...document.querySelectorAll('video,audio')].filter(m => !m.paused || m.currentTime > 0); const m = ms.find(m => !m.paused) || ms.sort((a, b) => (b.duration || 0) - (a.duration || 0))[0];"

    func mediaState() async -> (playing: Bool, left: Double)? {
        guard let webView = _webView,
              let s = try? await webView.evaluateJavaScript("(() => { \(Self.mainMediaJS) return m ? (m.paused ? 0 : 1) + '|' + (isFinite(m.duration) ? m.duration - m.currentTime : -1) : '' })()", in: mediaFrame,
                                                            contentWorld: .defaultClient) as? String,
              let bar = s.firstIndex(of: "|") else { return nil }
        return (s[..<bar] == "1", Double(s[s.index(after: bar)...]) ?? -1)
    }

    /// Hover card Play/Pause: the main media, even one the user paused.
    func playPause() {
        pausedByUs = false
        _webView?.evaluateJavaScript("(() => { \(Self.mainMediaJS) if (m) m.paused ? m.play() : m.pause(); })()", in: mediaFrame, in: .defaultClient) { _ in }
    }

    /// Closing favorites/pinned: keep the tab, drop the page, return to its home URL.
    func unload() {
        if ahead { asleep = slept } else { // nobody has seen it since: as before
            picture = nil
            if let _webView, !agent, homeURL == nil || homeURL == url { asleep = _webView.interactionState }
        }
        (ahead, slept, cover, dozing) = (false, nil, nil, false)
        silence()
        _webView?.stopLoading()
        observers = []
        screenWatch = nil
        _webView = nil
        icon = icon?.first
        cutOff = nil
        given = []
        isLoaded = false
        isLoading = false
        (microphone, camera, sharesScreen) = (.none, .none, false)
        canGoBack = false
        canGoForward = false
        forgetMedia()
        translatesVideos = false
        translated = false
        translation = nil
        if let homeURL { url = homeURL }
    }

    static func site(_ url: URL?) -> String { registrable(url?.host(percentEncoded: false) ?? "") }

    /// A name the user gave the tab (Rename…), shown instead of the page title.
    var customTitle: String?

    var displayTitle: String {
        customTitle ?? (title.isEmpty ? (url?.host() ?? L("New Tab")) : Prefs.tidiesTitles ? Self.tidy(title, host: url?.host()) : title)
    }

    /// "Tidy tab titles": drops the site's name from either end ("Inbox - Gmail" → "Inbox",
    /// "GitHub - owner/repo" → "owner/repo"); the icon already says which site it is.
    nonisolated static func tidy(_ title: String, host: String?) -> String {
        guard let host else { return title }
        let squash = { (s: Substring) in s.lowercased().filter { $0.isLetter || $0.isNumber } }
        let labels = host.lowercased().split(separator: ".").dropLast().filter { $0 != "www" }.map { squash($0) }
        func isSite(_ part: Substring) -> Bool {
            let p = squash(part)
            return !p.isEmpty && p.count <= 24 && labels.contains { $0 == p || ($0.count >= 4 && p.hasPrefix($0)) }
        }
        for sep in [" - ", " | ", " – ", " — ", " · "] {
            if let r = title.range(of: sep, options: .backwards), isSite(title[r.upperBound...]), !title[..<r.lowerBound].isEmpty {
                return String(title[..<r.lowerBound])
            }
            if let r = title.range(of: sep), isSite(title[..<r.lowerBound]), !title[r.upperBound...].isEmpty {
                return String(title[r.upperBound...])
            }
        }
        return title
    }

    /// The site's icon key; Favicons resolves the real icon (/favicon.ico, the page's <link rel=icon>).
    var faviconURL: URL? {
        guard let url, let host = url.host(), let scheme = url.scheme else { return nil }
        return URL(string: "\(scheme)://\(host)/favicon.ico")
    }
}

extension Tab: WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 preferences: WKWebpagePreferences) async -> (WKNavigationActionPolicy, WKWebpagePreferences) {
        // Any address can carry something out; one the user or a tool opens gets a page that is online again first.
        if offline { stayed(action); return (.cancel, preferences) }
        // An agent's page nobody looks at doesn't even reach a site closed to agents, by a link or a redirect either.
        if agent, action.targetFrame?.isMainFrame != false, Stage.holds(webView), let host = action.request.url?.host(), Agent.isClosed(host) {
            notes.append("The page wanted to go to \(host), which is closed to agents, so it stayed here. Leave that part to the user.")
            return (.cancel, preferences)
        }
        if let link = AppLinks.link(action.request.url) { leaveForApp(link, action); return (.cancel, preferences) }
        if action.navigationType == .formSubmitted, let receipt = loads.receipt { await receipt.form(action) }
        limit(preferences, action)
        let site = action.targetFrame?.isMainFrame == false ? url : action.request.url, plain = isPlain(site)
        // Site Controls → JavaScript off for this site.
        if action.targetFrame?.isMainFrame != false { preferences.allowsContentJavaScript = plain || !SiteControls.javaScriptOff(action.request.url) }
        if action.targetFrame?.isMainFrame != false, !plain { PageWeight.apply(action.request.url, preferences) }
        // …and ad blocking off for it, frames included.
        AdBlock.allow(!plain && !SiteControls.has(.adblockOff, site), preferences)
        if action.shouldPerformDownload { return (.download, preferences) }
        let clean = cleaned(action)
        func go(_ clean: URLRequest?) -> (WKNavigationActionPolicy, WKWebpagePreferences) {
            guard let clean else {
                if action.targetFrame?.isMainFrame == true { Web.leave(webView, alone: plain) }
                return (.allow, preferences)
            }
            webView.load(clean)
            return (.cancel, preferences)
        }
        if !plain { await Extensions.shared.video(action.request.url, in: self, frame: action.targetFrame?.isMainFrame == false) }
        guard action.navigationType == .linkActivated, action.targetFrame?.isMainFrame != false,
              let url = clean?.url ?? action.request.url, let browser else { return go(clean) }
        // ⌘-click and the middle button; with ⇧ the new tab comes to the front.
        if action.modifierFlags.contains(.command) || action.buttonNumber == Self.middle {
            let tab = linked(url), own = agent && Stage.holds(webView)
            if own { ours(tab, at: url) } else { nest(tab) }
            browser.add(tab, select: action.modifierFlags.contains(.shift) && !own)
            if own { Stage.hold(tab) }
            return (.cancel, preferences)
        }
        // ⌥-click: beside this page.
        if browser.peek !== self, browser.little == nil, !(agent && Stage.holds(webView)), Prefs.opensBeside(action.modifierFlags) {
            browser.openBeside(url, tab: self)
            return (.cancel, preferences)
        }
        // Peek: shift-click (Settings → Tabs), or a favorite/pinned tab leaving its site.
        let leavesSite = kind != .today && Self.site(url) != Self.site(webView.url)
        if browser.peek !== self, !(agent && Stage.holds(webView)), Prefs.peeks(action.modifierFlags) || leavesSite {
            browser.openPeek(linked(url))
            return (.cancel, preferences)
        }
        if followsRule(action, url) { return (.cancel, preferences) }
        return go(clean)
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        if response.isForMainFrame, let place = Self.place(response.response.url), let status = (response.response as? HTTPURLResponse)?.statusCode { refused[place] = status >= 400 ? status : nil }
        // "attachment": the site means a file to keep, whatever could be shown of it.
        let said = (response.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition")?.trimmingCharacters(in: .whitespaces).lowercased()
        return response.canShowMIMEType && said?.hasPrefix("attachment") != true ? .allow : .download
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        starts += 1
        loadError = nil
        copy = nil
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        guard let e = LoadError(error, tried: url) else { return }
        cover = nil
        loadError = e
        if let failed = e.url { url = failed } // the web view went back to the page before
        if e.nowhere, let url, PageText.takes(self, url) { (copy, copyFor) = (browser?.historyStore.copy(of: url, in: profile), url) }
        browser?.watchNetwork()
    }

    /// ⌘R and the button: after a failure, the address that failed rather than the page before it.
    func reload() {
        if let failed = loadError?.url { load(failed) } else { webView.reload() }
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        commits += 1
        applyMute() // another site may be muted, or not
        preferences = coming
        loads.forget()
        webView.pageZoom = Zoom.level(for: webView.url)
        reader = false
        translated = false
        translation = nil
        news = nil
        closeFirstTime()
        forgetMedia()
        hasVideos = webView.url.map(Extensions.hasVideos) ?? false
        if !hasVideos { translatesVideos = false }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if !ahead { note(webView) }
        liftCover()
        if signIn != nil { Task { await signedIn() } }
        learnFavicon()
        lookAtTop(after: 0.2)
        Task { // apps draw themselves after loading
            try? await Task.sleep(for: .seconds(2))
            lookAtTop(after: 0)
            if let wv = _webView, !wv.isLoading, wv.title == "", loadError == nil { title = "" } // it has none: not the one of the page before
        }
    }

    /// Sites whose icon isn't at /favicon.ico (or is added by script, or is tiny there): take it from the loaded page, a sharp one first.
    private func learnFavicon() {
        guard let host = url?.host(), Favicons.shared.wantsBetter(host) else { return }
        webView.evaluateJavaScript("[...document.querySelectorAll('link[rel~=icon i], link[rel=apple-touch-icon i]')].filter(l => l.href.startsWith('http')).map(l => { const apple = /apple/i.test(l.rel), n = /svg/.test(l.type + l.href) ? 512 : parseInt(l.sizes.value) || (apple ? 180 : 0); return [n >= 32 ? 0 : 1, apple ? 1 : 0, l.href] }).sort((a, b) => a[0] - b[0] || a[1] - b[1])[0]?.[2]") { [weak self] value, _ in
            guard let self, let s = value as? String, let icon = URL(string: s) else { return }
            Favicons.shared.learn(host: host, icon: icon, ephemeral: self.isPrivate)
        }
    }

    // target=_blank and window.open (OAuth popups need the returned view to keep window.opener).
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if offline { stayed(action); return nil }
        if let link = AppLinks.link(action.request.url) { leaveForApp(link, action); return nil }
        let tab = sibling(nil, configuration: configuration)
        (tab.clicked, clicked) = (clicked, nil)
        tab.scripted = action.navigationType != .linkActivated
        tab.openedBy = num
        tab.agentName = agentName
        tab.saving = saving?.download == nil ? saving : nil // a button may give its file through a window of its own
        if agent { ours(tab, at: action.request.url) }
        nest(tab)
        browser?.add(tab, select: !agent)
        if agent { Stage.hold(tab) }
        return tab.webView
    }

    /// What an agent's tab opens is the agent's, and doesn't take over the user's screen.
    private func ours(_ tab: Tab, at url: URL?) {
        (tab.agent, tab.agentName, tab.openedBy) = (true, agentName, num)
        notes.append("It opened tab \(tab.num): \(url?.absoluteString ?? ""). Go on there.")
    }

    /// `outerWidth` and the like, which WebKit otherwise calls 0 (SPI). Sites work out the zoom from it: Google Sheets drew blurred tables.
    /// The page's own frame rather than the window's, so that a sidebar or a split doesn't look like zoom.
    @objc(_webView:getWindowFrameWithCompletionHandler:)
    func webView(_ webView: WKWebView, windowFrame done: @escaping (CGRect) -> Void) {
        let frame = webView.convert(webView.bounds, to: nil)
        done(Stage.holds(webView) ? frame : webView.window?.convertToScreen(frame) ?? frame)
    }

    func webViewDidClose(_ webView: WKWebView) {
        if let then = leaving { leaving = nil; return then(true) }
        if left { left = false; return } // already dealt with
        if signIn != nil { Task { [window = webView.window] in await offerToSave(in: window) } } // a sign-in window that is done
        browser?.shut(self)
    }

    /// The page's process crashed (or was killed for memory): reload if visible, otherwise sleep it. One that keeps crashing stops.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if let then = leaving { leaving = nil; return then(true) }
        if ended { ended = false; return } // our own doing: the next page is on its way
        guard browser?.isActive(self) == true else { return unload() }
        crashes = crashes.filter { $0.timeIntervalSinceNow > -300 } + [.now]
        if crashes.count > 2 { loadError = LoadError(crashing: url) } else { webView.reload() }
    }

    func webView(_ webView: WKWebView, decideMediaCapturePermissionsFor origin: WKSecurityOrigin,
                 initiatedBy frame: WKFrameInfo, type: WKMediaCaptureType) async -> WKPermissionDecision {
        if Stage.holds(webView) { return .deny }
        let kind = switch type {
        case .camera: "camera"
        case .microphone: "microphone"
        default: "camera and microphone"
        }
        return await SitePermissions.decide(host: origin.host, kind: kind, in: webView.window)
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo) async {
        // On the stage nobody could see it, let alone press OK.
        if Stage.holds(webView) { notes.append("The page said: “\(message)”"); return }
        let alert = NSAlert()
        alert.messageText = message
        _ = await alert.ask(in: webView.window)
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo) async -> Bool {
        if Stage.holds(webView) { return await askAgent(message, isPrompt: false) != nil }
        let alert = NSAlert()
        alert.messageText = message
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: L("Cancel"))
        return await alert.ask(in: webView.window) == .alertFirstButtonReturn
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo) async -> String? {
        if Stage.holds(webView) { return await askAgent(prompt, isPrompt: true) }
        let alert = NSAlert()
        alert.messageText = prompt
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        field.stringValue = defaultText ?? ""
        alert.accessoryView = field
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: L("Cancel"))
        alert.window.initialFirstResponder = field
        return await alert.ask(in: webView.window) == .alertFirstButtonReturn ? field.stringValue : nil
    }

    private func askAgent(_ message: String, isPrompt: Bool) async -> String? {
        let d = PageDialog(message, isPrompt: isPrompt)
        dialog = d
        let answer = await d.wait()
        if dialog === d { dialog = nil }
        return answer
    }

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo) async -> [URL]? {
        if let chooser { return chooser(parameters, frame) }
        if Stage.holds(webView) { notes.append("The page asked for a file: call upload with this control and the path of a file the user named."); return nil }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        return await panel.ask(for: parameters, in: self)
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) { began(download) }
    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) { began(download) }
    /// Download Image, Video and Linked File of the page's menu: WebKit drops them unless someone takes them here.
    @objc(_webView:contextMenuDidCreateDownload:) func menuDownload(_ webView: WKWebView, _ download: WKDownload) { download.delegate = self }

    /// WebKit asks this just before the menu opens; only here it says which link is under the pointer.
    @objc(_webView:getContextMenuFromProposedMenu:forElement:userInfo:completionHandler:)
    func pageMenu(_ webView: WKWebView, _ menu: NSMenu, _ element: NSObject, _ info: AnyObject?, _ done: @escaping @convention(block) (NSMenu?) -> Void) {
        func value(_ o: NSObject?, _ key: String) -> Any? { o.flatMap { $0.responds(to: NSSelectorFromString(key)) ? $0.value(forKey: key) : nil } }
        if menuless { // an agent's right click: a menu would open over whatever the user does
            menuless = false
            notes.append("The page has no menu of its own there.")
            return done(nil)
        }
        (webView as? FocusWebView)?.menuLink = value(value(element, "hitTestResult") as? NSObject, "absoluteLinkURL") as? URL
        done(menu)
    }

    /// Before there is a file; from then on it is the item's.
    func download(_ download: WKDownload, didFailWithError error: any Error, resumeData: Data?) {
        if saving?.download === download, saving?.end == nil { saving?.end = "The download stopped: \(error.localizedDescription)" }
        if (error as NSError).code != NSURLErrorCancelled { browser?.show(L("Download stopped")) }
    }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String) async -> URL? {
        defer { closeIfEmpty() }
        let ruled = DownloadRule.folder(for: suggestedFilename, from: [download.originalRequest?.url?.host(), url?.host()]), dir = ruled ?? Prefs.downloadsDir
        let asked = saving?.download === download ? saving : nil
        if let asked, let code = (response as? HTTPURLResponse)?.statusCode, code >= 400 { asked.end = "The site has no such file: it answered \(code)."; return nil }
        if agent || asked != nil, let browser {
            let named = asked?.by ?? (agentName.isEmpty ? "Agent" : agentName)
            asked?.asking = true
            defer { asked?.asking = false }
            guard await Agent.$caller.withValue(named, operation: { await browser.askAgent(L("save the file “\(suggestedFilename.prefix(80))” in \(dir.lastPathComponent)"), host: Agent.place(self), kind: "download") }) else { asked?.end = "The user declined to save “\(suggestedFilename)”. Ask them what to do instead."; return nil }
        } else if ruled == nil, Prefs.asksWhereToSave {
            // "Save As…" opening in the folder used last time; that folder is remembered for the next one.
            let panel = NSSavePanel()
            panel.nameFieldStringValue = suggestedFilename
            panel.directoryURL = dir
            panel.canCreateDirectories = true
            // Attach to the window of the tab that started it: keyWindow is nil whenever Blue isn't
            // frontmost, and a modal panel in a background app never shows — the download would hang.
            let window = download.webView?.window ?? NSApp.windows.first { $0.isVisible && $0.canBecomeMain }
            NSApp.activate()
            let answer = if let window { await panel.beginSheetModal(for: window) } else { panel.runModal() }
            guard answer == .OK, let url = panel.url else { return nil } // cancelled: no download
            UserDefaults.standard.set(url.deletingLastPathComponent().path(percentEncoded: false), forKey: Prefs.downloadsPath)
            return browser?.startDownload(download, file: url, from: self) ?? url
        }
        let name = (suggestedFilename as NSString).deletingPathExtension, ext = (suggestedFilename as NSString).pathExtension
        var dest = dir.appending(path: suggestedFilename)
        var n = 1
        while FileManager.default.fileExists(atPath: dest.path) {
            n += 1
            dest = dir.appending(path: ext.isEmpty ? "\(name) \(n)" : "\(name) \(n).\(ext)")
        }
        browser?.startDownload(download, file: dest, from: self)
        asked?.item = browser?.downloads.first
        return dest
    }
}

/// Per-site page zoom.
enum Zoom {
    static func level(for url: URL?) -> Double {
        guard let host = url?.host() else { return Prefs.defaultZoom }
        let z = UserDefaults.standard.double(forKey: "zoom." + host)
        return z == 0 ? Prefs.defaultZoom : z
    }

    static func set(_ z: Double, for url: URL?) {
        guard let host = url?.host() else { return }
        UserDefaults.standard.set(z == Prefs.defaultZoom ? nil : z, forKey: "zoom." + host)
    }
}

/// Reports clicks into a page so Split View knows which pane is active.
/// Also lets the browser refuse focus, so a page's autofocus can't steal keys from the command bar.
final class FocusWebView: WKWebView {
    var onFocus: (() -> Bool)?
    weak var tab: Tab?
    /// The link under the pointer when the menu was asked for.
    var menuLink: URL?

    /// WebKit's own menu, plus what Blue does with selected text and in text boxes.
    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        guard let tab, let browser = tab.browser else { return }
        func has(_ id: String) -> Bool { menu.items.contains { $0.identifier?.rawValue == id && $0.isEnabled } }
        var own: [NSMenuItem] = []
        func add(_ title: String, _ sub: NSMenu) { own.append(NSMenuItem(title: title, action: nil, keyEquivalent: "")); own.last!.submenu = sub }
        CleanLinks.replaceCopy(in: menu)
        if has("WKMenuItemIdentifierCopy") { add(L("Text Commands"), TextCommands.menu(tab, browser)) }
        if has("WKMenuItemIdentifierPaste"), !Snippets.all.isEmpty { add(L("Snippets"), Snippets.menu(tab, browser)) }
        if !own.isEmpty { menu.items = own + [.separator()] + menu.items }
        let p = convert(event.locationInWindow, from: nil)
        PageMenu.extend(menu, tab, browser, link: menuLink, at: CGPoint(x: p.x / pageZoom, y: p.y / pageZoom))
        menuLink = nil
    }

    override func mouseDown(with event: NSEvent) { tab?.used(); super.mouseDown(with: event) }
    override func rightMouseDown(with event: NSEvent) { tab?.used(); super.rightMouseDown(with: event) } // Open Link in the menu
    override func keyDown(with event: NSEvent) { tab?.used(); super.keyDown(with: event) }

    // Whoever opens another page here, or this one again, gets it with the network back.
    override func load(_ request: URLRequest) -> WKNavigation? { tab?.goOnline(); return super.load(request) }
    override func loadFileURL(_ url: URL, allowingReadAccessTo readAccessURL: URL) -> WKNavigation? { tab?.goOnline(); return super.loadFileURL(url, allowingReadAccessTo: readAccessURL) }
    override func reload() -> WKNavigation? { tab?.goOnline(); return super.reload() }
    override func reloadFromOrigin() -> WKNavigation? { tab?.goOnline(); return super.reloadFromOrigin() }
    override func goBack() -> WKNavigation? { tab?.goOnline(); return super.goBack() }
    override func goForward() -> WKNavigation? { tab?.goOnline(); return super.goForward() }
    override func go(to item: WKBackForwardListItem) -> WKNavigation? { tab?.goOnline(); return super.go(to: item) }

    override func becomeFirstResponder() -> Bool {
        guard onFocus?() ?? true else { return false }
        return super.becomeFirstResponder()
    }

    // A tab dragged from the sidebar onto the page opens beside it. Everything else dropped is the page's.
    private func dragged(_ info: any NSDraggingInfo) -> Tab? {
        guard let tab, let browser = tab.browser, let text = info.draggingPasteboard.string(forType: .string), let id = UUID(uuidString: text) else { return nil }
        return browser.tabs.first { $0.id == id && $0 !== tab }
    }
    /// Beside, on the side it is held over; the other half of this split changes places.
    private func land(_ other: Tab, _ info: any NSDraggingInfo) -> NSDragOperation {
        guard let tab, let browser = tab.browser else { return [] }
        let place = Browser.Landing(tab: tab.id, left: browser.partner(of: tab) === other ? nil : convert(info.draggingLocation, from: nil).x < bounds.midX)
        if browser.dropBeside != place { browser.dropBeside = place }
        return .copy
    }
    /// A half dragged by its name and let go over itself: nothing, and no text for the page.
    private func isOwn(_ info: any NSDraggingInfo) -> Bool { tab.map { info.draggingPasteboard.string(forType: .string) == $0.id.uuidString } ?? false }
    override func draggingEntered(_ info: any NSDraggingInfo) -> NSDragOperation {
        if isOwn(info) { return [] }
        return dragged(info).map { land($0, info) } ?? super.draggingEntered(info)
    }
    override func draggingUpdated(_ info: any NSDraggingInfo) -> NSDragOperation {
        if isOwn(info) { return [] }
        return dragged(info).map { land($0, info) } ?? super.draggingUpdated(info)
    }
    override func draggingExited(_ info: (any NSDraggingInfo)?) {
        tab?.browser?.dropBeside = nil
        if info.flatMap(dragged) == nil, info.map(isOwn) != true { super.draggingExited(info) }
    }
    override func prepareForDragOperation(_ info: any NSDraggingInfo) -> Bool { dragged(info) != nil || super.prepareForDragOperation(info) }
    override func performDragOperation(_ info: any NSDraggingInfo) -> Bool {
        guard let other = dragged(info), let tab, let browser = tab.browser else { return super.performDragOperation(info) }
        let left = browser.dropBeside?.left
        browser.dropBeside = nil
        browser.selectedID = tab.id
        withAnimation(.snappy) { if browser.partner(of: tab) === other { browser.swapSides(tab) } else { browser.split(tab, with: other, left: left) } }
        return true
    }

    override func scrollWheel(with event: NSEvent) { super.scrollWheel(with: event); tab?.lookAtTop(after: 0.25) }
    override func mouseUp(with event: NSEvent) { super.mouseUp(with: event); tab?.lookAtTop(after: 0.6) }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        tab?.lookAtTop(after: 0.3)
        Stage.moved(self)
    }
}

enum CommandMode { case newTab, edit, split }

struct Profile: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var color: String
}

struct Folder: Codable, Identifiable {
    var id = UUID()
    var name: String
    var open = true
    /// Folders nest: a subfolder lives inside `parent`.
    var parent: Folder.ID?
    /// A live folder (LiveFolders.swift): where its rows come from, and the rows.
    var feed: URL?
    var items: [FeedItem]?
    /// A picture the user chose, from Icons.swift.
    var icon: String?
}

struct Visit: Codable {
    var url: URL
    var title: String
    var count: Int
    var last: Date
}

struct Archived: Codable, Identifiable {
    /// The same page in two profiles is two pages.
    var id: String { "\(profile?.uuidString ?? "") \(url.absoluteString)" }
    var url: URL
    var title: String
    var date: Date
    /// Optional, so archives saved before it still load.
    var profile: Profile.ID?
}

struct Suggestion: Identifiable {
    var id: String { url.absoluteString }
    let url: URL
    let title: String
    var tab: Tab?
    /// A command instead of a page.
    var action: (@MainActor () -> Void)?
    /// A search the engine suggested.
    var isSearch = false
    /// "Now": news from a routine.
    var section: String?
    /// An answer to copy: "=" or the emoji itself.
    var glyph: String?
    /// Found by the words of the page: where they are.
    var place: String?
}

@Observable @MainActor
final class Browser {
    let store: Store
    /// nil = the main window.
    let id: UUID?
    /// The page of a little window, whose own `Browser` this is.
    let little: Tab?
    @ObservationIgnored weak var window: NSWindow?
    @ObservationIgnored var observers: [any NSObjectProtocol] = []
    /// Where the window was, as AppKit writes it.
    @ObservationIgnored var frame: String?
    @ObservationIgnored private var bouncing = false
    /// Several tabs marked in the sidebar (⌘- and ⇧-click).
    var marked: Set<Tab.ID> = []
    /// The tab under the pointer, for the middle button.
    @ObservationIgnored var pointed: Tab.ID?
    @ObservationIgnored var waking: Task<Void, Never>?
    /// The last tab opened in the background, and from which one.
    @ObservationIgnored var opened: (from: Tab.ID, last: Tab.ID)?

    var selectedID: Tab.ID? {
        didSet {
            guard !bouncing else { return }
            if let selected, selectedID != oldValue, let other = otherWindow(for: selected) {
                (bouncing, selectedID, bouncing) = (true, oldValue, false)
                if !other.isActive(selected) { other.selectedID = selected.id }
                other.commandBar = nil
                return other.raise()
            }
            if !marked.isEmpty { marked = [] }
            if selectedID == nil { (newTabProfile, newTabPrivate) = (nil, false) } else { startedFrom = nil }
            let previous = tabs.first { $0.id == oldValue }
            if recentCursor == nil, let selectedID { recent.removeAll { $0 == selectedID }; recent.insert(selectedID, at: 0) }
            previous?.lastActive = .now
            selected?.lastActive = .now
            if let selected, extensionsOn { Extensions.shared.activated(selected, previous: previous) }
            // A video you leave keeps playing in Picture in Picture; coming back puts it in place.
            if let capture, capture.tab.id != selectedID { capture.close() }
            if Prefs.autoPictureInPicture, previous?.id != selected?.id {
                if !SiteControls.has(.pipOff, previous?.url) { previous?.pictureInPicture(true) }
                selected?.pictureInPicture(false)
            }
            if let selected {
                for t in [selected, partner(of: selected)].compactMap(\.self) { t.browser = self; t.loadIfNeeded() }
            }
            archiveStale()
            save()
        }
    }
    var commandBar: CommandMode?
    var showSidebar = true
    /// Focus: sidebar, address bar and traffic lights hidden; they reappear on hover at the edges.
    var focusMode = false { didSet { showSidebar = !focusMode } }
    /// Drives `translationTask` in BrowserView; `translating` is the tab it's for.
    /// Bumped when dark-page settings change, so address-bar toggles re-render.
    /// Agent chat docked on the right (it can also float in its own panel).
    var chatOpen = false
    /// The line under the page is open; it speaks for the same chat.
    var askLine = false
    var chat = ChatSession()
    var findOpen = false
    var findText = ""
    /// ⌘G adds one, ⇧⌘G takes one away.
    var findStep = 0
    func findAgain(_ by: Int) { if findOpen { findStep += by } else { findOpen = true } }
    /// The answer to a command for selected text.
    var textResult: TextResult?
    var linkPreview: LinkPreview?
    var tidying = false
    /// Puts back what "Tidy" moved.
    var undoTidy: (() -> Void)?
    /// The page a tab is being dragged over: letting go opens it beside, on the left or the right; nil: the halves change places.
    struct Landing: Equatable { let tab: Tab.ID, left: Bool? }
    var dropBeside: Landing?
    var toast: String?
    var peek: Tab? { didSet { store.lookWhoShares() } }
    /// Where the next command-bar tab goes: set when the bar opens (⌘T inherits the current tab's).
    @ObservationIgnored var newTabProfile: Profile.ID?
    var newTabPrivate = false
    /// The tab the start page was opened from: Esc and ⌘W go back to it.
    @ObservationIgnored var startedFrom: Tab.ID?
    /// Most-recently-used order for ⌃Tab, and where ⌃Tab is while ⌃ is still held.
    @ObservationIgnored private var recent: [Tab.ID] = []
    @ObservationIgnored private var recentCursor: Int?
    var editingBoost = false
    var capture: Capture?
    private var network: NWPathMonitor? { get { store.network } set { store.network = newValue } }
    /// The tab whose Site Controls are open, and the one showing its QR code.
    var sitePanel: Tab.ID?
    var qrTab: Tab.ID?
    /// The tab whose star was clicked (BookmarkPanel.swift).
    var keeping: Tab.ID?
    /// Text waiting for the chat's input field ("Create with AI…").
    var chatDraft: String?
    var settingsSection: SettingsView.Section?
    var showImport = false
    var showWelcome = false
    var showArchive = false
    /// A just-created folder whose name field should open for editing.
    @ObservationIgnored var freshFolder: Folder.ID?
    private(set) var bookmarks: [Importer.Bookmark] { get { store.bookmarks } set { store.bookmarks = newValue } }
    private var closed: [(url: URL, title: String, profile: Profile.ID?)] { get { store.closed } set { store.closed = newValue } }

    var selected: Tab? { little ?? tabs.first { $0.id == selectedID } }
    var favorites: [Tab] { tabs.filter { $0.kind == .favorite } }
    var pinned: [Tab] { tabs.filter { $0.kind == .pinned } }
    var today: [Tab] { Self.tree(tabs.filter { $0.kind == .today && !$0.agent && $0.windowID == id }).map(\.tab) }
    var agentTabs: [Tab] { tabs.filter(\.agent) }
    var agentsRest: Task<Void, Never>? { get { store.agentsRest } set { store.agentsRest = newValue } }

    // MARK: Agents from outside (MCP / CLI)

    var agentApproval: ChatSession.Approval? { agentApprovals.first }
    var unclaimed: [Tab.ID: Handoff] { get { store.unclaimed } set { store.unclaimed = newValue } }
    /// "Always" and "Never" on a site: its host, with "|delete" and the like for more than using a tab there.
    var agentAllowedHosts: Set<String> { get { store.agentAllowedHosts } set { store.agentAllowedHosts = newValue } }
    var agentNever: Set<String> { get { store.agentNever } set { store.agentNever = newValue } }

    /// Waits up to 5 minutes; nobody answering counts as no. `always: false`: asked every time, whatever was allowed before.
    func askAgent(_ text: String, host: String, always: Bool = true, detail: String? = nil, kind: String = "use") async -> Bool {
        let rule = kind == "use" ? host : host + "|" + kind
        if agentNever.contains(rule) { return false }
        if always, agentAllowedHosts.contains(rule) { return true }
        let answer = await ask(text, host: host, always: always, detail: detail)
        if answer == .always { agentAllowedHosts.insert(rule) }
        if answer == .never { agentNever.insert(rule) }
        return answer == .once || answer == .always
    }

    func ask(_ text: String, host: String, always: Bool, detail: String? = nil, program: Bool = false) async -> ChatSession.Answer {
        callUser(program ? L("\(Agent.caller) wants to use Blue") : "\(Agent.caller) asks: \(text)")
        let id = UUID(), script = Agent.script
        script?.asking += 1
        defer { script?.asking -= 1 }
        let answer = await withTaskCancellationHandler {
            await withCheckedContinuation { (c: CheckedContinuation<ChatSession.Answer, Never>) in
                var done = false
                let finish: (ChatSession.Answer) -> Void = { a in
                    guard !done else { return }
                    done = true
                    c.resume(returning: a)
                }
                agentApprovals.append(ChatSession.Approval(id: id, agent: Agent.caller, session: Agent.session, text: text, host: host, canAlways: always, detail: detail, program: program, answer: finish))
                Task { try? await Task.sleep(for: .seconds(300)); finish(.deny) }
            }
        } onCancel: { Task { @MainActor in self.agentApprovals.first { $0.id == id }?.answer(.deny) } } // nobody waits for the answer any more
        agentApprovals.removeAll { $0.id == id }
        Journal.asked(program ? L("use Blue") : text, host: host, detail: detail, answer)
        return answer
    }

    /// A stopped agent's scripts and questions go with it (nil = every agent's).
    func dropQuestions(from session: String?) {
        Exec.stop(from: session)
        for a in agentApprovals where session == nil || a.session == session { a.answer(.deny) }
        for h in handoffs where session == nil || h.session == session { finish(h, .declined) }
    }
    /// Sidebar order, used by ⌘1–9 and ⌃Tab.
    var ordered: [Tab] { favorites + pinnedRows(closed: true) + today }

    @ObservationIgnored private var memoryPressure: (any DispatchSourceMemoryPressure)?

    /// One more window.
    init(store: Store, id: UUID, little: Tab? = nil) {
        (self.store, self.id, self.little) = (store, id, little)
        adopt(chat)
    }

    /// The main window, and with it the whole browser. `persist: false` (tests): no disk, no control socket; with `dir`, its data is kept there.
    init(persist: Bool = true, dir: URL? = nil) {
        (store, id, little) = (Store(persist: persist, dir: dir), nil, nil)
        store.windows = [self]
        guard persist else { if dir != nil { restore() }; return }
        restore()
        Task { await removeAbandoned(await WKWebsiteDataStore.allDataStoreIdentifiers) }
        adopt(chat)
        archiveStale()
        if tabs.isEmpty { commandBar = .newTab }
        Agent.browser = self
        Extensions.shared.start(self)
        GlobalHotKey.start()
        MacAwake.update()
        NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            MainActor.assumeIsolated { if !event.modifierFlags.contains(.control) { self?.store.windows.forEach { $0.endRecentCycle() } }
                if let front = self?.store.front { LinkPreviews.flags(event.modifierFlags, front) } }
            return event
        }
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            MainActor.assumeIsolated { self.map { LinkPreviews.press(e, $0.store.front) || TextCommands.press(e, $0.store.front) } == true } ? nil : e
        }
        NSEvent.addLocalMonitorForEvents(matching: .otherMouseDown) { [weak self] e in
            MainActor.assumeIsolated { e.buttonNumber == 2 && self?.middleClick(in: e.window) == true } ? nil : e
        }
        Sock.serve()
        Task { await AdBlock.apply(UserDefaults.standard.object(forKey: "adblock") as? Bool ?? true) }
        Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.sleepIdleTabs(keep: EnergySaver.active ? 0 : 4)
                self?.archiveStale()
                TabCopies.keep(after: 4 * 3600)
                if KeptSignIns.stale { Task { await KeptSignIns.keep { self?.isGone($0) == true } } } // in case Blue never gets to quit properly
                Extensions.shared.dropVideos()
                Updates.shared.regularly()
                AdBlock.regularly()
                self?.tidyAgents()
                self?.tidyTasks()
                ChatHistory.tidy()
                self?.refreshFeeds()
                if let self { Glance.shared.look(self) }
                if let front = self?.store.front { Routines.runDue(front); Watching.runDue(front) }
            }
        }
        // macOS is short on memory: put every background tab to sleep now instead of waiting for the timer.
        let pressure = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        pressure.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                self?.sleepIdleTabs(after: 0)
                malloc_zone_pressure_relief(nil, 0)
            }
        }
        pressure.resume()
        memoryPressure = pressure
        Task { // the first page comes first
            try? await Task.sleep(for: .seconds(3))
            wakeKept()
            Glance.shared.look(self)
        }
        // Launch decodes history and builds the UI; return what that freed once it settles.
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { malloc_zone_pressure_relief(nil, 0) }
    }

    /// Only the real browser reports tab events to extensions (not test instances).
    var extensionsOn: Bool { Extensions.shared.browser?.store === store }

    func add(_ tab: Tab, select: Bool) {
        guard little == nil else { store.front.add(tab, select: select); return store.front.raise() }
        tab.browser = self
        tab.windowID = id
        tabs.insert(tab, at: place(for: tab))
        if !select, !tab.agent, let selectedID { opened = (selectedID, tab.id) }
        if extensionsOn { Extensions.shared.opened(tab) }
        if select {
            commandBar = nil
            selectedID = tab.id
        } else { save() }
    }

    func go(_ url: URL) {
        let current = selected
        switch commandBar {
        case .edit? where current != nil:
            current!.clicked = .now
            current!.load(url)
        case .split? where current != nil:
            let tab = current!.sibling(url)
            add(tab, select: true)
            split(current!, with: tab)
        default:
            add(Tab(url: url, profile: newTabProfile, isPrivate: newTabPrivate), select: true)
        }
        commandBar = nil
    }

    // MARK: Split View & Peek

    /// Either side of the link counts, so a half-broken pair (one side cleared) still behaves as a split.
    func partner(of tab: Tab) -> Tab? {
        tab.splitWith.flatMap { id in tabs.first { $0.id == id } } ?? tabs.first { $0.splitWith == tab.id }
    }

    /// `left`: the side `b` gets; nil: as they stand in the sidebar.
    func split(_ a: Tab, with b: Tab, left: Bool? = nil) {
        unsplit(a)
        unsplit(b)
        take(over: b)
        a.splitWith = b.id
        b.splitWith = a.id
        if let left { (left ? b : a).onLeft = true }
        b.loadIfNeeded()
        save()
    }

    /// A link beside its page. The page's next one takes its place, with Back to the one before; a page the user put there
    /// gets a row of its own instead.
    func openBeside(_ url: URL, tab: Tab) {
        let there = partner(of: tab)
        if let there, there.besideOf == tab.id, there.isLoaded, there.profile == (tab.rule(for: url)?.profile ?? tab.profile) { return there.load(url) }
        let new = tab.linked(url)
        if there == nil, tab.webView.bounds.width < 640 {
            tab.nest(new)
            add(new, select: true)
            return show(L("Window is too narrow for Split View"))
        }
        new.besideOf = tab.id
        add(new, select: false)
        unsplit(tab)
        if tab.kind == .today, !tab.agent { join(new.id, tab) } else { split(tab, with: new, left: false) }
    }

    func swapSides(_ tab: Tab) {
        guard let (left, right) = splitPair(tab) else { return }
        (left.onLeft, right.onLeft) = (false, true)
        save()
    }

    /// ⌃⌘\ and the toolbar button: pick what opens beside this page, or take a split apart.
    func toggleSplit(_ tab: Tab? = nil) {
        guard let tab = tab ?? selected else { return }
        selectedID = tab.id
        if partner(of: tab) != nil { return unsplit(tab) }
        // Two panes narrower than this are phone-sized pages.
        if !tab.isInternal, tab.isLoaded, tab.webView.bounds.width < 640 { return show(L("Window is too narrow for Split View")) }
        commandBar = .split
    }

    /// What Split View offers before anything is typed: the other tabs, last used first.
    var splitCandidates: [Tab] {
        let order = Dictionary(recent.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        return here.filter { $0.id != selectedID }.enumerated()
            .sorted { (order[$0.element.id] ?? 1000 + $0.offset) < (order[$1.element.id] ?? 1000 + $1.offset) }.prefix(6).map(\.element)
    }

    func unsplit(_ tab: Tab) {
        for t in [tab, partner(of: tab)].compactMap({ $0 }) + tabs.filter({ $0.splitWith == tab.id }) { (t.splitWith, t.onLeft) = (nil, false) }
        save()
    }

    /// A page wants keyboard focus. Refused while an overlay owns the keyboard; in a split it activates that pane.
    @discardableResult func focus(_ tab: Tab) -> Bool {
        if commandBar != nil || (peek != nil && peek !== tab) { return false }
        if selectedID != tab.id, let p = partner(of: tab), p.id == selectedID { selectedID = tab.id }
        return true
    }

    /// ⌘J: the line under the page first, if the user likes it so, then the chat.
    func askAgentKey() {
        guard AI.level != .off else { return show(AI.offText) }
        if UserDefaults.standard.bool(forKey: AI.lineKey), !hidesPrivate, !chatShown, !chat.running {
            if !chat.items.isEmpty { newChat() }
            askLine = true
        } else { toggleChat(floating: false) }
    }

    /// Docks/undocks the chat on the right; `floating` moves it to its own window.
    func toggleChat(floating: Bool) {
        guard AI.level != .off else { return show(AI.offText) }
        askLine = false
        if floating {
            chatOpen = false
            ChatPanel.show(self)
        } else {
            ChatPanel.hide()
            chatOpen.toggle()
        }
    }

    func closeChat() {
        askLine = false
        chatOpen = false
        ChatPanel.hide()
    }

    /// Esc: close the topmost overlay.
    func dismissOverlay() {
        if commandBar != nil { commandBar = nil } else if peek != nil { closePeek() } else { findOpen = false }
    }

    /// Highlighted in the sidebar: the selected tab, or its Split View partner.
    func isActive(_ tab: Tab) -> Bool {
        guard let id = selectedID else { return false }
        return tab.id == id || tab.splitWith == id || selected?.splitWith == tab.id // every row asks: not through `partner`, which reads all tabs
    }

    /// The left/right order of a split pair (the user's, or the sidebar's), or nil if not split.
    func splitPair(_ tab: Tab) -> (Tab, Tab)? {
        guard let p = partner(of: tab) else { return nil }
        if tab.onLeft != p.onLeft { return tab.onLeft ? (tab, p) : (p, tab) }
        let order = ordered
        return (order.firstIndex { $0.id == tab.id } ?? 0) <= (order.firstIndex { $0.id == p.id } ?? 0) ? (tab, p) : (p, tab)
    }

    /// The partner drawn in `tab`'s sidebar row ("A | B"); only when both sit in the same section.
    func rowPartner(_ tab: Tab) -> Tab? {
        guard let (left, right) = splitPair(tab), left.id == tab.id, right.kind == tab.kind else { return nil }
        return right
    }

    /// Sidebar rows: the second tab of a same-section pair is drawn inside the first one's row.
    func sidebarRows(_ list: [Tab]) -> [Tab] {
        list.filter { t in !(splitPair(t).map { $0.1.id == t.id && $0.0.kind == t.kind } ?? false) }
    }

    func openPeek(_ tab: Tab) {
        tab.browser = self
        peek = tab
    }

    func closePeek() {
        peek?.silence()
        peek = nil
    }

    func expandPeek() {
        guard let tab = peek else { return }
        peek = nil
        add(tab, select: true)
        store.lookWhoShares()
    }

    /// ⌘, opens the settings window; ⌘Y history opens as a sidebar tab (reused if already open).
    func openSettings(_ section: SettingsView.Section? = nil) {
        settingsSection = section
        SettingsWindow.show(self)
    }
    func openHistory() { openInternal(Tab.historyURL, title: L("History")) }
    func openBookmarks() { openInternal(Tab.bookmarksURL, title: L("Bookmarks")) }

    func openInternal(_ url: URL, title: String) {
        if let tab = tabs.first(where: { $0.url == url }) {
            selectedID = tab.id
        } else {
            add(Tab(url: url, title: title, lazy: true), select: true)
        }
    }

    /// ⌘T / ⌘⇧N / "New Tab in Profile": open the command bar for a tab in that context.
    func newTab(profile: Profile.ID?? = nil, isPrivate: Bool? = nil) {
        let context = (profile ?? selected?.profile, isPrivate ?? selected?.isPrivate ?? false)
        if UserDefaults.standard.bool(forKey: Prefs.startPage), selectedID != nil { openStartPage() }
        (newTabProfile, newTabPrivate) = context
        commandBar = .newTab // on the start page only its field takes the keyboard
    }

    /// The start page is what a window shows without a tab.
    func openStartPage() {
        guard let from = selectedID else { return }
        selectedID = nil
        startedFrom = from
    }

    /// Back to the tab it was opened from; false when there is none.
    @discardableResult func leaveStartPage() -> Bool {
        guard selectedID == nil, let from = startedFrom, tabs.contains(where: { $0.id == from }) else { return false }
        selectedID = from
        return true
    }

    /// Today tabs always go away. Pinned/favorite tabs only unload (⌘W) unless `remove`,
    /// which takes them out of the sidebar too (the row's × and "Close" in the menu).
    /// Once the page agrees: one with unsaved text asks the user first.
    func close(_ tab: Tab, remove: Bool = false) {
        tab.leave { [weak self] ok in if ok { self?.shut(tab, remove: remove) } }
    }

    func shut(_ tab: Tab, remove: Bool = false) {
        if ReadAloud.shared.tab === tab { ReadAloud.shared.stop() }
        let after = store.windows.filter { $0.selectedID == tab.id }.map { ($0, $0.next(after: tab)?.id) }
        unsplit(tab)
        if extensionsOn { Extensions.shared.closed(tab) }
        if tab.kind == .today || remove {
            if let url = tab.url, !tab.isPrivate { closed.append((url, tab.title, tab.profile)) }
            liftNested(from: tab)
            tab.silence()
            tabs.removeAll { $0.id == tab.id }
            // Last private tab gone: drop the in-memory store, so the next private tab starts clean.
            if tab.isPrivate, !tabs.contains(where: \.isPrivate) { Web.resetPrivate() }
            if !tab.plainHere.isEmpty { Extensions.shared.sitesChanged() }
        } else {
            tab.unload()
        }
        for (w, next) in after { w.selectedID = next }
        if after.isEmpty { save() }
    }

    func reopenClosed() {
        guard let last = closed.popLast() else { return }
        add(Tab(url: last.url, title: last.title, profile: profile(last.profile)?.id), select: true) // a deleted profile's: the personal one
    }

    func cycle(_ step: Int) {
        let order = here
        guard let i = order.firstIndex(where: { $0.id == selectedID }) else { return }
        selectedID = order[(i + step + order.count) % order.count].id
    }

    /// ⌃Tab walks tabs in the order you used them; releasing ⌃ settles on one.
    func cycleRecent(_ step: Int) {
        recent = recent.filter { id in tabs.contains { $0.id == id && otherWindow(for: $0) == nil } }
        guard recent.count > 1 else { return }
        let c = (((recentCursor ?? 0) + step) % recent.count + recent.count) % recent.count
        recentCursor = c
        selectedID = recent[c]
    }

    func endRecentCycle() {
        guard recentCursor != nil, let id = selectedID else { return }
        recentCursor = nil
        recent.removeAll { $0 == id }
        recent.insert(id, at: 0)
    }

    /// ⌘1–8 pick that tab, ⌘9 the last one.
    func select(number n: Int) {
        let order = ordered
        guard !order.isEmpty else { return }
        selectedID = (n == 9 ? order.last : order.indices.contains(n - 1) ? order[n - 1] : nil)?.id ?? selectedID
    }

    func setKind(_ tab: Tab, _ kind: TabKind) {
        guard !tab.isPrivate || kind == .today else { return show(L("Private tabs can't be pinned")) }
        tab.kind = kind
        if kind == .today { tab.windowID = id }
        if kind != .pinned { tab.folder = nil }
        if kind != .today { liftNested(from: tab); tab.parent = nil }
        tab.homeURL = kind == .today ? nil : tab.url
        save()
    }

    /// Drag & drop: put `id` before `target` (or at the end of the section) and give it that section's kind.
    func move(_ id: Tab.ID, before target: Tab.ID?, kind: TabKind, folder: Folder.ID? = nil) {
        guard id != target, let from = tabs.firstIndex(where: { $0.id == id }) else { return }
        if kind == .today, tabs[from].kind == .today, tabs[from].windowID != self.id { take(over: tabs[from]) } // dragged over from another window
        let above = target.flatMap { t in tabs.first { $0.id == t } }
        if kind == .today, let above, nested(in: tabs[from]).contains(where: { $0 === above }) { return } // not under itself
        let tab = tabs.remove(at: from)
        tab.parent = kind == .today && above?.kind == .today ? above?.parent : nil
        if let target, let to = tabs.firstIndex(where: { $0.id == target }) { tabs.insert(tab, at: to) } else { tabs.append(tab) }
        if tab.kind != kind { setKind(tab, kind) }
        tab.folder = kind == .pinned ? folder : nil
        save()
        if let folder = tab.folder { nameFolderSoon(folder) }
    }

    // MARK: Folders (inside Pinned)

    func pinned(in folder: Folder.ID?) -> [Tab] { pinned.filter { $0.folder == folder } }

    @discardableResult func newFolder(with tab: Tab? = nil, in parent: Folder.ID? = nil) -> Folder.ID {
        let f = Folder(name: L("New Folder"), parent: parent)
        if let parent { updateFolder(parent) { $0.open = true } }
        folders.append(f)
        freshFolder = f.id
        if let tab { move(tab.id, before: nil, kind: .pinned, folder: f.id) } else { save() }
        return f.id
    }

    func updateFolder(_ id: Folder.ID, _ change: (inout Folder) -> Void) {
        guard let i = folders.firstIndex(where: { $0.id == id }) else { return }
        change(&folders[i])
        save()
    }

    /// Deleting a folder moves its tabs and subfolders up one level.
    func deleteFolder(_ id: Folder.ID) {
        let parent = folders.first { $0.id == id }?.parent
        for t in pinned(in: id) { t.folder = parent }
        for i in folders.indices where folders[i].parent == id { folders[i].parent = parent }
        folders.removeAll { $0.id == id }
        save()
    }

    /// "Dev / Web" for a nested folder, for menus.
    func path(_ f: Folder) -> String {
        guard let parent = folders.first(where: { $0.id == f.parent }) else { return f.name }
        return path(parent) + " / " + f.name
    }

    func subfolders(of id: Folder.ID?) -> [Folder] { folders.filter { $0.parent == id } }

    /// The folder or any folder inside it holds this tab.
    func folder(_ id: Folder.ID, holds tab: Tab.ID?) -> Bool {
        pinned(in: id).contains { $0.id == tab } || subfolders(of: id).contains { folder($0.id, holds: tab) }
    }

    // MARK: Import

    /// Bookmarks go to the Bookmarks page (folders kept).
    /// URLs already there are skipped. Returns how many were added.
    @discardableResult func importBookmarks(_ marks: [Importer.Bookmark]) -> Int {
        var marked = Set(bookmarks.map(\.url))
        var added = 0
        for b in marks {
            guard marked.insert(b.url).inserted else { continue }
            bookmarks.append(b)
            added += 1
        }
        save()
        write(bookmarks, to: "bookmarks.json")
        return added
    }

    /// ⇧⌘D: the current page into "Bookmarks" (again = removed).
    func toggleBookmark() {
        guard let tab = selected, !tab.isInternal, let url = tab.url else { return }
        if bookmarks.contains(where: { $0.url == url }) {
            deleteBookmarks([url])
            show(L("Bookmark removed"))
        } else {
            bookmarks.append(Importer.Bookmark(folder: "Bookmarks", title: tab.displayTitle, url: url))
            write(bookmarks, to: "bookmarks.json")
            show(L("Bookmarked"))
        }
    }

    func bookmark(_ tabs: [Tab]) {
        for t in tabs where !t.isInternal { if let url = t.url, !bookmarks.contains(where: { $0.url == url }) { bookmarks.append(.init(folder: "Bookmarks", title: t.displayTitle, url: url)) } }
        write(bookmarks, to: "bookmarks.json")
        show(L("Bookmarked"))
    }

    func deleteBookmarks(_ urls: Set<URL>) {
        bookmarks.removeAll { urls.contains($0.url) }
        write(bookmarks, to: "bookmarks.json")
    }

    /// Merges visits (summing counts, keeping the latest time) and keeps the 5000 most recent.
    @discardableResult func importHistory(_ visits: [Visit]) -> Int {
        defer { historyVersion += 1 }
        return historyStore.merge(visits)
    }

    // MARK: Profiles

    func profile(_ id: Profile.ID?) -> Profile? { id.flatMap { id in profiles.first { $0.id == id } } }

    func addProfile() {
        let used = Set(profiles.map(\.color))
        let color = ["D4F0FF", "6E8EF5", "9B7BF2", "F27BA8", "F2A65A", "F2D95A", "6CCB8E", "5AC8D8"].first { !used.contains($0) } ?? "8E8E93"
        profiles.append(Profile(name: L("Profile \(profiles.count + 2)"), color: color))
        write(profiles, to: "profiles.json")
    }

    func renameProfile(_ id: Profile.ID, to name: String) {
        guard let i = profiles.firstIndex(where: { $0.id == id }), !name.isEmpty else { return }
        profiles[i].name = name
        write(profiles, to: "profiles.json")
    }

    /// Closes the profile's tabs and erases its cookies and site data.
    func deleteProfile(_ id: Profile.ID) {
        for t in tabs where t.profile == id {
            t.kind = .today
            close(t)
        }
        profiles.removeAll { $0.id == id }
        forgetDrafts { $0.profile == id }
        write(profiles, to: "profiles.json")
        forgetRules { $0.profile == id }
        watches.removeAll { $0.profile == id }
        KeptSignIns.stale = true // without its own
        Task { await Web.removeProfileData(id) }
    }

    /// No profile and no tab has it. Never said while a part of the list may be missing: one that couldn't be read now, or was put
    /// aside before, had profiles whose sites must not be lost with it.
    func isGone(_ id: Profile.ID) -> Bool {
        guard let dir = store.dir, store.files["profiles.json"] == .whole, Kept.copies(of: dir.appending(path: "profiles.json")) == [] else { return false }
        return profile(id) == nil && !tabs.contains { $0.profile == id }
    }

    /// Data of deleted profiles that WebKit still held on to when Blue quit.
    func removeAbandoned(_ stores: [Profile.ID]) async {
        for id in stores where isGone(id) { await Web.removeProfileData(id) }
    }

    // MARK: Boosts & downloads

    nonisolated static func boostHost(_ url: URL?) -> String? {
        url?.host().map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 }
    }

    /// nil deletes the user's own CSS and script; ready-made ones they turned on stay.
    func setBoost(_ boost: Boost?, for host: String) {
        let ideas = boosts[host]?.ideas ?? [:]
        let new = boost ?? (ideas.isEmpty ? nil : Boost(ideas: ideas))
        boosts[host] = new.flatMap { $0.isEmpty && ($0.ideas ?? [:]).isEmpty ? nil : $0 }
        saveBoosts()
        selected?.webView.reload()
    }

    /// New pages get the current Boosts; the open page keeps what it has (Hide Elements already hid it).
    func saveBoosts() {
        Web.install(boosts: boosts)
        write(boosts, to: "boosts.json")
    }

    /// A page failed for lack of a connection: try again by itself once there is one.
    func watchNetwork() {
        guard network == nil, tabs.contains(where: { $0.loadError?.offline == true }) else { return }
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { path in
            guard path.status == .satisfied else { return }
            Task { @MainActor [weak self] in
                // Names and routes come back a moment after the link does.
                try? await Task.sleep(for: .seconds(1))
                guard let self, self.network === monitor else { return }
                monitor.cancel()
                self.network = nil
                for t in self.tabs where t.loadError?.offline == true { t.reload() }
            }
        }
        network = monitor
        monitor.start(queue: .global(qos: .utility))
    }

    func resetToHome(_ tab: Tab) {
        if let home = tab.homeURL { tab.load(home) }
    }

    func duplicate(_ tab: Tab) {
        if let url = tab.url { add(tab.sibling(url), select: true) } // a private one stays private
    }

    func copyURL() {
        guard let url = selected?.url else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(CleanLinks.shared(url).absoluteString, forType: .string)
        show(L("Copied URL"))
    }

    /// ⌘P: the system print sheet, which also saves as PDF.
    func printPage() {
        guard let tab = selected, !tab.isInternal, let window = tab.webView.window else { return }
        let op = tab.webView.printOperation(with: .shared)
        op.view?.frame = tab.webView.bounds // without a frame WebKit prints blank pages
        op.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
    }

    func zoom(_ delta: Double?) {
        guard let tab = selected else { return }
        let z = delta.map { min(3, max(0.3, tab.webView.pageZoom + $0)) } ?? Prefs.defaultZoom
        tab.webView.pageZoom = z
        Zoom.set(z, for: tab.url)
        show("\(Int((z * 100).rounded()))%")
    }

    func show(_ message: String) {
        toast = message
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            if toast == message { toast = nil }
        }
    }

    // MARK: Archive

    /// Memory saver: unload background pages nobody looked at for `sleepAfter` (not playing audio,
    /// not the visible split partner). The tab stays in the sidebar and reloads when opened.
    /// `keep`: so many of the last used ones in a window stay for an hour: those are what one goes back to.
    func sleepIdleTabs(now: Date = .now, after: TimeInterval? = Prefs.sleepAfter, keep: Int = 0) {
        guard let after else { return }
        let last = Set(store.windows.flatMap { $0.recent.prefix(keep) })
        let idle: @MainActor (Tab) -> Bool = { [self] t in
            t.isLoaded && !isShown(t) && !t.isPlaying && !t.inCall && !Prefs.keepsAwake(t.url?.host())
                // An agent's tab is in use while it works there, however long ago it was opened.
                && now.timeIntervalSince(t.lastActive) > (last.contains(t.id) ? max(after, 3600) : after) && (!t.agent || t.agentDoing == nil && now.timeIntervalSince(t.agentAt) > max(after, 120))
        }
        // Short of memory: at once, without a picture.
        unlessUnfinished(tabs.filter(idle), still: idle) { for t in $0 { if after == 0 { t.unload() } else { t.sleep { idle(t) } } } }
    }

    func archiveStale(now: Date = .now, after: TimeInterval? = Prefs.archiveAfter) {
        guard let after else { return }
        let stale: @MainActor (Tab) -> Bool = { [self] t in
            t.kind == .today && !t.agent && !t.isPrivate && !isShown(t) && now.timeIntervalSince(t.lastActive) > after && tabs.contains { $0 === t }
        }
        unlessUnfinished(tabs.filter(stale), still: stale) { [self] in archiveTabs($0) }
    }

    /// "Clear": archive every Today tab without unfinished text.
    func clearToday() {
        unlessUnfinished(today, still: { [self] t in today.contains { $0 === t } }, stays: { [self] in show(L("A tab with unfinished text stays")) }) { [self] list in
            archiveTabs(list)
            if list.contains(where: { $0.id == selectedID }) { selectedID = ordered.first { $0.isLoaded }?.id }
        }
    }

    /// Room for everything someone had open in another browser (ImportArc.swift).
    static let archiveLimit = 2000

    func archiveTabs(_ list: [Tab]) {
        guard !list.isEmpty else { return }
        list.forEach(unsplit)
        let ids = Set(list.map(\.id))
        let entries = list.filter { !$0.isPrivate }.compactMap { t in t.url.map { Archived(url: $0, title: t.displayTitle, date: .now, profile: t.profile) } }
        archive.removeAll { a in entries.contains { $0.id == a.id } }
        archive.insert(contentsOf: entries, at: 0)
        archive = Array(archive.prefix(Self.archiveLimit))
        list.forEach { liftNested(from: $0); $0.silence() }
        tabs.removeAll { ids.contains($0.id) }
        write(archive, to: "archive.json")
        save()
    }

    func unarchive(_ item: Archived) {
        archive.removeAll { $0.id == item.id }
        write(archive, to: "archive.json")
        add(Tab(url: item.url, title: item.title, profile: profile(item.profile)?.id), select: true)
    }

    // MARK: History & suggestions

    func deleteHistory(_ urls: Set<URL>) {
        historyStore.delete(urls)
        Watching.startOver(self) { urls.contains($0.url) }
        let pages = Set(urls.compactMap(Tab.place))
        forgetDrafts { pages.contains($0.page) }
        historyVersion += 1
    }

    func clearHistory(since: Date = .distantPast) {
        historyStore.clear(since: since)
        Watching.startOver(self) { $0.last >= since }
        forgetDrafts { $0.date >= since }
        historyVersion += 1
        store.journalVersion += 1
        show(L("History cleared"))
    }

    func clearWebsiteData() async {
        KeptSignIns.forget()
        forgetDrafts()
        await clear(WKWebsiteDataStore.allWebsiteDataTypes())
        show(L("Cookies and site data cleared"))
    }

    func clearCache() async {
        await clear([WKWebsiteDataTypeDiskCache, WKWebsiteDataTypeMemoryCache, WKWebsiteDataTypeFetchCache])
        show(L("Cache cleared"))
    }

    /// In every profile.
    private func clear(_ types: Set<String>) async {
        for id in [nil] + profiles.map({ Optional($0.id) }) {
            await Web.store(profile: id, isPrivate: false).removeData(ofTypes: types, modifiedSince: .distantPast)
        }
    }

    func didVisit(_ tab: Tab, title: String? = nil) {
        guard !tab.isPrivate, let url = tab.url, ["http", "https"].contains(url.scheme) else { return }
        KeptSignIns.stale = true
        guard !tab.agent else { return } // what agents open is in their journal
        if let news = tab.awaited { tab.awaited = nil; present(news, in: tab) }
        if !missed(tab, url, title: title) { visited(tab, url, title: title) }
    }

    func visited(_ tab: Tab, _ url: URL, title: String?) {
        historyStore.record(url, title: title ?? tab.title)
        keepText(of: tab, at: url)
        offerDrafts(on: tab)
        historyVersion += 1
        save()
    }

    /// The title of the page last visited there came, or changed at once.
    func didTitle(_ tab: Tab, _ title: String) {
        guard !tab.isPrivate, !tab.agent, let url = tab.url, tab.refused[Tab.place(url) ?? ""] == nil else { return }
        historyStore.retitle(url, title)
        historyVersion += 1
    }

    func suggestions(for query: String) -> [Suggestion] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return [] }
        let open = !Prefs.on(Prefs.fieldTabs) ? [] : tabs.filter { $0.id != selectedID && ($0.displayTitle.lowercased().contains(q) || ($0.url?.absoluteString.lowercased().contains(q) ?? false)) }
            .compactMap { t in t.url.map { Suggestion(url: $0, title: t.displayTitle, tab: t) } }
        var seen = Set(open.map(\.url))
        guard Prefs.on(Prefs.fieldPages) else { return Array(open.prefix(8)) }
        let marked = bookmarks.filter { ($0.title.lowercased().contains(q) || $0.url.absoluteString.lowercased().contains(q)) && seen.insert($0.url).inserted }
            .prefix(3).map { Suggestion(url: $0.url, title: "★ " + $0.title) }
        let past = historyStore.search(q).filter { !seen.contains($0.url) }
            .map { Suggestion(url: $0.url, title: $0.title) }
        seen.formUnion(past.map(\.url))
        // Last and few: words said on a page, unless an address is being typed.
        let said = !Prefs.on(PageText.key) || q.count < 4 || q.contains(".") || q.contains("/") ? [] : historyStore.find(q, limit: 5).filter { !seen.contains($0.visit.url) }
            .prefix(2).map { Suggestion(url: $0.visit.url, title: $0.visit.title, place: $0.place) }
        return Array((open + marked + past.prefix(8 - said.count) + said).prefix(8))
    }

    var frequentHosts: [String] { historyStore.frequent().compactMap { $0.url.host() } }

    /// Before typing (Settings → Field): tabs used last, then the sites visited most this month that aren't open.
    func startSuggestions() -> [Suggestion] {
        let open = Set(tabs.compactMap { $0.url?.host() })
        let often = !Prefs.on(Prefs.fieldFrequent) ? [] : historyStore.frequent().filter { !open.contains($0.url.host() ?? "") }.prefix(4)
            .map { Suggestion(url: $0.url, title: $0.title) }
        return Watching.news(self) + Routines.news(self) + recentTabs() + often
    }

    func recentTabs() -> [Suggestion] {
        var seen = Set<URL>()
        return !Prefs.on(Prefs.fieldRecent) ? [] : tabs.filter { $0.id != selectedID && !$0.agent && $0.url.map { seen.insert($0).inserted } == true }
            .sorted { $0.lastActive > $1.lastActive }.prefix(5).map { Suggestion(url: $0.url!, title: $0.displayTitle, tab: $0) }
    }

    // MARK: Persistence

    struct SavedTab: Codable {
        var url: URL
        var title: String
        var kind: TabKind?
        var home: URL?
        var lastActive: Date?
        var split: Int?
        var left: Bool?
        var folder: Folder.ID?
        var profile: Profile.ID?
        var name: String?
        var num: Int?
        var window: UUID?
        var parent: Int?
        var collapsed: Bool?
    }
    struct SavedWindow: Codable { var id: UUID; var selected: Int?; var frame: String? }
    /// `selected` is the main window's; the others are in `windows`.
    struct Session: Codable {
        var tabs: [SavedTab]; var selected: Int?; var folders: [Folder]?; var windows: [SavedWindow]?
        /// Every record was read (TabCopies.swift).
        var whole = true
        private enum CodingKeys: CodingKey { case tabs, selected, folders, windows }
    }

    /// Tabs, history, bookmarks. Named for the app's first name on purpose, like the bundle id, the Keychain items and
    /// the "samesame://" pages: renaming any of them would leave the user's data behind.
    nonisolated static let dir = URL.applicationSupportDirectory.appending(path: "Samesame")

    func save() { write(makeSession(), to: "session.json") }

    /// What survives a restart: everything except blank and private tabs.
    func makeSession() -> Session {
        let live = tabs.filter { $0.url != nil && $0.url?.absoluteString != "about:blank" && !$0.isPrivate && !$0.agent }
        return Session(
            tabs: live.map { t in
                SavedTab(url: t.url!, title: t.title, kind: t.kind, home: t.homeURL, lastActive: t.lastActive,
                         split: t.splitWith.flatMap { id in live.firstIndex { $0.id == id } }, left: t.onLeft ? true : nil, folder: t.folder,
                         profile: t.profile, name: t.customTitle, num: t.num, window: t.windowID,
                         parent: t.parent.flatMap { id in live.firstIndex { $0.id == id } }, collapsed: t.collapsed ? true : nil)
            },
            selected: live.firstIndex { $0.id == store.windows[0].selectedID },
            folders: folders,
            windows: store.windows.dropFirst().map { w in SavedWindow(id: w.id!, selected: live.firstIndex { $0.id == w.selectedID }, frame: w.window?.frameDescriptor ?? w.frame) })
    }

    private func restore() {
        // One-time move of the old history.json into history.db.
        let old: [Visit] = load("history.json")
        if !old.isEmpty, let dir = store.dir, store.files["history.json"] != .locked {
            historyStore.merge(old)
            try? FileManager.default.removeItem(at: dir.appending(path: "history.json"))
        }
        archive = load("archive.json")
        bookmarks = load("bookmarks.json")
        boosts = load("boosts.json")
        profiles = load("profiles.json")
        linkRules = load("links.json")
        store.watches = load("watches.json")
        restoreDownloads()
        Web.install(boosts: boosts)
        let session = lastSession()
        if store.files.values.contains(where: { $0 == .damaged || $0 == .locked }) {
            Task { try? await Task.sleep(for: .seconds(2)); if toast == nil { show(L("Some saved data was damaged. The file is kept in Blue's folder")) } }
        }
        if persist { KeptSignIns.restore { id in self.isGone(id) && session?.tabs.contains { $0.profile == id } != true } }
        guard let session else { return }
        for saved in session.tabs {
            let tab = Tab(url: saved.url, title: saved.title, lazy: true, profile: saved.profile, num: saved.num)
            tab.kind = saved.kind ?? .today
            tab.homeURL = saved.home
            tab.lastActive = saved.lastActive ?? .now
            tab.folder = saved.folder
            tab.customTitle = saved.name
            tab.windowID = saved.window
            tab.browser = self
            tabs.append(tab)
        }
        folders = session.folders ?? []
        for (i, saved) in session.tabs.enumerated() {
            if let j = saved.split, tabs.indices.contains(j) { (tabs[i].splitWith, tabs[i].onLeft) = (tabs[j].id, saved.left ?? false) }
            if let j = saved.parent, tabs.indices.contains(j) { tabs[i].parent = tabs[j].id }
            tabs[i].collapsed = saved.collapsed ?? false
        }
        if let i = session.selected, tabs.indices.contains(i) {
            selectedID = tabs[i].id
            // Property observers don't run during init, so load the restored tab (and its split partner) here.
            tabs[i].loadIfNeeded()
            partner(of: tabs[i])?.loadIfNeeded()
        }
        let live = tabs
        for w in session.windows ?? [] where w.selected != nil || live.contains(where: { $0.windowID == w.id }) {
            let b = Browser(store: store, id: w.id)
            b.frame = w.frame
            store.windows.append(b)
            if let i = w.selected, live.indices.contains(i) { b.selectedID = live[i].id }
        }
        // A window that didn't come back leaves its tabs to the main one.
        for t in live where !store.windows.contains(where: { $0.id == t.windowID }) { t.windowID = nil }
    }

    func write<T: Encodable & Sendable>(_ value: T, to file: String) {
        guard let dir = store.dir, store.files[file] != .locked else { return }
        DiskWriter.shared.write(value, to: dir.appending(path: file))
    }

    func load<T: Records>(_ file: String) -> T {
        guard let dir = store.dir else { return T() }
        let (records, state): (T, Kept.State) = Kept.open(dir.appending(path: file))
        store.files[file] = state
        return records
    }

    /// Is it a site, or something with a dot in it to look up ("node.js", "README.md", "3.14")? A site's name ends in an ending
    /// that exists or that home networks use, or has a port. Endings that files have too count as a site's, unless it's a bare
    /// name with a capital letter or one that such files usually have; with a path or a port it's always the site.
    nonisolated static func isAddress(_ s: String) -> Bool {
        let end = s.firstIndex { "/?#".contains($0) } ?? s.endIndex
        var host = s[..<end].split(separator: "@").last ?? ""
        if host.last == "." { host.removeLast() }
        let named = host.replacing(/:\d{1,5}$/, with: "")
        let labels = named.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count > 1, !labels.contains(""), let ending = labels.last?.lowercased() else { return false }
        if named.count < host.count || ["local", "lan", "home", "internal", "corp", "test", "localhost"].contains(ending) { return true }
        guard Int(ending) == nil, isPublicSuffix(ending) ?? true else { return false }
        guard end == s.endIndex, labels.count == 2, ["md", "rs", "py", "sh", "pl", "cc", "ps", "so", "zip", "mov"].contains(ending) else { return true }
        return !labels[0].contains(where: \.isUppercase)
            && !["readme", "changelog", "contributing", "license", "todo", "main", "lib", "mod", "setup", "install", "run", "build", "test"].contains(labels[0])
    }

    /// "github.com" → https, "localhost:3000" and "192.168.1.1" → http (a bare number seldom has a certificate), anything else → search.
    nonisolated static func url(from input: String) -> URL {
        let s = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.contains("://"), let url = URL(string: s) { return url }
        if !s.contains(" ") {
            if s.hasPrefix("localhost") || s.wholeMatch(of: /\d{1,3}(\.\d{1,3}){3}([:\/?#].*)?/) != nil, let url = URL(string: "http://" + s) { return url }
            if isAddress(s), let url = URL(string: "https://" + s), url.host() != nil { return url }
        }
        // Site search: "yt lo-fi", "gh swift", "w Tbilisi" search that site directly.
        if let space = s.firstIndex(of: " "), let site = Prefs.siteSearch[s[..<space].lowercased()] {
            let q = s[space...].trimmingCharacters(in: .whitespaces)
            let encoded = q.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(["&", "+", "="])) ?? q
            if !q.isEmpty, let url = URL(string: site.contains("%s") ? site.replacingOccurrences(of: "%s", with: encoded) : site + encoded) { return url }
        }
        return Prefs.engine.url(s)
    }

    nonisolated static let siteSearch = [
        "yt": "https://www.youtube.com/results?search_query=",
        "gh": "https://github.com/search?q=",
        "w": "https://en.wikipedia.org/w/index.php?search=",
        "wr": "https://ru.wikipedia.org/w/index.php?search=",
        "maps": "https://maps.apple.com/?q=",
        "gm": "https://www.google.com/maps/search/",
        "x": "https://x.com/search?q=",
        "r": "https://www.reddit.com/search/?q=",
        "a": "https://www.amazon.com/s?k=",
        "so": "https://stackoverflow.com/search?q=",
        "npm": "https://www.npmjs.com/search?q=",
        "tr": "https://translate.google.com/?sl=auto&text=",
    ]
}

/// Disk writes off the main thread, coalesced: a burst of saves (every page load touches the session)
/// becomes one encode + write per file 3 s later; quitting flushes.
final class DiskWriter: @unchecked Sendable {
    static let shared = DiskWriter()
    private let queue = DispatchQueue(label: "samesame.disk", qos: .utility)
    private var pending: [URL: @Sendable () -> Data?] = [:] // latest value per file wins
    private var scheduled = false

    func write<T: Encodable & Sendable>(_ value: T, to url: URL) {
        queue.async { [self] in
            pending[url] = { try? JSONEncoder().encode(value) }
            guard !scheduled else { return }
            scheduled = true
            queue.asyncAfter(deadline: .now() + 3) { [self] in flush() }
        }
    }

    /// Called at quit so the last changes aren't lost.
    func flushNow() { queue.sync { flush() } }

    private func flush() {
        scheduled = false
        for (url, encode) in pending {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? encode()?.write(to: url, options: .atomic)
            chmod(url.path, 0o600) // nobody else on this Mac
        }
        pending = [:]
        malloc_zone_pressure_relief(nil, 0) // hand the encoder's freed buffers back to macOS
    }
}
