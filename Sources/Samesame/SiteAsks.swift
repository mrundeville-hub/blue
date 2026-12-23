import CryptoKit
import SwiftUI
import WebKit

// What a site asks the user for besides camera and microphone: the screen, the place, a name and a password,
// a certificate nobody vouches for, and whether to leave a page with unsaved text. A tab on the agents' stage
// gets none of it: nobody would see the question.
extension Tab {
    // MARK: Screen and place

    /// Without this delegate WebKit refuses every call's "Share screen". The user then picks the very window or
    /// screen in macOS's own picker. Asked each time, never remembered.
    @objc(_webView:requestDisplayCapturePermissionForOrigin:initiatedByFrame:withSystemAudio:decisionHandler:)
    func shareScreen(_ webView: WKWebView, origin: WKSecurityOrigin, frame: WKFrameInfo, audio: Bool, decide: @escaping @MainActor (Int) -> Void) {
        let (no, screen, window) = (0, 1, 2) // WKDisplayCapturePermissionDecision
        if Stage.holds(webView) { return decide(no) }
        let alert = NSAlert()
        alert.messageText = L("\(origin.host) wants to share your screen")
        alert.informativeText = L("You choose what exactly in the next step.")
        for title in [L("Share a Window"), L("Share the Whole Screen"), L("Don't Allow")] { alert.addButton(withTitle: title) }
        Task {
            switch await alert.ask(in: webView.window) {
            case .alertFirstButtonReturn: decide(window)
            case .alertSecondButtonReturn: decide(screen)
            default: decide(no)
            }
        }
    }

    /// macOS 27's name for it, then the older one.
    @objc(webView:requestGeolocationPermissionForOrigin:initiatedByFrame:decisionHandler:)
    func webView(_ webView: WKWebView, requestGeolocationPermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo,
                 decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void) {
        if Stage.holds(webView) { return decisionHandler(.deny) }
        Task { decisionHandler(await SitePermissions.decide(host: origin.host, kind: "location", in: webView.window)) }
    }

    @objc(_webView:requestGeolocationPermissionForOrigin:initiatedByFrame:decisionHandler:)
    func place(_ webView: WKWebView, origin: WKSecurityOrigin, frame: WKFrameInfo, decide: @escaping @MainActor (WKPermissionDecision) -> Void) {
        self.webView(webView, requestGeolocationPermissionFor: origin, initiatedByFrame: frame, decisionHandler: decide)
    }

    // MARK: Name and password, certificates

    func webView(_ webView: WKWebView, respondTo challenge: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        // Only for the page itself: a picture from elsewhere asking for a password is a trick.
        await answer(challenge, asks: challenge.protectionSpace.isProxy() || challenge.protectionSpace.host == webView.url?.host())
    }

    func download(_ download: WKDownload, respondTo challenge: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        await answer(challenge, asks: true)
    }

