import Foundation
import Testing
import WebKit
@testable import Samesame

@Test func filterSyntax() {
    func one(_ l: String) -> [String: Any]? { Filters.rules([l]).first?.json["trigger"] as? [String: Any] }
    func action(_ l: String) -> [String: Any]? { Filters.rules([l]).first?.json["action"] as? [String: Any] }
    #expect(one("||ads.com^")?["url-filter"] as? String == #"^[^:]+://+([^:/]+\.)?ads\.com[^a-zA-Z0-9_.%-]"#)
    #expect(one("||ads.com^")?["load-type"] as? [String] == ["third-party"]) // blocked inside pages, but you can still open it
    #expect((one("/banner/*/ad.")?["resource-type"] as? [String])?.contains("document") == false)
    #expect(one("||cdn.com/a.js$script,domain=x.ru|y.ru")?["if-domain"] as? [String] == ["*x.ru", "*y.ru"])
    #expect(one("||cdn.com/a.js$script,domain=~x.ru")?["unless-domain"] as? [String] == ["*x.ru"])
    #expect(action("example.com##.banner:has(> img)")?["selector"] as? String == ".banner:has(> img)")
    #expect(one("пример.рф##.ad")?["if-domain"] as? [String] == ["*xn--e1afmkfd.xn--p1ai"])
    #expect(one("google.*##.ad").map { ($0["if-domain"] as? [String])?.contains("*google.ru") } == true)
    for skipped in ["! note", "[Adblock Plus 2.0]", "a.com##.x:contains(Ad)", "a.com#%#window.x=1", "||a.com^$redirect=noop.js", "||a.com^$csp=script-src", "a.com#$#.x { color: red }", "a.com##.x[y"] {
        #expect(Filters.rules([skipped]).isEmpty, "\(skipped)")
    }
    // uBlock's own words, and its conditions
    #expect(one("||a.com^$xhr,from=x.ru")?["if-domain"] as? [String] == ["*x.ru"] && one("||scam.com^$doc")?["resource-type"] as? [String] == ["document"])
    #expect(Filters.active("!#if env_safari\na\n!#else\nb\n!#endif\n!#if env_firefox\nc\n!#else\nd\n!#endif\n!#if !env_mobile && !cap_html_filtering\ne\n!#endif\n!#if (adguard && !adguard_ext_safari)\nf\n!#endif\ng") == ["a", "d", "e", "g"])
    #expect(Filters.rules(["||a.com^", "||a.com^"]).count == 1 && Filters.rules(["/^x\\.com/##.ad", "a.com##.x:remove-attr(y)"]).isEmpty)
    // Exceptions come after what they undo, and take their site out of a hiding rule.
    let r = Filters.rules(["@@||good.com/ads.js\n||bad.com^\n##.promo\nshop.ru#@#.promo\n@@||bank.ru^$generichide\n||x.com^\n||x.com^$badfilter"])
    #expect(r.map(\.exception) == [false, true, false, true] && r[0].notDomains == ["*shop.ru"] && r[1].domains == ["*bank.ru"])
}

/// FILTERS=/tmp/a.txt,/tmp/b.txt: the real lists must compile, all of them, in reasonable time.
@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["FILTERS"] != nil)) func realListsCompile() async throws {
    let lists = try ProcessInfo.processInfo.environment["FILTERS"]!.split(separator: ",").map { try String(contentsOfFile: String($0), encoding: .utf8) }
    let t0 = Date.now, sets = Filters.sets(lists), t1 = Date.now, json = [sets.hide, sets.block].map(Filters.json), t2 = Date.now
    let dir = FileManager.default.temporaryDirectory.appending(path: "ss-filters-\(UUID())")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let store = WKContentRuleListStore(url: dir)!
    do { for (i, j) in json.enumerated() { #expect(try await store.compileContentRuleList(forIdentifier: "t\(i)", encodedContentRuleList: j) != nil) } } catch { Issue.record("\(error)") }
    let size = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey]).reduce(0) { $0 + (try $1.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) }
    print("FILTERS \(lists.map { Filters.active($0).count }) lines → \(sets.hide.count) + \(sets.block.count) rules, JSON \(json.joined().utf8.count / 1_000_000) MB; convert \(t1.timeIntervalSince(t0).formatted()) s, encode \(t2.timeIntervalSince(t1).formatted()) s, compile \(Date.now.timeIntervalSince(t2).formatted()) s, \(size / 1_000_000) MB on disk")
}

