import CryptoKit
import SwiftUI
import WebKit

/// What every page gets: ad-block rules, Boosts and the media watcher. Each tab has a content controller of its own, so that
/// one can be cut off from the network (`Tab.goOffline`); a change here goes to all of them.
@MainActor
enum Web {
    private static let controllers = NSHashTable<WKUserContentController>.weakObjects()
    private static var scripts: [WKUserScript] = [], rules: [WKContentRuleList] = []
    /// For pages Blue leaves alone (Plain.swift), and the tabs that are on one.
    private static var bare: [WKUserScript] = []
    private static let alone = NSHashTable<WKUserContentController>.weakObjects()

    private static func controller() -> WKUserContentController {
        let c = WKUserContentController()
        c.add(MediaHandler(), contentWorld: .defaultClient, name: "media")
        c.add(IconHandler(), contentWorld: .defaultClient, name: "ssIcon")
        c.add(TypedHandler(), contentWorld: .defaultClient, name: "typed")
        c.addScriptMessageHandler(PasswordHandler(), contentWorld: .defaultClient, name: "ssPassword")
        c.addScriptMessageHandler(SnippetHandler(), contentWorld: .defaultClient, name: "ssSnippet")
        c.addScriptMessageHandler(AutofillHandler(), contentWorld: .defaultClient, name: "ssAutofill")
        c.add(HideHandler(), contentWorld: .defaultClient, name: "ssHide")
        c.add(CaptureHandler(), contentWorld: .defaultClient, name: "ssCapture")
        c.add(ReaderClosed(), contentWorld: .defaultClient, name: "ssReaderClosed")
        Notify.register(on: c)
        scripts.forEach(c.addUserScript)
        rules.forEach(c.add)
        controllers.add(c)
        return c
    }

    static func use(_ new: [WKUserScript]) {
        scripts = new
        controllers.allObjects.forEach(fill)
    }

    private static func fill(_ c: WKUserContentController) {
        c.removeAllUserScripts()
        (alone.contains(c) ? bare : scripts).forEach(c.addUserScript)
    }

    /// Before each page. ponytail: a pop-up shares its opener's scripts, so what the opener loads into frames later goes by the pop-up's site.
    static func leave(_ view: WKWebView, alone on: Bool) {
        let c = view.configuration.userContentController, p = view.configuration.preferences
        guard on != alone.contains(c) else { return }
        if on { alone.add(c) } else { alone.remove(c) }
        fill(c)
        p.minimumFontSize = on ? 0 : Prefs.minimumFontSize
        setFonts(p, own: !on)
    }

    static func use(_ new: [WKContentRuleList]) {
        for c in controllers.allObjects { rules.forEach(c.remove); new.forEach(c.add) }
        rules = new
    }

    static func configuration(profile: Profile.ID? = nil, isPrivate: Bool = false) -> WKWebViewConfiguration {
        let c = WKWebViewConfiguration()
        c.websiteDataStore = store(profile: profile, isPrivate: isPrivate)
        // Without the Safari token some sites (Google etc.) serve degraded pages.
        c.applicationNameForUserAgent = "Version/26.0 Safari/605.1.15"
        c.preferences.isElementFullscreenEnabled = true
        c.preferences.javaScriptCanOpenWindowsAutomatically = false // only in answer to a click
        c.preferences.minimumFontSize = Prefs.minimumFontSize
        c.preferences.isFraudulentWebsiteWarningEnabled = Prefs.on(Prefs.fraudWarning)
        setFonts(c.preferences)
        // Picture in Picture is public only on iOS; on macOS it's WebKit SPI. Set through KVC only when the
        // setter exists, so a WebKit without it just keeps PiP off instead of crashing.
        for target: NSObject in [c.preferences, c] {
            for sel in ["_setAllowsPictureInPictureMediaPlayback:", "setAllowsPictureInPictureMediaPlayback:"]
            where target.responds(to: NSSelectorFromString(sel)) {
                target.setValue(true, forKey: "allowsPictureInPictureMediaPlayback")
                break
            }
        }
        // Inspect Element in the page's menu.
        if c.preferences.responds(to: NSSelectorFromString("_setDeveloperExtrasEnabled:")) { c.preferences.setValue(true, forKey: "developerExtrasEnabled") }
        if Prefs.fullRefreshRate { Self.uncapFrames(c.preferences) }
        c.userContentController = controller()
        c.webExtensionController = Extensions.shared.controller
        return c
    }