    private func answer(_ challenge: URLAuthenticationChallenge, asks: Bool) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        let space = challenge.protectionSpace
        switch space.authenticationMethod {
        case NSURLAuthenticationMethodServerTrust:
            guard let trust = space.serverTrust, Certificates.isTrusted(trust, "\(space.host):\(space.port)") else { break }
            return (.useCredential, URLCredential(trust: trust))
        case NSURLAuthenticationMethodDefault, NSURLAuthenticationMethodHTTPBasic, NSURLAuthenticationMethodHTTPDigest, NSURLAuthenticationMethodNTLM:
            guard asks else { break }
            if agent {
                notes.append("\(space.host) asks for a name and a password. That is up to the user: ask them, and use show to give them this tab.")
                break
            }
            if let credential = await SiteLogin.ask(space, again: challenge.previousFailureCount > 0, isPrivate: isPrivate, in: isLoaded ? webView.window : nil) { return (.useCredential, credential) }
        default: break
        }
        return (.performDefaultHandling, nil)
    }

    // MARK: Unsaved text

    @objc(_webView:runBeforeUnloadConfirmPanelWithMessage:initiatedByFrame:completionHandler:)
    func confirmLeaving(_ webView: WKWebView, message: String, frame: WKFrameInfo, done: @escaping @MainActor (Bool) -> Void) {
        if agent { return done(true) }
        let alert = NSAlert()
        alert.messageText = L("Leave “\(displayTitle)”?")
        alert.informativeText = L("What you entered there may not be saved.")
        alert.addButton(withTitle: L("Leave"))
        alert.addButton(withTitle: L("Stay"))
        asking = true
        Task {
            let leaves = await alert.ask(in: webView.window) == .alertFirstButtonReturn
            asking = false
            done(leaves)
            guard let then = leaving else { return } // only another page in the same tab
            leaving = nil
            left = leaves // WebKit's own word follows late, or not at all: the user's is enough
            if !leaves, browser?.tabs.contains(where: { $0 === self }) == true { browser?.selectedID = id }
            then(leaves)
        }
    }

    /// Asks the page whether it may go. At once for a page that doesn't care, which is nearly every one.
    func leave(_ then: @escaping @MainActor (Bool) -> Void) {
        // WebKit's `_tryClose`: false = it asked the page, and webViewDidClose or the question above follows.
        guard !agent, isLoaded, webView.responds(to: Selector(("_tryClose"))), webView.value(forKey: "tryClose") as? Bool == false else { return then(true) }
        leaving?(false)
        left = false
        leaving = then
        leavings += 1
        let mine = leavings
        // A page that hangs, or whose answer gets lost, still closes.
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            guard mine == leavings, !asking, let then = leaving else { return }
            leaving = nil
            left = true
            then(true)
        }
    }
}

/// The browser's own window for sites that ask for a name and a password over HTTP: routers, NAS, staging sites.
@MainActor
enum SiteLogin {
    static func ask(_ space: URLProtectionSpace, again: Bool, isPrivate: Bool, in window: NSWindow?) async -> URLCredential? {
        let alert = NSAlert()
        alert.messageText = L("Sign in to \(space.host)")
        alert.informativeText = [again ? L("That name or password didn't work.") : nil,
                                 space.protocol == "http" ? L("The connection isn't encrypted: someone on the network could see the password.") : nil]
            .compactMap(\.self).joined(separator: "\n")
        let user = NSTextField(), password = NSSecureTextField()
        user.placeholderString = L("Name")
        password.placeholderString = L("Password")
        if !again, let saved = Passwords.logins(for: space.host).first(where: { $0.host == space.host }), await Passwords.allowsFill() {
            user.stringValue = saved.user
            password.stringValue = Passwords.password(saved) ?? ""
        }
        let fields = NSStackView(views: [user, password])
        fields.orientation = .vertical
        for f in [user, password] { f.widthAnchor.constraint(equalToConstant: 248).isActive = true }
        fields.frame = NSRect(x: 0, y: 0, width: 248, height: 56)
        user.nextKeyView = password
        alert.accessoryView = fields
        alert.addButton(withTitle: L("Sign In"))
        alert.addButton(withTitle: L("Cancel"))
        alert.showsSuppressionButton = !isPrivate
        alert.suppressionButton?.title = L("Remember the password")
        alert.window.initialFirstResponder = user
        guard await alert.ask(in: window) == .alertFirstButtonReturn else { return nil }
        if !isPrivate, alert.suppressionButton?.state == .on { Passwords.save(.init(host: space.host, user: user.stringValue), password.stringValue) }
        return URLCredential(user: user.stringValue, password: password.stringValue, persistence: .forSession)
    }
}

