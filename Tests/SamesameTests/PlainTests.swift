import Testing
import WebKit
@testable import Samesame

@MainActor extension AgentReachTests {
    /// "Open Without Blue's Changes": every change of ours goes at once, what protects stays, and one more switch brings all of it back.
    @Test func pagesWithoutOurChanges() async throws {
        let keys = [SiteControls.Switch.plain.rawValue, SiteControls.jsOffKey, "siteLight", Prefs.sitePermissions, Prefs.minFontSize], was = keys.map { UserDefaults.standard.object(forKey: $0) }
        let dir = FileManager.default.temporaryDirectory.appending(path: "plain-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data(#"{"manifest_version":3,"name":"Mark","version":"1","host_permissions":["*://*/*"],"content_scripts":[{"matches":["*://*/*"],"js":["c.js"],"run_at":"document_start"}]}"#.utf8).write(to: dir.appending(path: "manifest.json"))
        try Data("document.documentElement.dataset.ext = 'yes'".utf8).write(to: dir.appending(path: "c.js"))
        Agent.browser = b
        Extensions.shared.start(b)
        await Extensions.shared.add(dir)
        let rules = try #require(try await WKContentRuleListStore(url: dir).compileContentRuleList(forIdentifier: "ads", encodedContentRuleList: #"[{"trigger":{"url-filter":"/ad\\.js"},"action":{"type":"block"}}]"#))
        Web.use([rules])
        defer {
            for (k, v) in zip(keys, was) { UserDefaults.standard.set(v, forKey: k) }
            Extensions.shared.remove(Extensions.resolve(dir).path)
            Web.use([WKContentRuleList]())
            Web.install(boosts: [:])
            try? FileManager.default.removeItem(at: dir)
        }
        SitePermissions.set("127.0.0.1|notifications", true)
        UserDefaults.standard.set(20.0, forKey: Prefs.minFontSize)
        Web.install(boosts: ["127.0.0.1": Boost(css: "p { color: rgb(1, 2, 3) }", js: "document.documentElement.dataset.boost = 'yes'"), "localhost": Boost(css: "p { color: rgb(1, 2, 3) }")])
        let page = "<title>A</title><p style='font-size: 10px'>x</p><textarea id=t></textarea><script>ad = 'blocked'</script><script src='/ad.js'></script>"
        let (p, seen, port) = try await serve(["/a": [page], "/ad.js": ["Content-Type: text/javascript", "ad = 'came'"]])
        defer { p.terminate() }
        func look(_ t: Samesame.Tab) async -> [String] {
            var out = [String]()
            for s in ["getComputedStyle(document.querySelector('p')).color", "document.documentElement.dataset.boost", "document.documentElement.dataset.ext", "ad", "typeof __ssMedia", "navigator.globalPrivacyControl", "getComputedStyle(document.querySelector('p')).fontSize", "Notification.permission"] { out.append(await js(t, s)) }
            return out
        }
        let gpc = if #available(macOS 27, *) { "true" } else { "undefined" }, noGPC = if #available(macOS 27, *) { "false" } else { "undefined" }
        let ours = ["rgb(1, 2, 3)", "yes", "yes", "blocked", "function", gpc, "20px", "granted"]
        let theirs = ["rgb(0, 0, 0)", "undefined", "undefined", "came", "undefined", noGPC, "10px", "granted"]
        let a = URL(string: "http://127.0.0.1:\(port)/a?utm_source=x")!
        let t = Samesame.Tab(url: a)
        b.add(t, select: true)
        try await show(t, "A")
        #expect(await look(t) == ours)
        #expect(seen.all.last == "/a")

        // On: remembered for the site, and with it links go whole, the phone's version and the JavaScript switch step aside.
        let commits = t.commits
        t.togglePlain()
        #expect(try await until { t.commits == commits + 1 })
        try await show(t, "A")
        #expect(await look(t) == theirs)
        #expect(SiteControls.has(.plain, a) && t.isPlain(t.url))
        UserDefaults.standard.set(["127.0.0.1"], forKey: "siteLight")
        UserDefaults.standard.set(["127.0.0.1"], forKey: SiteControls.jsOffKey)
        let next = Samesame.Tab(url: nil)
        b.add(next, select: true)
        next.load(a)
        try await show(next, "A")
        #expect(await look(next) == theirs)
        #expect(await js(next, "navigator.userAgent").contains("iPhone") == false)
        #expect(seen.all.contains("/a?utm_source=x"))
        for k in ["siteLight", SiteControls.jsOffKey] { UserDefaults.standard.removeObject(forKey: k) }
        // The guard over unfinished text is not a change to the page.
        _ = try await next.webView.evaluateJavaScript("t.focus(); document.execCommand('insertText', false, 'five miles')")
        #expect(try await until { !next.typed.isEmpty })
        // Another site, in the same tab, is as always.
        next.load(URL(string: "http://localhost:\(port)/a")!)
        #expect(try await until { next.url?.host() == "localhost" })
        try await show(next, "A")
        let there = await look(next)
        #expect(there[0] == ours[0] && there[3] == "blocked")

        // Off: all of it is back.
        t.togglePlain()
        #expect(try await until { t.commits == commits + 2 })
        try await show(t, "A")
        #expect(await look(t) == ours && !SiteControls.has(.plain, a))
    }

    /// A private tab's choice leaves nothing behind, and is not the next one's.
    @Test func privateTabsForgetTheirChoice() async throws {
        Web.install(boosts: ["127.0.0.1": Boost(css: "p { color: rgb(1, 2, 3) }")])
        defer { Web.install(boosts: [:]) }
        let (p, _, port) = try await serve(["/a": ["<title>A</title><p>x</p>"]])
        defer { p.terminate() }
        let url = URL(string: "http://127.0.0.1:\(port)/a")!, before = UserDefaults.standard.stringArray(forKey: SiteControls.Switch.plain.rawValue)
        func color(_ t: Samesame.Tab) async -> String { await js(t, "getComputedStyle(document.querySelector('p')).color") }
        let t = Samesame.Tab(url: url, isPrivate: true)
        b.add(t, select: true)
        try await show(t, "A")
        t.togglePlain()
        #expect(try await until { await color(t) == "rgb(0, 0, 0)" })
        #expect(t.isPlain(url) && UserDefaults.standard.stringArray(forKey: SiteControls.Switch.plain.rawValue) == before)
        let other = Samesame.Tab(url: url, isPrivate: true)
        b.add(other, select: true)
        try await show(other, "A")
        #expect(await color(other) == "rgb(1, 2, 3)")
        t.togglePlain()
        #expect(try await until { await color(t) == "rgb(1, 2, 3)" })
    }
}