    /// WebKit holds pages near 60 fps even on a 120 Hz screen; its own feature flag (SPI, so checked first) lifts that.
    private static let frameCap: NSObject? = {
        let list = NSSelectorFromString("_features")
        guard WKPreferences.responds(to: list), let all = WKPreferences.perform(list)?.takeUnretainedValue() as? [NSObject] else { return nil }
        return all.first { $0.responds(to: NSSelectorFromString("key")) && $0.value(forKey: "key") as? String == "PreferPageRenderingUpdatesNear60FPSEnabled" }
    }()

    static func uncapFrames(_ p: WKPreferences, _ on: Bool = true) {
        let set = NSSelectorFromString("_setEnabled:forFeature:")
        guard let frameCap, p.responds(to: set) else { return }
        typealias Setter = @convention(c) (NSObject, Selector, Bool, NSObject) -> Void
        unsafeBitCast(p.method(for: set), to: Setter.self)(p, set, !on, frameCap)
    }

    /// Fonts for pages that don't bring their own (SPI, so checked first); "" = WebKit's.
    static func setFonts(_ p: WKPreferences) { setFonts(p, own: true) }
    private static func setFonts(_ p: WKPreferences, own: Bool) {
        for (key, setter, usual) in [(Prefs.standardFont, "_setStandardFontFamily:", "Times"), (Prefs.fixedFont, "_setFixedPitchFontFamily:", "Courier")] {
            let name = own ? UserDefaults.standard.string(forKey: key) ?? "" : "", set = NSSelectorFromString(setter)
            if p.responds(to: set) { p.perform(set, with: name.isEmpty ? usual : name) }
        }
    }

    private static var stores: [Profile.ID: WKWebsiteDataStore] = [:]
    private static var privateStore: WKWebsiteDataStore?

    /// Each profile gets its own persistent cookie/storage jar; private tabs share one in-memory jar.
    static func store(profile: Profile.ID?, isPrivate: Bool) -> WKWebsiteDataStore {
        if isPrivate {
            if privateStore == nil { privateStore = .nonPersistent() }
            return privateStore!
        }
        guard let profile else { return .default() }
        if let s = stores[profile] { return s }
        let s = WKWebsiteDataStore(forIdentifier: profile)
        stores[profile] = s
        return s
    }

    /// The stores in use whose data outlives a quit.
    static var lasting: [(Profile.ID?, WKWebsiteDataStore)] { [(nil, .default())] + stores.map { ($0.key, $0.value) } }

    static func resetPrivate() { privateStore = nil; SiteControls.mutedInPrivate = [:] }

    /// Profiles deleted since the start.
    private(set) static var gone: Set<Profile.ID> = []

    static func removeProfileData(_ id: Profile.ID) async {
        gone.insert(id)
        stores[id] = nil
        // WebKit refuses for some seconds after the last page closed. What is still there at quit goes at the next start.
        for _ in 0..<15 {
            if (try? await WKWebsiteDataStore.remove(forIdentifier: id)) != nil { return }
            try? await Task.sleep(for: .seconds(1))
        }
    }

    private static var boosts: [String: Boost] = [:]

    /// Re-applies the scripts with the current settings (e.g. after a site permission changes).
    static func reinstall() { install(boosts: boosts) }