/// Self-made certificates the user agreed to (a NAS, a router): this very certificate at this very address, nothing wider.
@MainActor
enum Certificates {
    static let key = "trustedCertificates" // ["192.168.1.5:5001": SHA-256]
    static var all: [String: String] { UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:] }
    private static var untilQuit: [String: String] = [:]

    nonisolated static func fingerprint(_ trust: SecTrust) -> String? {
        (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first.map { SHA256.hash(data: SecCertificateCopyData($0) as Data).map { String(format: "%02x", $0) }.joined() }
    }

    static func isTrusted(_ trust: SecTrust, _ place: String) -> Bool {
        guard let agreed = untilQuit[place] ?? all[place] else { return false }
        return agreed == fingerprint(trust)
    }

    static func place(_ url: URL?) -> String { "\(url?.host() ?? ""):\(url?.port ?? 443)" }

    static func set(_ place: String, _ fingerprint: String?, isPrivate: Bool = false) {
        if isPrivate { untilQuit[place] = fingerprint; return }
        var d = all
        d[place] = fingerprint
        if fingerprint == nil { untilQuit[place] = nil }
        UserDefaults.standard.set(d, forKey: key)
    }

    static func ask(_ error: LoadError, isPrivate: Bool, in window: NSWindow?) async -> Bool {
        guard let mark = error.certificate, let host = error.url?.host() else { return false }
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = L("Trust the certificate of \(host)?")
        alert.informativeText = L("Nobody vouches for it. Go on only if this is your own device or a server you know: otherwise someone in between could read everything, passwords too. Blue will warn you again if the certificate changes.")
        alert.addButton(withTitle: L("Cancel"))
        alert.addButton(withTitle: L("Trust and Open"))
        guard await alert.ask(in: window) == .alertSecondButtonReturn else { return false }
        set(place(error.url), mark, isPrivate: isPrivate)
        return true
    }
}

/// Sites whose sign-in lasts "until the browser quits" keep it over a restart, as other browsers that reopen your tabs do.
/// WebKit forgets such cookies at quit, so they are put aside in a file of ours, readable by this user only,
/// like the file WebKit itself keeps the lasting ones in. Never those of private tabs.
@MainActor
enum KeptSignIns {
    static let key = "keepSignIns"
    static var file = Browser.dir.appending(path: "sign-ins.plist")
    /// Pages were opened since the last time.
    static var stale = false

    /// Before the first page loads. `gone`: profiles that are no more; opening their stores would keep those from being removed.
    static func restore(_ gone: (Profile.ID) -> Bool = { _ in false }) {
        guard Prefs.on(key), let kept = read() else { return }
        for (profile, cookies) in kept where UUID(uuidString: profile).map(gone) != true {
            Web.store(profile: UUID(uuidString: profile), isPrivate: false).httpCookieStore.setCookies(cookies.compactMap(unpack)) {} // WebKit crashes without a handler
        }
    }

    static func keep(_ gone: (Profile.ID) -> Bool = { _ in false }) async {
        stale = false
        guard Prefs.on(key) else { return forget() }
        if FileManager.default.fileExists(atPath: file.path), (try? Data(contentsOf: file)) == nil { return } // not written over unread
        var kept = read() ?? [:] // a profile nobody opened this time keeps what it had
        for (profile, store) in Web.lasting {
            kept[profile?.uuidString ?? ""] = await store.httpCookieStore.allCookies().filter(\.isSessionOnly).compactMap(pack)
        }
        kept = kept.filter { k in UUID(uuidString: k.key).map { gone($0) || Web.gone.contains($0) } != true }
        guard let data = try? PropertyListSerialization.data(fromPropertyList: kept, format: .binary, options: 0) else { return }
        try? data.write(to: file, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    static func forget() { try? FileManager.default.removeItem(at: file) }

    private static func read() -> [String: [[String: Any]]]? {
        ((try? Data(contentsOf: file)).flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) } as? [String: Any])?
            .compactMapValues { ($0 as? [Any])?.compactMap { $0 as? [String: Any] } }
    }

    static func pack(_ cookie: HTTPCookie) -> [String: Any]? {
        cookie.properties.map { p in Dictionary(uniqueKeysWithValues: p.map { ($0.key.rawValue, ($0.value as? URL)?.absoluteString ?? $0.value) }) }
    }

    static func unpack(_ kept: [String: Any]) -> HTTPCookie? {
        HTTPCookie(properties: Dictionary(uniqueKeysWithValues: kept.map { (HTTPCookiePropertyKey($0.key), $0.value) }))
    }
}
