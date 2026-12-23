import AppKit
import WebKit

// What a site may do by itself, and what only after the user's click: sound and other apps. (Pop-ups are WebKit's own
// switch, in `Web.configuration`.) Agents' clicks are real events too, but none of this counts them as the user's.

extension Tab {
    /// Every navigation, frames included, before it starts.
    func limit(_ p: WKWebpagePreferences, _ action: WKNavigationAction) {
        let main = action.targetFrame?.isMainFrame != false, target = main ? action.request.url : url
        Self.guarded(p, main ? target : nil, plain: isPlain(target))
        Self.setSound(Self.isPlayer(target) || touched != nil && target?.host().map(registrable) == touched, p)
        if action.targetFrame?.isMainFrame == true { coming = p }
    }

    /// `page`: nil for a frame.
    static func guarded(_ p: WKWebpagePreferences, _ page: URL?, plain: Bool) {
        if #available(macOS 27, *) {
            p.globalPrivacyControlEnabled = !plain
            // WebKit goes back to http by itself where there is no https; at home nobody has it, so there it isn't even tried.
            if triesHTTPS(page) { p.preferredHTTPSNavigationPolicy = .automaticFallbackToHTTP }
        }
    }

    static func triesHTTPS(_ url: URL?) -> Bool {
        guard let host = url?.host(), !Agent.isLocal(host) else { return false }
        return host.contains { !$0.isNumber && $0 != "." } // a bare number seldom has a certificate
    }

    // MARK: Sound

    /// Opening a page there is asking for its video. Everywhere else sound waits until the user has clicked or typed on the site.
    private static let players = ["youtube.com", "youtu.be", "youtube-nocookie.com", "vimeo.com", "twitch.tv", "kick.com", "dailymotion.com", "netflix.com", "disneyplus.com", "primevideo.com", "hulu.com",
                                  "max.com", "hbomax.com", "tv.apple.com", "rutube.ru", "vkvideo.ru", "kinopoisk.ru", "ivi.ru", "okko.tv", "bilibili.com", "odysee.com"]

    private static func isPlayer(_ url: URL?) -> Bool {
        guard let host = url?.host()?.lowercased() else { return false }
        return players.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    /// WebKit's autoplay policy of one page (SPI, so checked first). Silent video plays either way.
    private static func setSound(_ allowed: Bool, _ p: WKWebpagePreferences) {
        let set = NSSelectorFromString("_setAutoplayPolicy:")
        guard p.responds(to: set) else { return }
        typealias Setter = @convention(c) (NSObject, Selector, Int) -> Void
        unsafeBitCast(p.method(for: set), to: Setter.self)(p, set, allowed ? 1 : onlySilent)
    }
    private static let onlySilent = 2 // _WKWebsiteAutoplayPolicyAllowWithoutSound

    /// A click or a key in the page, before the page hears of it.
    func used() {
        guard !Input.sending else { clicked = nil; return }
        loads.receipt = nil // from here on it is the user's doing
        clicked = .now
        touched = webView.url?.host().map(registrable)
        let update = NSSelectorFromString("_updateWebpagePreferences:")
        guard let preferences, webView.responds(to: update), preferences.responds(to: NSSelectorFromString("_autoplayPolicy")),
              preferences.value(forKey: "_autoplayPolicy") as? Int == Self.onlySilent else { return }
        Self.setSound(true, preferences)
        webView.perform(update, with: preferences)
    }

    // MARK: Links to other apps

    /// mailto:, tel:, zoommtg:… One question for one click, also when the page it opened is what goes there (a meeting's page
    /// does), but never for a page or a frame by itself, and never for an agent.
    func leaveForApp(_ link: URL, _ action: WKNavigationAction) {
        guard !agent, !Stage.holds(webView) else {
            notes.append("The page wanted to open another app (\(link.scheme ?? "") link). That is up to the user.")
            return
        }
        let source = action.value(forKey: "sourceFrame") as? WKFrameInfo // nil for what Blue loads itself, whatever the header says
        let framed = source?.isMainFrame == false || action.targetFrame?.isMainFrame == false
        let pressed = action.responds(to: NSSelectorFromString("_isUserInitiated")) && action.value(forKey: "_isUserInitiated") as? Bool == true
        guard let at = clicked, at.timeIntervalSinceNow > -30, pressed || !framed else { return }
        clicked = nil
        let host = (framed ? source?.securityOrigin.host : webView.url?.host()) ?? ""
        Task {
            await AppLinks.open(link, from: host, isPrivate: isPrivate, in: webView.window, browser)
            if let there = webView.url, commits > 0 { url = there }
            closeIfEmpty()
        }
    }

    /// A tab made for a link that turned out to be an app's, or a file, has nothing to show.
    func closeIfEmpty() {
        guard commits == 0, !agent, kind == .today, let browser, browser.tabs.contains(where: { $0 === self }) else { return }
        url = nil // nothing to reopen either
        browser.shut(self)
    }
}

@MainActor
enum AppLinks {
    /// Remembered as "host|open:scheme", with the site's other permissions.
    static let kind = "open:"
    /// They run things, or reach into this Mac or its network: with some, following the link is all it takes.
    private static let refused: Set = ["file", "javascript", "samesame", "blue", "ssh", "telnet", "x-man-page", "applescript", "shortcuts", "smb", "afp", "nfs", "cifs", "ftp", "sftp", "vnc", "help",
                                       "itms-services", "x-apple.systempreferences", "terminal", "iterm2", "warp"]
    private static let refusedApps: Set = ["com.apple.Terminal", "com.apple.finder", "com.apple.ScriptEditor2", "com.apple.Automator", "com.apple.shortcuts", "com.apple.systempreferences"]

    /// Tests answer here instead of macOS.
    static var app: (URL) -> URL? = { NSWorkspace.shared.urlForApplication(toOpen: $0) }
    static var launch: (URL) -> Void = { NSWorkspace.shared.open($0) }

    /// nil for what WebKit or an extension opens.
    static func link(_ url: URL?) -> URL? {
        guard let url, let scheme = url.scheme?.lowercased(), !WKWebView.handlesURLScheme(scheme), !scheme.hasSuffix("-extension") else { return nil }
        return url
    }

    static func open(_ link: URL, from host: String, isPrivate: Bool, in window: NSWindow?, _ browser: Browser?) async {
        let scheme = link.scheme?.lowercased() ?? "", key = "\(host)|\(kind)\(scheme)"
        guard let app = app(link) else { browser?.show(L("No app on this Mac opens “\(scheme)” links")); return }
        let id = Bundle(url: app)?.bundleIdentifier ?? ""
        guard !refused.contains(scheme), !refusedApps.contains(id), id != Bundle.main.bundleIdentifier else { browser?.show(L("Blue doesn't open “\(scheme)” links")); return }
        if let saved = SitePermissions.all[key] { if saved { launch(link) }; return }
        let name = FileManager.default.displayName(atPath: app.path).replacing(/\.app$/, with: "")
        let alert = NSAlert()
        alert.messageText = host.isEmpty ? L("Open this link in \(name)?") : L("\(host) wants to open \(name)")
        alert.informativeText = String(link.absoluteString.prefix(200))
        alert.addButton(withTitle: L("Open \(name)"))
        alert.addButton(withTitle: L("Cancel"))
        alert.showsSuppressionButton = !host.isEmpty && !isPrivate
        alert.suppressionButton?.title = L("Always open “\(scheme)” links of this site")
        guard await alert.ask(in: window) == .alertFirstButtonReturn else { return }
        if alert.suppressionButton?.state == .on { SitePermissions.set(key, true) }
        launch(link)
    }
}