    /// Rebuilds user scripts: media watcher, JSON viewer, notifications, enabled Boosts.
    static func install(boosts: [String: Boost]) {
        self.boosts = boosts
        bare = Passkeys.allowed ? [] : [Passkeys.hide]
        bare += Notify.scripts
        bare.append(Passwords.script)
        bare.append(WKUserScript(source: mediaJS, injectionTime: .atDocumentStart,
                                              forMainFrameOnly: false, in: .defaultClient))
        bare.append(TypedHandler.script)
        bare.append(IconHandler.script)
        var all = bare
        if Snippets.active { all.append(Snippets.script) }
        if Autofill.active { all.append(Autofill.script) }
        if YouTubeAds.active { all.append(YouTubeAds.script) }
        if let banners = CookieBanners.script { all.append(banners) }
        if let light = PageWeight.script { all.append(light) }
        all.append(WKUserScript(source: Track.hookJS, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        if Prefs.showsJSONTree { all.append(JSONViewer.script) }
        for (host, boost) in boosts {
            // The site and its subdomains. No other page may learn that the user has a Boost there, let alone read it.
            all += Boost.scripts(host: host, boost).compactMap { WKUserScript.only($0.0, at: $0.1, mainFrame: true, on: [host, "*." + host]) }
        }
        use(all)
    }

    static let mediaJS = """
    (() => {
      const id = window === top ? 'top' : crypto.getRandomValues(new Uint32Array(2)).join('-');
      // [audible playback, any media started (so a paused video still counts), any playback]
      const report = () => {
        const all = [...document.querySelectorAll('video,audio')], loud = m => !m.muted && m.volume > 0;
        const ms = window === top ? all : all.filter(m => loud(m) || window.__ssLoud); // silent clips in ads don't make a tab one with media
        if (all.some(m => !m.paused && loud(m))) window.__ssLoud = true;
        send([ms.some(m => !m.paused && !m.ended && loud(m)), ms.some(m => (!m.paused || m.currentTime > 0) && !m.ended), ms.some(m => !m.paused && !m.ended)]);
      };
      const send = s => window.webkit.messageHandlers.media.postMessage([id, ...s]);
      if (window !== top) addEventListener('pagehide', () => { if (window.__ssLoud) send([false, false, false]); });
      for (const t of ['play', 'playing', 'pause', 'ended', 'volumechange', 'emptied']) document.addEventListener(t, report, true);
    })();
    """
}

extension WKUserScript {
    /// A script of the page's world for some hosts only, or for all but some. WebKit itself leaves it out elsewhere, so other pages have nothing
    /// to find in their frames and popups, as they would with a check inside the script. SPI, so checked first; nil without it.
    static func only(_ source: String, at time: WKUserScriptInjectionTime, mainFrame: Bool = false, on hosts: [String] = [], except others: [String] = []) -> WKUserScript? {
        let make = NSSelectorFromString("_initWithSource:injectionTime:forMainFrameOnly:includeMatchPatternStrings:excludeMatchPatternStrings:associatedURL:contentWorld:")
        guard instancesRespond(to: make), let f = class_getMethodImplementation(WKUserScript.self, make), let raw = class_createInstance(WKUserScript.self, 0) else { return nil }
        typealias Make = @convention(c) (Unmanaged<AnyObject>, Selector, NSString, Int, Bool, NSArray, NSArray, NSURL?, WKContentWorld) -> Unmanaged<AnyObject>
        let pattern = { (host: String) in "*://\(host)/*" }
        return unsafeBitCast(f, to: Make.self)(.passRetained(raw as AnyObject), make, source as NSString, time.rawValue, mainFrame, hosts.map(pattern) as NSArray, others.map(pattern) as NSArray,
                                               NSURL(string: "about:blank"), .page).takeRetainedValue() as? WKUserScript
    }
}

final class MediaHandler: NSObject, WKScriptMessageHandler {
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let said = message.body as? [Any], said.count == 4, let id = said[0] as? String, let state = Array(said[1...]) as? [Bool], let webView = message.webView,
              let tab = Agent.browser?.tabs.first(where: { $0.owns(webView) }) else { return }
        tab.heard(id, FrameMedia(info: message.frameInfo, audible: state[0], started: state[1], playing: state[2]))
    }
}

// MARK: Boosts — per-site CSS and JS

struct Boost: Codable, Equatable {
    var css = ""
    var js = ""
    var enabled = true
    /// Ready-made ones the user tried on this site: id → on. Optional so older boosts.json still decodes.
    var ideas: [String: Bool]?

