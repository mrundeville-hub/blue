import SwiftUI
import UserNotifications
import WebKit

// Watching a page: Blue opens it out of sight every few hours, in its own profile, compares it on this Mac, and says when
// something changed. No agent and no model; those only when the user hands them a change (NewsBar).

struct Watch: Codable, Identifiable, Equatable {
    /// Why there is nothing to compare. Said once, and never as a change.
    enum Trouble: String, Codable { case signIn, missing, failed, elsewhere, restless }

    var id = UUID()
    var url: URL
    var profile: Profile.ID?
    var title: String
    var part: Part?
    /// Hours between looks.
    var every = 6
    var on = true
    /// When it was last looked at, and where the address led the first time.
    var last = Date.distantPast
    var landed: URL?
    /// What it said then (PageLines.swift), and what it said when the user last heard of it, if that is something else.
    var said: String?
    var seen: String?
    var seenAt: Date?
    /// Places that differ on every loading.
    var restless: Set<UInt32> = []
    /// What changed, until the user has looked.
    var news: String?
    var trouble: Trouble?
    /// Times in a row there was trouble.
    var fails = 0

    /// Half as often on battery; after trouble sooner, in case it was a passing one.
    func isDue(now: Date = .now, battery: Bool) -> Bool {
        on && now.timeIntervalSince(last) >= Double(fails == 1 || fails == 2 ? 1 : every) * (battery ? 7200 : 3600) - 30
    }

    var name: String { title.isEmpty ? url.host() ?? url.absoluteString : title }
}

/// One loading of a page nobody looks at: no window, so for the page it is a tab in the background, which marks nothing as read.
/// No sound, no windows, no questions, no downloads, no other apps, and no extensions.
@MainActor
final class QuietPage: NSObject, WKNavigationDelegate, WKUIDelegate {
    enum Answer: Equatable { case said(String, landed: URL), trouble(Watch.Trouble), offline }

    private let view: WKWebView
    private var status = 0, end: CheckedContinuation<(any Error)?, Never>?

    private init(_ profile: Profile.ID?) {
        let c = Web.configuration(profile: profile)
        c.webExtensionController = nil
        c.mediaTypesRequiringUserActionForPlayback = .all
        view = WKWebView(frame: NSRect(origin: .zero, size: Stage.size), configuration: c)
        super.init()
        (view.navigationDelegate, view.uiDelegate) = (self, self)
        Tab.setMuted(view, true)
    }

    static func read(_ w: Watch) async -> Answer {
        let page = QuietPage(w.profile)
        defer { page.view.stopLoading(); page.view.navigationDelegate = nil }
        var request = URLRequest(url: w.url)
        request.cachePolicy = .reloadRevalidatingCacheData
        let limit = Task { try? await Task.sleep(for: .seconds(40)); page.finish(URLError(.timedOut)) }
        defer { limit.cancel() } // it holds the page, and the page holds a process
        let error = await withCheckedContinuation { c in
            page.end = c
            page.view.load(request)
        }
        if let error { return LoadError(error, tried: w.url)?.offline == true ? .offline : .trouble(.failed) }
        await PageLines.settled(page.view)
        guard let at = page.view.url else { return .trouble(.failed) }
        if page.status == 401 || page.status == 403 || Agent.isSignIn(at) && !Agent.isSignIn(w.url) { return .trouble(.signIn) }
        if page.status >= 400 { return .trouble(.failed) }
        if (try? await page.view.callAsyncJavaScript(PageLines.js + "return asks()", contentWorld: .defaultClient)) as? Bool == true { return .trouble(.signIn) }
        if let landed = w.landed, landed.host() != at.host() || landed.path() != at.path() { return .trouble(.elsewhere) }
        let lines = await PageLines.read(page.view, part: w.part, said: w.said)
        return lines.flatMap { $0.isEmpty ? nil : .said($0, landed: at) } ?? .trouble(w.part == nil ? .failed : .missing)
    }

