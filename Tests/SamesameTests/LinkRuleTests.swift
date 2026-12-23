import AppKit
import Testing
import WebKit
@testable import Samesame

@MainActor @Test func linkRules() throws {
    #expect(LinkRule.site(" https://www.GitHub.com/MyCompany/* ") == "github.com/mycompany" && LinkRule.site("*.a.com/") == "a.com" && LinkRule.site("localhost:3000") == "localhost")
    for bad in ["", "github", "two words.com", "file:///a.b/c", "samesame://settings"] { #expect(LinkRule.site(bad) == nil, "\(bad)") }
    #expect(LinkRule.site("https://docs.a.com/x/y", path: false) == "docs.a.com")

    let b = Browser(persist: false)
    b.addProfile()
    b.addProfile()
    let work = b.profiles[0].id, other = b.profiles[1].id
    func goes(_ s: String) -> Profile.ID?? { b.rule(for: URL(string: s)!).map(\.profile) }
    #expect(goes("https://github.com/") == nil)
    b.always("github.com", in: nil)
    b.always("github.com/mycompany", in: work)
    b.always("gist.github.com", in: other)
    #expect(goes("https://www.github.com/x") == .some(nil) && goes("https://github.com/MyCompany") == work && goes("http://api.github.com/mycompany/a?b") == work)
    #expect(goes("https://github.com/mycompany2") == .some(nil) && goes("https://gist.github.com/mycompany") == other)
    #expect(goes("https://notgithub.com") == nil && goes("https://github.com.evil.com") == nil && goes("file:///github.com") == nil)
    // Mail sends links through its own page.
    #expect(goes("https://www.google.com/url?q=https://github.com/mycompany/x&sa=D") == work && goes("https://www.google.com/url?q=javascript:1") == nil)
    b.always("github.com/mycompany", in: other) // the later word stands
    #expect(goes("https://github.com/mycompany") == other && b.linkRules.count == 3)
    // A profile that is gone: its rules go, and one left behind lets the next one speak.
    b.deleteProfile(other)
    #expect(b.linkRules.map(\.site) == ["github.com"])
    b.linkRules.append(LinkRule(site: "github.com/mycompany", profile: UUID()))
    #expect(goes("https://github.com/mycompany") == .some(nil))

    #expect(LinkRule.isSignIn(URL(string: "https://a.com/go?x=1&redirect_uri=https%3A%2F%2Fb.com")) && !LinkRule.isSignIn(URL(string: "https://a.com/go?x=1")))
}

@MainActor @Test func linkRulesAreKept() throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    try Data(#"[{"site":"a.com"},{"profile":7},{"site":"b.com/x","profile":"4F4EE308-6D2D-409F-B6CF-C7C7517FC779"}]"#.utf8).write(to: dir.appending(path: "links.json"))
    let b = Browser(persist: false, dir: dir)
    #expect(b.linkRules.map(\.site) == ["a.com", "b.com/x"] && b.linkRules[0].profile == nil)
    b.always("c.com", in: nil)
    DiskWriter.shared.flushNow()
    #expect(Browser(persist: false, dir: dir).linkRules == b.linkRules)
}

@MainActor extension AgentReachTests {
    /// Every path answers with the same links to the other host ("127.0.0.1" and "localhost" are two sites); /hop passes on there.
    private static let twoSites = """
    import http.server
    class H(http.server.BaseHTTPRequestHandler):
        def do_GET(s):
            port = s.server.server_port
            here = s.headers['Host'].split(':')[0]
            there = 'http://%s:%d' % ('localhost' if here == '127.0.0.1' else '127.0.0.1', port)
            if s.path == '/hop': s.send_response(302); s.send_header('Location', there + '/landed'); s.end_headers(); return
            b = ('<title>P</title><a id=plain href="%s/x">a</a> <a id=blank target=_blank href="%s/x">b</a> <a id=hop href="/hop">c</a> <a id=own href="/own">o</a>'
                 '<a id=sign href="%s/authorize?client_id=1&redirect_uri=2">d</a> <a id=pop onclick="window.open(\\'/pop\\')">e</a>'
                 '<form method=post action="%s/post"><button id=form>f</button></form>' % ((there,) * 4)).encode()
            s.send_response(200); s.send_header('Content-Type', 'text/html'); s.send_header('Content-Length', str(len(b))); s.end_headers(); s.wfile.write(b)
        def do_POST(s): s.rfile.read(int(s.headers.get('Content-Length', 0))); s.do_GET()
        def log_message(s, *a): pass
    h = http.server.ThreadingHTTPServer(('127.0.0.1', 0), H)
    print(h.server_port, flush=True)
    h.serve_forever()
    """

    @Test func linksGoToTheirProfile() async throws {
        let p = Process(), out = Pipe()
        p.executableURL = URL(filePath: "/usr/bin/python3")
        (p.arguments, p.standardOutput) = (["-I", "-c", Self.twoSites], out)
        try p.run()
        defer { p.terminate() }
        let seen = Lines(out.fileHandleForReading)
        #expect(try await until(10) { !seen.all.isEmpty })
        let port = try #require(seen.all.first), a = "http://127.0.0.1:\(port)", b2 = "http://localhost:\(port)"
        let b = Browser(persist: false)
        b.addProfile()
        let work = b.profiles[0].id

        func ready(_ t: Samesame.Tab, _ address: String) async throws -> Bool { try await until(10) { t.webView.url?.absoluteString == address && !t.webView.isLoading && t.webView.title == "P" } }
        func open(_ profile: Profile.ID? = nil, isPrivate: Bool = false, at: String? = nil) async throws -> Samesame.Tab {
            for t in b.tabs { b.shut(t, remove: true) }
            let t = Samesame.Tab(url: URL(string: at ?? a + "/first"), profile: profile, isPrivate: isPrivate)
            b.add(t, select: true)
            #expect(try await ready(t, at ?? a + "/first"))
            return t
        }
        func click(_ id: String, _ t: Samesame.Tab, byUser: Bool = true) async throws {
            t.clicked = byUser ? .now : nil
            _ = try? await t.webView.evaluateJavaScript("document.getElementById('\(id)').click()")
        }
        /// It went on in the same tab, and nothing opened.
        func stays(_ id: String, _ t: Samesame.Tab, byUser: Bool = true, at: String) async throws {
            let n = b.tabs.count
            try await click(id, t, byUser: byUser)
            #expect(try await ready(t, at), "\(id)")
            #expect(b.tabs.count == n, "\(id)")
        }
        func moves(_ id: String, _ t: Samesame.Tab, to: String, _ profile: Profile.ID?) async throws -> Samesame.Tab {
            let n = b.tabs.count, before = t.webView.url
            try await click(id, t)
            #expect(try await until(10) { b.tabs.count > n }, "\(id)")
            let new = try #require(b.selected)
            #expect(try await ready(new, to), "\(id)")
            #expect(new !== t && new.profile == profile && !new.isPrivate && b.tabs.count == n + 1 && t.webView.url == before, "\(id)")
            return new
        }

        try await stays("plain", open(), at: b2 + "/x") // no rules
        b.always("localhost", in: work)

        for id in ["plain", "blank"] { _ = try await moves(id, open(), to: b2 + "/x", work) }
        try await stays("plain", open(work), at: b2 + "/x") // already in the right one
        try await stays("plain", open(), byUser: false, at: b2 + "/x") // a script pressed it
        try await stays("own", open(at: b2 + "/first"), at: b2 + "/own") // the user went to that site here

        // Redirects, sign-ins and forms go on where they are; so do Back and Forward.
        let t = try await open()
        try await stays("hop", t, at: b2 + "/landed")
        t.webView.goBack()
        #expect(try await ready(t, a + "/first"))
        t.webView.goForward()
        #expect(try await ready(t, b2 + "/landed"))
        #expect(b.tabs.count == 1)
        try await stays("sign", open(), at: b2 + "/authorize?client_id=1&redirect_uri=2")
        try await stays("form", open(), at: b2 + "/post")

        // A window the page opened can speak to it, and keeps its links.
        let opener = try await open()
        try await click("pop", opener)
        #expect(try await until(10) { b.tabs.count == 2 })
        let pop = try #require(b.tabs.first { $0 !== opener })
        #expect(try await ready(pop, a + "/pop"))
        #expect(try await pop.webView.evaluateJavaScript("!!window.opener") as? Bool == true)
        try await stays("plain", pop, at: b2 + "/x")

        // Private stays private, whichever way the link is opened.
        let hidden = try await open(isPrivate: true)
        try await stays("plain", hidden, at: b2 + "/x")
        let link = URL(string: b2 + "/x")!
        #expect(hidden.linked(link).isPrivate && hidden.linked(link).profile == nil)

        // An agent, in its own tab or at work in the user's, isn't taken into another profile.
        let theirs = try await open()
        #expect(theirs.linked(link).profile == work) // ⌘-click, Peek, the menu
        theirs.agentDoing = "click"
        #expect(theirs.linked(link).profile == nil)
        try await stays("plain", theirs, at: b2 + "/x")
        let robot = try await open()
        robot.agent = true
        #expect(robot.linked(link).profile == nil)
        try await stays("plain", robot, at: b2 + "/x")

        // Peek stays a peek, a split stays a split.
        let under = try await open(), peek = Samesame.Tab(url: URL(string: a + "/peek"))
        b.openPeek(peek)
        #expect(try await ready(peek, a + "/peek"))
        try await click("plain", peek)
        #expect(try await until(10) { b.peek !== peek })
        #expect(b.peek?.profile == work && b.tabs.count == 1)
        b.peek = nil
        let beside = Samesame.Tab(url: nil, lazy: true)
        b.add(beside, select: false)
        b.split(under, with: beside)
        let new = try await moves("plain", under, to: b2 + "/x", work)
        #expect(b.partner(of: under) === beside && b.partner(of: new) == nil)

        // Two rules that send to each other: one new tab a click, and it stays there.
        b.always("127.0.0.1", in: nil)
        let back = try await moves("plain", new, to: a + "/x", nil), n = b.tabs.count
        #expect(try await moves("plain", back, to: b2 + "/x", work).profile == work && b.tabs.count == n + 1)

        // From another app.
        #expect(b.openByRule(link) && b.selected?.profile == work && !b.openByRule(URL(string: "https://a.example/")!))
        b.deleteProfile(work)
        #expect(!b.openByRule(link))
        try await stays("plain", open(at: a + "/first"), at: b2 + "/x")
    }

    @Test func littleWindowChangesProfile() {
        let b = Browser(persist: false)
        b.addProfile()
        let work = b.profiles[0].id, l = Little(nil, b)
        l.move(to: work)
        #expect(!Little.all.contains { $0 === l })
        let new = Little.all.first { $0.tab.browser === b }
        #expect(new?.tab.profile == work && new?.window.frame == l.window.frame)
        new?.window.close()
        #expect(!Little.all.contains { $0.tab.browser === b })
    }
}