    var isEmpty: Bool { css.isEmpty && js.isEmpty }
    /// What actually applies: the user's own CSS when enabled, plus the ready-made ones that are on.
    var activeCSS: String {
        ((enabled ? [css] : []) + BoostIdea.all.filter { ideas?[$0.id] == true }.map(\.css)).filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// User scripts for one site: CSS at document start, JS once the DOM is ready. Matches subdomains too.
    static func scripts(host: String, _ boost: Boost) -> [(String, WKUserScriptInjectionTime)] {
        let h = json(host)
        let match = "(location.hostname === \(h) || location.hostname.endsWith('.' + \(h)))"
        var out: [(String, WKUserScriptInjectionTime)] = []
        if !boost.activeCSS.isEmpty {
            out.append(("if \(match) { const s = document.createElement('style'); s.textContent = \(json(boost.activeCSS)); document.documentElement.appendChild(s); }", .atDocumentStart))
        }
        if boost.enabled, !boost.js.isEmpty {
            out.append(("if \(match) { try { (() => {\n\(boost.js)\n})(); } catch (e) { console.error('Boost', e); } }", .atDocumentEnd))
        }
        return out
    }

    static func json(_ s: String) -> String { String(decoding: try! JSONEncoder().encode(s), as: UTF8.self) }
}

/// Ready-made Boosts that Site Controls offers with "Try". CSS only, ours, checked against the live site.
struct BoostIdea: Identifiable {
    let id, name, host, css: String

    static func `for`(_ host: String) -> [BoostIdea] { all.filter { host == $0.host || host.hasSuffix("." + $0.host) } }

    static let all = [
        BoostIdea(id: "yt-grid", name: L("Denser video grid"), host: "youtube.com",
                  css: "ytd-rich-grid-renderer { --ytd-rich-grid-items-per-row: 6 !important; }"),
        BoostIdea(id: "yt-wide", name: L("Wide YouTube player"), host: "youtube.com", css: """
            ytd-watch-flexy:not([fullscreen]) #secondary { display: none !important; }
            ytd-watch-flexy:not([fullscreen]) { --ytd-watch-flexy-sidebar-width: 0px !important; --ytd-watch-flexy-max-player-width: 100% !important; }
            ytd-watch-flexy:not([fullscreen]) #primary { max-width: none !important; }
            """),
        BoostIdea(id: "yt-shorts", name: L("YouTube without Shorts"), host: "youtube.com", css: """
            ytd-reel-shelf-renderer, grid-shelf-view-model:has(a[href^='/shorts']), ytd-rich-shelf-renderer[is-shorts],
            ytd-rich-section-renderer:has([is-shorts]), ytd-guide-entry-renderer:has(a[title='Shorts']),
            ytd-mini-guide-entry-renderer[aria-label='Shorts'], ytd-video-renderer:has(a[href^='/shorts']),
            yt-tab-shape[tab-title='Shorts'] { display: none !important; }
            """),
    ]
}

// MARK: Ad & tracker blocking (WebKit content rules)

/// Blocks ads and trackers with the lists AdGuard and uBlock users know, compiled into WebKit's own content rules.
@MainActor
enum AdBlock {
    /// Fetched on this Mac and refreshed every few days, not shipped with the app (their licenses are their own).
    static let lists = [
        ("easylist", "https://easylist.to/easylist/easylist.txt", "EasyList", L("Ads on most sites")),
        ("ads-ru", "https://filters.adtidy.org/extension/safari/filters/1_optimized.txt", L("Russian sites"), L("AdGuard Russian, with RU AdList")),
        ("privacy", "https://easylist.to/easylist/easyprivacy.txt", "EasyPrivacy", L("Trackers and analytics")),
        ("ublock", uBlock + "filters.min.txt", "uBlock filters", L("Ads EasyList misses, walls against ad blockers")),
        ("badware", uBlock + "badware.min.txt", L("Malware and scams"), L("Dangerous and fraudulent sites")),
        ("ublock-privacy", uBlock + "privacy.min.txt", "uBlock privacy", L("More trackers")),
        ("unbreak", uBlock + "unbreak.min.txt", L("Site fixes"), L("For sites that blocking breaks")),
        ("quick", uBlock + "quick-fixes.min.txt", L("Quick fixes"), L("The newest from uBlock")),
        ("lowe", "https://pgl.yoyo.org/adservers/serverlist.php?hostformat=adblockplus&showintro=1&mimetype=plaintext", L("Peter Lowe's list"), L("Ad and tracker servers")),
    ]
    private static let uBlock = "https://ublockorigin.github.io/uAssets/filters/"
    static let countsKey = "adblockCounts", updatedKey = "adblockUpdated"