    private func finish(_ error: (any Error)?) { end?.resume(returning: error); end = nil }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, preferences: WKWebpagePreferences) async -> (WKNavigationActionPolicy, WKWebpagePreferences) {
        let url = action.request.url, main = action.targetFrame?.isMainFrame != false
        guard AppLinks.link(url) == nil, !action.shouldPerformDownload, action.targetFrame != nil else { return (.cancel, preferences) }
        let site = main ? url : webView.url, plain = SiteControls.has(.plain, site)
        Tab.guarded(preferences, main ? url : nil, plain: plain)
        if main {
            Web.leave(webView, alone: plain)
            preferences.allowsContentJavaScript = plain || !SiteControls.javaScriptOff(url)
            if !plain { PageWeight.apply(url, preferences) }
        }
        AdBlock.allow(!plain && !SiteControls.has(.adblockOff, site), preferences)
        return (.allow, preferences)
    }
    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        if response.isForMainFrame { status = (response.response as? HTTPURLResponse)?.statusCode ?? 0 }
        return response.canShowMIMEType ? .allow : .cancel
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finish(nil) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) { finish(error) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        if (error as NSError).code != NSURLErrorCancelled { finish(error) } // the page went on to another by itself
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { finish(URLError(.unknown)) }
    func webView(_ webView: WKWebView, respondTo challenge: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        let space = challenge.protectionSpace
        if let trust = space.serverTrust, Certificates.isTrusted(trust, "\(space.host):\(space.port)") { return (.useCredential, URLCredential(trust: trust)) }
        return (.performDefaultHandling, nil)
    }

    // Alerts, windows and files get WebKit's own no when nobody answers; these would ask by themselves.
    func webView(_ webView: WKWebView, decideMediaCapturePermissionsFor origin: WKSecurityOrigin, initiatedBy frame: WKFrameInfo, type: WKMediaCaptureType) async -> WKPermissionDecision { .deny }
    @objc(webView:requestGeolocationPermissionForOrigin:initiatedByFrame:decisionHandler:)
    func webView(_ webView: WKWebView, requestGeolocationPermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo, decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void) { decisionHandler(.deny) }
}

@MainActor
enum Watching {
    static let hours = [1, 3, 6, 12, 24]
    /// The one page being looked at.
    private(set) static var busy: Watch.ID?
    /// Between two loadings that are to tell what changes by itself.
    static var pause = Duration.seconds(8)

    static func on(_ tab: Tab, _ browser: Browser) -> Watch? { browser.watches.first { $0.profile == tab.profile && Tab.place($0.url) == Tab.place(tab.url) } }

    /// The same sites as for the text of pages (PageText.swift): nothing is kept of private tabs, banks and the like.
    static func may(_ tab: Tab) -> Bool {
        guard !tab.isPrivate, !tab.agent, let url = tab.url, ["http", "https"].contains(url.scheme), let host = url.host() else { return false }
        return !Agent.isSensitive(host)
    }