/// ADS=https://a,https://b FILTERS=…: each page with the small built-in rules and with the full lists, side by side;
/// pictures go to /tmp/ads.
@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["ADS"] != nil)) func adsOnLivePages() async throws {
    let env = ProcessInfo.processInfo.environment
    let lists = try env["FILTERS"]!.split(separator: ",").map { try String(contentsOfFile: String($0), encoding: .utf8) }
    let store = WKContentRuleListStore.default()!
    var made: [(String, WKContentRuleList)] = []
    for (name, texts) in [("old", [AdBlock.basic]), ("new", lists)] {
        made.append((name, try #require(try await store.compileContentRuleList(forIdentifier: "test-\(name)", encodedContentRuleList: Filters.json(Filters.rules(texts))))))
    }
    let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 1280, height: 1000), styleMask: .borderless, backing: .buffered, defer: false)
    window.contentView = NSView(frame: NSRect(x: 0, y: 0, width: 1280, height: 1000))
    window.orderBack(nil)
    var views: [(String, WKWebView)] = []
    for u in env["ADS"]!.split(separator: ",") {
        for (name, list) in made {
            let c = WKWebViewConfiguration()
            c.websiteDataStore = .nonPersistent()
            c.applicationNameForUserAgent = "Version/26.0 Safari/605.1.15"
            c.userContentController.add(list)
            let v = WKWebView(frame: window.contentView!.bounds, configuration: c)
            let set = NSSelectorFromString("_setWindowOcclusionDetectionEnabled:")
            typealias Setter = @convention(c) (NSObject, Selector, Bool) -> Void
            unsafeBitCast(v.method(for: set), to: Setter.self)(v, set, false)
            window.contentView!.addSubview(v)
            v.load(URLRequest(url: URL(string: String(u))!))
            views.append(("\(URL(string: String(u))!.host()!) \(name)", v))
        }
    }
    try await Task.sleep(for: .seconds(14))
    try FileManager.default.createDirectory(atPath: "/tmp/ads", withIntermediateDirectories: true)
    for (name, v) in views {
        let s = try? await v.evaluateJavaScript("""
            (() => { const r = performance.getEntriesByType('resource'), site = location.hostname.split('.').slice(-2).join('.');
            const seen = e => { const b = e.getBoundingClientRect(); return b.width > 100 && b.height > 40 && e.checkVisibility() };
            return 'requests ' + r.length + ', other sites ' + new Set(r.map(x => new URL(x.name).hostname).filter(h => !h.endsWith(site))).size + ', frames on screen ' + [...document.querySelectorAll('iframe')].filter(seen).length + ', height ' + document.body.scrollHeight })()
            """) as? String
        print("ADS \(name): \(s ?? "no answer")")
        if let i = try? await v.takeSnapshot(configuration: nil), let t = i.tiffRepresentation {
            try? NSBitmapImageRep(data: t)?.representation(using: .jpeg, properties: [.compressionFactor: 0.6])?.write(to: URL(filePath: "/tmp/ads/\(name.replacing(" ", with: "-")).jpg"))
        }
    }
    for (name, _) in made { try? await store.removeContentRuleList(forIdentifier: "test-\(name)") }
}

/// Off for one site: the switch sits on the navigation, the rules stay as they are.
@MainActor @Test func adBlockingPerSite() async throws {
    final class Nav: NSObject, WKNavigationDelegate {
        var on = true, done: CheckedContinuation<Void, Never>?
        func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction, preferences p: WKWebpagePreferences) async -> (WKNavigationActionPolicy, WKWebpagePreferences) { AdBlock.allow(on, p); return (.allow, p) }
        func webView(_ w: WKWebView, didFinish n: WKNavigation!) { done?.resume(); done = nil }
    }
    let store = WKContentRuleListStore.default()!, nav = Nav(), c = WKWebViewConfiguration()
    c.userContentController.add(try #require(try await store.compileContentRuleList(forIdentifier: "test-site", encodedContentRuleList: Filters.json(Filters.rules([AdBlock.basic])))))
    let w = WKWebView(frame: CGRect(x: 0, y: 0, width: 300, height: 300), configuration: c)
    w.navigationDelegate = nav
    for on in [true, false] {
        nav.on = on
        await withCheckedContinuation { nav.done = $0; w.loadHTMLString("<div class=adsbygoogle style='height:50px'>ad</div>", baseURL: URL(string: "https://example.com")) }
        #expect(try await w.evaluateJavaScript("document.querySelector('.adsbygoogle').offsetHeight") as? Int == (on ? 0 : 50))
    }
    try await store.removeContentRuleList(forIdentifier: "test-site")
}

/// A site on the list of scams doesn't open at all, and the page says why.
@MainActor @Test func scamsDoNotOpen() async throws {
    final class Nav: NSObject, WKNavigationDelegate {
        var done: CheckedContinuation<any Error, Never>?
        func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: any Error) { done?.resume(returning: e); done = nil }
    }
    let store = WKContentRuleListStore.default()!, nav = Nav(), c = WKWebViewConfiguration()
    c.userContentController.add(try #require(try await store.compileContentRuleList(forIdentifier: "test-scam", encodedContentRuleList: Filters.json(Filters.rules(["||scam.example^$doc"])))))
    let w = WKWebView(frame: .zero, configuration: c)
    w.navigationDelegate = nav
    let error = await withCheckedContinuation { nav.done = $0; w.load(URLRequest(url: URL(string: "https://scam.example/win")!)) }
    #expect(LoadError(error, tried: nil)?.title == "Blue didn't open scam.example", "\(error)")
    try await store.removeContentRuleList(forIdentifier: "test-scam")
}