    /// (file name, address) of the lists that are on: ours, then the user's.
    private static var chosen: [(String, String)] {
        let off = UserDefaults.standard.stringArray(forKey: Prefs.filtersOff) ?? []
        return lists.filter { !off.contains($0.0) }.map { ($0.0, $0.1) }
            + (UserDefaults.standard.stringArray(forKey: Prefs.filtersAdded) ?? []).map { (own($0), $0) }
    }

    /// The name of a list the user added.
    static func own(_ address: String) -> String { "own-" + short(address) }
    /// What it calls itself.
    static func title(_ address: String) -> String {
        let head = (try? FileHandle(forReadingFrom: folder.appending(path: own(address) + ".txt")).read(upToCount: 2000)).map { String(decoding: $0, as: UTF8.self) } ?? ""
        return head.firstMatch(of: /(?m)^! ?Title: *(.+)$/).map { String($0.1).trimmingCharacters(in: .whitespacesAndNewlines) } ?? URL(string: address)?.host() ?? address
    }

    private static func short(_ s: String) -> String { SHA256.hash(data: Data(s.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined() }
    private static let folder = URL.applicationSupportDirectory.appending(path: "Samesame/filters")
    private static let idKey = "adblockCompiled"
    /// Bump when the conversion changes, so the lists are compiled again.
    nonisolated private static let version = 2
    private(set) static var updating: Task<Void, Never>?

    static func apply(_ enabled: Bool) async {
        guard enabled else { Web.use([WKContentRuleList]()); return }
        // The list compiled last time works at once; WebKit maps it from disk, nothing is parsed.
        if let id = UserDefaults.standard.string(forKey: idKey), let made = await compiled(id) {
            Web.use(made)
        } else {
            await compileBasic() // until the lists arrive, or when offline on day one
        }
        update()
    }

    private static var next = Date.now + 6 * 3600
    static func isDue(_ now: Date = .now) -> Bool { now > next && UserDefaults.standard.object(forKey: "adblock") as? Bool ?? true }

    /// From the app's minute timer: Blue may stay open for weeks. Only lists that got old are fetched.
    static func regularly() {
        guard isDue() else { return }
        next = .now + 6 * 3600
        update()
    }

    /// Fetches lists older than four days, and compiles if anything changed.
    @discardableResult static func update(force: Bool = false) -> Task<Void, Never> {
        let before = updating
        let task = Task {
            await before?.value
            let chosen = chosen
            guard !chosen.isEmpty else {
                Web.use([WKContentRuleList]())
                for k in [idKey, countsKey] { UserDefaults.standard.removeObject(forKey: k) }
                return
            }
            var files: [URL] = []
            for (name, address) in chosen {
                let file = folder.appending(path: name + ".txt")
                let age = (try? FileManager.default.attributesOfItem(atPath: file.path)[.modificationDate] as? Date).map { Date.now.timeIntervalSince($0) } ?? .infinity
                if force || age > 4 * 86400, let (data, r) = try? await URLSession.shared.data(from: URL(string: address)!), (r as? HTTPURLResponse)?.statusCode == 200,
                   data.count > (name.hasPrefix("own-") ? 0 : 10_000), data.first != UInt8(ascii: "<") { // not an error page
                    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    try? data.write(to: file, options: .atomic)
                    UserDefaults.standard.set(Date.now, forKey: updatedKey)
                }
                if FileManager.default.fileExists(atPath: file.path) { files.append(file) }
            }
            guard !files.isEmpty else { return }
            let made = files
            let id = await Task.detached(priority: .utility) {
                var all = SHA256()
                for f in made { all.update(data: (try? Data(contentsOf: f, options: .mappedIfSafe)) ?? Data()) }
                return "adblock-\(version)-" + all.finalize().prefix(8).map { String(format: "%02x", $0) }.joined()
            }.value
            guard id != UserDefaults.standard.string(forKey: idKey) || UserDefaults.standard.object(forKey: countsKey) == nil else { return }
            await compileApart(files, id: id)
        }
        updating = task
        return task
    }

    /// Compiling takes hundreds of megabytes that the app would keep until it quits, so another process does it:
    /// `blue filters ID FILE…`, of the same bundle and so with the same store.
    private static func compileApart(_ files: [URL], id: String) async {
        let p = Process(), out = Pipe()
        p.executableURL = Bundle.main.executableURL
        p.arguments = ["filters", id] + files.map(\.path)
        p.standardOutput = out
        p.qualityOfService = .utility
        let ended = await withCheckedContinuation { c in
            p.terminationHandler = { c.resume(returning: $0.terminationStatus == 0) }
            do { try p.run() } catch { p.terminationHandler = nil; c.resume(returning: false) }
        }
        guard ended, let counts = try? JSONDecoder().decode([Int].self, from: out.fileHandleForReading.readDataToEndOfFile()), counts.count == files.count,
              let store = WKContentRuleListStore.default(), let made = await compiled(id) else { return } // keep what works
        if UserDefaults.standard.object(forKey: "adblock") as? Bool ?? true { Web.use(made) }
        UserDefaults.standard.set(id, forKey: idKey)
        UserDefaults.standard.set(Dictionary(zip(files.map { $0.deletingPathExtension().lastPathComponent }, counts)) { a, _ in a }, forKey: countsKey)
        for old in await store.availableIdentifiers() ?? [] where old.hasPrefix("adblock-") && !old.hasPrefix(id) { try? await store.removeContentRuleList(forIdentifier: old) }
    }

    /// The other process: prints how many filters each list has.
    static func command(_ args: [String]) -> Never {
        Task {
            let texts = args.dropFirst().map { (try? String(contentsOfFile: $0, encoding: .utf8)) ?? "" }
            do {
                let sets = Filters.sets(texts)
                for (part, rules) in zip(parts, [sets.hide, sets.block]) where !rules.isEmpty {
                    _ = try await WKContentRuleListStore.default().compileContentRuleList(forIdentifier: (args.first ?? "") + part, encodedContentRuleList: Filters.json(rules))
                }
                print(texts.map { Filters.active($0).count })
                exit(0)
            } catch { FileHandle.standardError.write(Data("\(error)\n".utf8)); exit(1) }
        }
        RunLoop.main.run()
        exit(1)
    }

    /// The few built in, small enough to do here.
    private static func compileBasic() async {
        if let list = try? await WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "adblock-basic", encodedContentRuleList: Filters.json(Filters.rules([basic]))) { Web.use([list]) }
    }

    private static let parts = ["-hide", "-block"]
    private static func compiled(_ id: String) async -> [WKContentRuleList]? {
        var made: [WKContentRuleList] = []
        for p in parts { if let l = try? await WKContentRuleListStore.default().contentRuleList(forIdentifier: id + p) { made.append(l) } }
        return made.isEmpty ? nil : made
    }

    /// Off for a site (Site Controls): a switch on the navigation itself, so nothing is recompiled.
    static func allow(_ on: Bool, _ preferences: WKWebpagePreferences) {
        // All but the one that cuts a page off (`Tab.goOffline`): that holds everywhere.
        let set = NSSelectorFromString("_setContentRuleListsEnabled:exceptions:")
        guard !on, preferences.responds(to: set) else { return }
        typealias Setter = @convention(c) (NSObject, Selector, Bool, NSSet) -> Void
        unsafeBitCast(preferences.method(for: set), to: Setter.self)(preferences, set, false, [Agent.cutOffName])
    }

    nonisolated static let basic = """
        ||doubleclick.net^
        ||googlesyndication.com^
        ||googleadservices.com^
        ||google-analytics.com^
        ||amazon-adsystem.com^
        ||adnxs.com^
        ||criteo.com^
        ||taboola.com^
        ||outbrain.com^
        ||mc.yandex.ru^
        ||an.yandex.ru^
        ||adfox.ru^
        ||mgid.com^
        ##.adsbygoogle
        ##[id^="div-gpt-ad"]
        """
}

// MARK: Theme

extension Color {
    init?(hex: String) {
        guard hex.count == 6, let v = Int(hex, radix: 16) else { return nil }
        self.init(red: Double(v >> 16 & 0xFF) / 255, green: Double(v >> 8 & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }

    var hex: String {
        guard let c = NSColor(self).usingColorSpace(.sRGB) else { return "" }
        return String(format: "%02X%02X%02X", Int((c.redComponent * 255).rounded()), Int((c.greenComponent * 255).rounded()), Int((c.blueComponent * 255).rounded()))
    }
}

// MARK: Favicons — memory + disk cache, so icons show instantly and aren't re-fetched every launch

@Observable @MainActor
final class Favicons {
    static let shared = Favicons()
    /// A site's icon. Drawn in one dark or light color without a background it would be lost on a surface like itself.
    struct SiteIcon { let image: NSImage, tone: Tone?, pixels: Int }
    enum Tone { case dark, light }
    private var icons: [String: SiteIcon] = [:]
    @ObservationIgnored private var learned: Set<String> = []
    @ObservationIgnored private var requested: Set<String> = [] // includes failures: no retry storms
    nonisolated private static let dir = URL.cachesDirectory.appending(path: "Samesame/favicons")

    /// The icon for a page's site, or nil while it loads (the view re-renders when it arrives).
    func icon(for url: URL?, ephemeral: Bool = false) -> SiteIcon? {
        guard let host = url?.host() else { return nil }
        if let icon = icons[host] { return icon }
        if requested.insert(host).inserted {
            Task.detached(priority: .utility) {
                let kept = Self.kept(host)
                if let kept { await self.keep(kept.data, host) }
                guard kept?.enough != true, let data = await Self.fetch(host, ephemeral: ephemeral) else { return }
                await self.keep(data, host)
            }
        }
        return nil
    }

    private func keep(_ data: Data, _ host: String) {
        guard let image = NSImage(data: data), let (tone, pixels) = Self.look(at: data), pixels > icons[host]?.pixels ?? 0 else { return }
        icons[host] = SiteIcon(image: image, tone: tone, pixels: pixels)
    }

    /// No icon yet, or one too small for a sharp picture on a Retina screen: the open page may name a better one.
    func wantsBetter(_ host: String) -> Bool { icons[host].map { $0.pixels < Self.sharp } ?? true }
    nonisolated static let sharp = 32

    /// nil: not a picture, or one with nothing on it (some sites answer so for /favicon.ico).
    nonisolated static func look(at data: Data) -> (Tone?, Int)? {
        let n = 32
        guard let image = NSImage(data: data), let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                                         colorSpaceName: .deviceRGB, bytesPerRow: n * 4, bitsPerPixel: 32), let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        image.draw(in: NSRect(x: 0, y: 0, width: n, height: n))
        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
        guard let p = rep.bitmapData else { return nil }
        var (seen, dark, light) = (0.0, 0.0, 0.0)
        for i in 0..<n * n {
            let a = Double(p[i * 4 + 3]) / 255
            guard a > 0.05 else { continue }
            let rgb = (0..<3).map { Double(p[i * 4 + $0]) / 255 / a } // premultiplied
            seen += a
            // By the brightest and the darkest of the three: red and navy are colors, and stay.
            if rgb.max()! < 0.4 { dark += a } else if rgb.min()! > 0.85 { light += a }
        }
        guard seen > Double(n * n) * 0.01 else { return nil }
        let pixels = image.representations.map { $0 is NSBitmapImageRep ? $0.pixelsWide : 512 }.max() ?? 0 // a drawing (SVG) is sharp at any size
        // A picture with its own background shows on anything.
        return (seen > Double(n * n) * 0.9 ? nil : dark > seen * 0.95 ? .dark : light > seen * 0.95 ? .light : nil, pixels)
    }

    /// A loaded page's own `<link rel=icon>`: catches icons added by scripts (SPAs) and pages behind a sign-in.
    func learn(host: String, icon: URL, ephemeral: Bool) {
        guard wantsBetter(host), learned.insert(host).inserted else { return }
        requested.insert(host)
        Task.detached(priority: .utility) {
            guard let data = await Self.download(icon, ephemeral: ephemeral), let new = Self.look(at: data)?.1 else { return }
            guard new > (await self.icons[host]?.pixels ?? 0) else { return }
            if !ephemeral { Self.store(data, host) }
            await self.keep(data, host)
        }
    }

    /// /favicon.ico; when that is missing, empty or tiny, the sharpest of the icons the site's home page declares.
    nonisolated private static func fetch(_ host: String, ephemeral: Bool) async -> Data? {
        guard let root = URL(string: "https://\(host)/") else { return nil }
        var data = await download(root.appending(path: "favicon.ico"), ephemeral: ephemeral)
        var best = data.flatMap { look(at: $0)?.1 } ?? 0
        if best < sharp, let (html, base) = await page(root, ephemeral: ephemeral) {
            for icon in iconLinks(in: html, base: base).prefix(6) {
                guard let d = await download(icon, ephemeral: ephemeral), let size = look(at: d)?.1, size > best else { continue }
                (data, best) = (d, size)
                if size >= sharp { break }
            }
        }
        if let data, !ephemeral { store(data, host) }
        return data
    }

    /// The icon on disk, and whether to leave it at that: a small one is asked for again once a month, the site may have a sharp one by now.
    nonisolated private static func kept(_ host: String) -> (data: Data, enough: Bool)? {
        let file = dir.appending(path: host)
        guard let data = try? Data(contentsOf: file), let (_, pixels) = look(at: data) else { return nil }
        let date = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        return (data, pixels >= sharp || date > max(lookedOnlyInOnePlace, .now - 30 * 86400))
    }

    /// Icons kept before 0.2.36 came from /favicon.ico alone.
    nonisolated private static let lookedOnlyInOnePlace = Date(timeIntervalSince1970: 1_798_030_800)

    nonisolated private static func session(_ ephemeral: Bool) -> URLSession { ephemeral ? URLSession(configuration: .ephemeral) : .shared }

    /// Only bytes that show something as an image (sites answer a missing icon with an HTML sign-in page, or an empty square).
    nonisolated static func download(_ url: URL, ephemeral: Bool) async -> Data? {
        guard let (data, response) = try? await session(ephemeral).data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200, look(at: data) != nil else { return nil }
        return data
    }

    nonisolated private static func page(_ url: URL, ephemeral: Bool) async -> (String, URL)? {
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15",
                         forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await session(ephemeral).data(for: request) else { return nil }
        return (String(decoding: data.prefix(300_000), as: UTF8.self), response.url ?? url)
    }

    nonisolated private static func store(_ data: Data, _ host: String) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? data.write(to: dir.appending(path: host), options: .atomic)
    }

    /// `<link rel="icon" | "shortcut icon" | "apple-touch-icon" href=…>` in page order, resolved against `base`.
    nonisolated static func iconLinks(in html: String, base: URL) -> [URL] {
        func attr(_ name: String, _ tag: Substring) -> String? {
            guard let r = try? Regex("\\b\(name)\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s>]+))").ignoresCase(),
                  let m = tag.firstMatch(of: r) else { return nil }
            return (1...3).lazy.compactMap { m.output[$0].substring.map(String.init) }.first
        }
        return html.matches(of: /<link\b[^>]*>/.ignoresCase()).compactMap { m in
            guard let rel = attr("rel", m.output)?.lowercased(), rel.contains("icon"), !rel.contains("mask"),
                  let href = attr("href", m.output)?.replacingOccurrences(of: "&amp;", with: "&") else { return nil }
            return URL(string: href, relativeTo: base)?.absoluteURL
        }
    }
}