    static func start(_ tab: Tab, _ browser: Browser, part: Part? = nil, text: String = "") {
        guard may(tab), let url = tab.url else { return browser.show(L("Blue can't watch this page")) }
        var w = on(tab, browser) ?? Watch(url: url, profile: tab.profile, title: "")
        let old = w.id
        (w.id, w.on, w.part, w.said, w.seen, w.news, w.trouble, w.fails, w.landed, w.restless, w.last) = (UUID(), true, part, nil, nil, nil, nil, 0, nil, [], .distantPast)
        if part == nil { w.title = tab.displayTitle } else if !text.isEmpty { w.title = "\(tab.displayTitle): \(text.prefix(40))" }
        browser.watches = browser.watches.filter { $0.id != old } + [w]
        browser.show(L("Blue will tell you when it changes"))
        if Bundle.main.bundleIdentifier == "app.samesame.browser" { Task { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) } }
        Task { await look(w.id, browser) }
    }

    static func stop(_ id: Watch.ID, _ browser: Browser) { browser.watches.removeAll { $0.id == id } }

    /// The user points at the part on the page.
    static func choosePart(_ tab: Tab, _ browser: Browser) {
        guard may(tab) else { return browser.show(L("Blue can't watch this page")) }
        Task {
            let picked = try? await tab.webView.callAsyncJavaScript(PageLines.js + "return new Promise(answer => {" + ElementHider.picker(L("Click the part to watch · Esc to cancel"),
                "stop(); answer([path(target), target.localName, compose([...read(target, true)].flatMap(l => [...l.nodes, null]))]);", left: "answer(null);") + "})", contentWorld: .defaultClient) as? [String]
            guard let picked, picked.count == 3 else { return }
            guard !picked[2].isEmpty else { return browser.show(L("There is no text in that part")) }
            start(tab, browser, part: Part(path: picked[0], tag: picked[1]), text: picked[2])
        }
    }

    /// From the minute timer: the one waiting longest, and none while the last is still loading, the screen sleeps or the Mac saves power.
    static func runDue(_ browser: Browser, now: Date = .now) {
        guard !browser.watches.isEmpty, busy == nil, CGDisplayIsAsleep(CGMainDisplayID()) == 0, !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
        let battery = EnergySaver.onBattery
        if let w = browser.watches.filter({ $0.isDue(now: now, battery: battery) }).min(by: { $0.last < $1.last }) { Task { await look(w.id, browser) } }
    }

    static func look(_ id: Watch.ID, _ browser: Browser) async {
        guard busy == nil, var w = browser.watches.first(where: { $0.id == id }) else { return } // the timer comes back to it
        busy = id
        defer { busy = nil }
        let answer = await QuietPage.read(w)
        guard case .said(let read, let landed) = answer else {
            if case .trouble(let t) = answer { change(id, browser) { $0.last = .now; stumble(&$0, t) } }
            return // offline isn't the page's fault: again in a minute
        }
        w.landed = w.landed ?? landed
        w.last = .now
        let before = w.said
        w.said = read
        let first = before == nil
        var found = Compare.Result()
        if let before { found = await compare(before, read, w) }
        if first || !found.changes.isEmpty {
            // Once more: what differs between two loadings in a row differs by itself.
            try? await Task.sleep(for: pause)
            guard case .said(let again, _) = await QuietPage.read(w) else { return change(id, browser) { $0.last = .now; $0.fails = 1 } }
            let noise = await compare(read, again, w)
            w.restless.formUnion(noise.places)
            w.said = again
            if w.part != nil && !noise.changes.isEmpty && first || noise.same < 0.5 {
                return change(id, browser) { $0.last = .now; $0.fails = 2; stumble(&$0, .restless) }
            }
            if let before { found = await compare(before, again, w) }
        }
        guard browser.watches.contains(where: { $0.id == id }) else { return } // stopped meanwhile
        (w.trouble, w.fails) = (nil, 0)
        if let before, !found.changes.isEmpty {
            if w.seen == nil { (w.seen, w.seenAt) = (before, browser.watches.first { $0.id == id }?.last) }
            let all = await compare(w.seen!, w.said!, w).changes // since the user last heard of it
            if all.isEmpty { (w.seen, w.seenAt, w.news) = (nil, nil, nil) } // it is back as it was
            else {
                w.news = found.changes[0].brief + (found.changes.count > 1 ? " " + L("and \(found.changes.count - 1) more") : "")
                tell(w, w.news!)
            }
        } else if before != nil, found.places == [0], found.same < 0.5 { // another page altogether
            if w.seen == nil { (w.seen, w.seenAt) = (before, .now) }
            w.news = L("Almost everything on it is different")
            tell(w, w.news!)
        }
        let done = w
        change(id, browser) { now in let (every, on) = (now.every, now.on); now = done; (now.every, now.on) = (every, on) }
    }

    private static func compare(_ a: String, _ b: String, _ w: Watch) async -> Compare.Result {
        await Task.detached(priority: .utility) { [care = care(w), restless = w.restless] in Compare.run(a, b, care, restless: restless) }.value
    }
    private static func care(_ w: Watch) -> Compare.Care { w.part == nil ? .page : .part }

    /// Said the third time in a row, so not for a site that was down for an hour; what was said isn't repeated.
    private static func stumble(_ w: inout Watch, _ t: Watch.Trouble) {
        let first = w.said == nil
        w.fails = first && w.trouble == nil ? 3 : w.fails + 1 // the first look answers at once
        guard w.fails >= 3 else { return }
        w.trouble = t
        if w.fails == 3 { tell(w, words(t)) }
        if t == .restless || first && t != .failed { w.on = false }
    }

    static func words(_ t: Watch.Trouble) -> String {
        switch t {
        case .signIn: L("The page asks for a password. Open it and sign in, then Blue goes on. A page that always asks can't be watched.")
        case .missing: L("The part you chose isn't on the page.")
        case .failed: L("The page doesn't open.")
        case .elsewhere: L("The address leads to another page now.")
        case .restless: L("It is different on every loading, so a real change can't be told. Choose a smaller part.")
        }
    }

    private static func change(_ id: Watch.ID, _ browser: Browser, _ how: (inout Watch) -> Void) {
        guard let i = browser.watches.firstIndex(where: { $0.id == id }) else { return }
        var w = browser.watches[i]
        how(&w)
        browser.watches[i] = w
    }

    private static func tell(_ w: Watch, _ text: String) {
        let c = UNMutableNotificationContent()
        (c.title, c.body, c.sound, c.userInfo) = (w.name, String(text.prefix(240)), .default, ["watch": w.id.uuidString])
        deliver(UNNotificationRequest(identifier: "watch \(w.id)", content: c, trigger: nil))
    }
    /// Tests look here. Outside the app there is no notification center.
    static var deliver: (UNNotificationRequest) -> Void = { if Bundle.main.bundleIdentifier == "app.samesame.browser" { Notify.deliver($0) } }

    /// The page, with what changed shown on it.
    static func open(_ id: Watch.ID, _ browser: Browser) {
        guard let w = browser.watches.first(where: { $0.id == id }) else { return }
        let news = w.seen.map { PageNews(url: w.url, since: w.seenAt ?? w.last, base: $0, care: care(w), part: w.part, list: Compare.run($0, w.said ?? "", care(w), restless: w.restless).changes) }
        let tab: Tab
        if let t = browser.tabs.first(where: { $0.profile == w.profile && !$0.isPrivate && !$0.agent && $0.url == w.url && $0.typed.isEmpty }) {
            tab = t
            tab.awaited = news
            let loaded = t.isLoaded
            browser.selectedID = t.id
            if loaded { t.reload() }
        } else {
            tab = Tab(url: w.url, title: "", lazy: true, profile: w.profile)
            tab.awaited = news
            browser.add(tab, select: true)
        }
        change(id, browser) { ($0.news, $0.seen, $0.seenAt) = (nil, nil, nil); if $0.trouble != nil { $0.last = .distantPast; $0.on = true; $0.fails = min($0.fails, 2) } }
    }

    /// The text goes when the history goes; the watch begins again.
    static func startOver(_ browser: Browser, _ which: (Watch) -> Bool) {
        guard browser.watches.contains(where: which) else { return }
        browser.watches = browser.watches.map { w in
            guard which(w) else { return w }
            var w = w
            (w.said, w.seen, w.seenAt, w.news, w.restless, w.last) = (nil, nil, nil, nil, [], .distantPast)
            return w
        }
    }

    /// Above the field before typing.
    static func news(_ browser: Browser) -> [Suggestion] {
        browser.watches.filter { $0.news != nil }.prefix(3).map { w in
            Suggestion(url: URL(string: "samesame://watch/\(w.id)")!, title: "\(w.name.prefix(40)): \(w.news!.prefix(80))", action: { browser.commandBar = nil; open(w.id, browser) }, section: "Now")
        }
    }

    static func every(_ hours: Int) -> String { hours == 24 ? L("Every day") : hours == 1 ? L("Every hour") : L("Every \(hours) hours") }

    static func status(_ w: Watch) -> String {
        if let t = w.trouble { return words(t) }
        if let n = w.news { return n }
        return every(w.every) + (w.last == .distantPast ? "" : " · " + L("looked \(w.last.formatted(.relative(presentation: .named)))"))
    }
}

extension Browser {
    /// A watched page opened from its news: shown at once, not offered.
    func present(_ news: PageNews, in tab: Tab) {
        let view = tab.webView
        Task {
            await PageLines.settled(view)
            guard tab.owns(view), Tab.place(tab.url) == Tab.place(news.url) else { return }
            tab.news = news
            await showNews(tab)
        }
    }
}

/// How often, which part, now: for one watched page, in Site Controls and in Settings.
struct WatchMenu: View {
    let watch: Watch, browser: Browser

    var body: some View {
        Picker("Look", selection: Binding(get: { watch.every }, set: { h in if let i = browser.watches.firstIndex(where: { $0.id == watch.id }) { browser.watches[i].every = h } })) {
            ForEach(Watching.hours, id: \.self) { Text(Watching.every($0)).tag($0) }
        }
        .pickerStyle(.inline).labelsHidden()
        Divider()
        Button("Look Now") { Task { await Watching.look(watch.id, browser) } }
    }
}

struct WatchedPages: View {
    @Environment(Browser.self) private var browser

    var body: some View {
        Section {
            if browser.watches.isEmpty { Text("Open a page, then Site Controls → Watch for changes.").foregroundStyle(.secondary) }
            ForEach(browser.watches) { w in
                HStack {
                    Named(w.name, Watching.status(w))
                    Spacer()
                    if w.news != nil { Button("Show") { Watching.open(w.id, browser); browser.raise() } }
                    Menu {
                        WatchMenu(watch: w, browser: browser)
                        Button("Open Page") { Watching.open(w.id, browser); browser.raise() }
                        Button("Stop Watching") { Watching.stop(w.id, browser) }
                    } label: { Image(nsImage: Icon.sized("dots-three", 16)) }
                        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().accessibilityLabel("Watched page menu")
                    Toggle("On", isOn: Binding(get: { w.on }, set: { on in if let i = browser.watches.firstIndex(where: { $0.id == w.id }) { browser.watches[i].on = on } })).labelsHidden().toggleStyle(.switch).controlSize(.mini)
                }
            }
        } header: { Text("Watched Pages") } footer: {
            Text("Blue opens them out of sight, one at a time, signed in as you are, and compares the text on this Mac, without AI. On battery half as often; not while the Mac sleeps or saves power.").font(.caption).foregroundStyle(.secondary)
        }
    }
}
