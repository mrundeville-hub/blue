import Foundation
import Testing
import WebKit
@testable import Samesame

@MainActor extension AgentReachTests {
    /// Titles as the page says them; no page at /none has one.
    private static let site = """
    import http.server
    class H(http.server.BaseHTTPRequestHandler):
        def do_GET(s):
            b = b'<p>x' if s.path == '/none' else ('<title>Page ' + s.path + '</title><p>x').encode()
            s.send_response(200); s.send_header('Content-Type', 'text/html'); s.send_header('Content-Length', str(len(b))); s.end_headers(); s.wfile.write(b)
        def log_message(s, *a): pass
    h = http.server.ThreadingHTTPServer(('127.0.0.1', 0), H)
    print(h.server_port, flush=True)
    h.serve_forever()
    """

    @Test func historyHasWhatWasSeen() async throws {
        let p = Process(), out = Pipe()
        p.executableURL = URL(filePath: "/usr/bin/python3")
        (p.arguments, p.standardOutput) = (["-I", "-c", Self.site], out)
        try p.run()
        defer { p.terminate() }
        let said = Lines(out.fileHandleForReading)
        #expect(try await until(10) { !said.all.isEmpty })
        let site = "http://127.0.0.1:\(try #require(said.all.first))"
        let b = Browser(persist: false)
        func history() -> [String: String] { Dictionary(uniqueKeysWithValues: b.historyStore.recent().map { ($0.url.absoluteString.replacing(site, with: ""), $0.title) }) }
        func open(_ path: String, in t: Samesame.Tab) async throws {
            t.load(URL(string: site + path)!)
            #expect(try await until(10) { t.webView.url?.absoluteString == site + path && !t.webView.isLoading })
        }
        let t = Samesame.Tab(url: nil, lazy: true)
        b.add(t, select: true)
        for path in ["/one", "/two", "/none"] {
            try await open(path, in: t)
            #expect(try await until { history()[path] == (path == "/none" ? "" : "Page " + path) }) // never the one before
        }
        #expect(try await until { t.title.isEmpty }) // nor on the tab

        // Without a load: a step the page adds counts, with its own title; what it only rewrites, an anchor, and steps passed at once don't.
        try await open("/app", in: t)
        #expect(try await until { history()["/app"] == "Page /app" })
        func run(_ js: String) async throws { _ = try await t.webView.evaluateJavaScript(js + "; 1") }
        try await run("for (const n of [1, 2, 3]) history.pushState(0, '', '/passed' + n); history.pushState(0, '', '/mail#inbox/42'); document.title = 'Mail'")
        #expect(try await until { history()["/mail#inbox/42"] == "Mail" })
        try await run("history.replaceState(0, '', '/moved')")
        try await Task.sleep(for: .seconds(2.5))
        try await run("history.pushState(0, '', '/long'); document.title = 'Long'")
        #expect(try await until { history()["/long"] == "Long" })
        try await run("location.hash = 'notes'")
        try await Task.sleep(for: .seconds(2.5))
        #expect(Set(history().keys) == ["/one", "/two", "/none", "/app", "/mail#inbox/42", "/long"])
        #expect(history()["/app"] == "Page /app")

        // Agents' own tabs and private ones: nothing, not even the title of a page that is there.
        let before = history()
        for (path, secret) in [("/agent", false), ("/secret", true), ("/one", true)] {
            let t = Samesame.Tab(url: nil, lazy: true, isPrivate: secret)
            t.agent = !secret
            b.add(t, select: false)
            try await open(path, in: t)
            _ = try await t.webView.evaluateJavaScript("document.title = 'Mine'; if (location.pathname != '/one') history.pushState(0, '', '/deeper'); 1")
        }
        try await Task.sleep(for: .seconds(2.5))
        #expect(history() == before)
    }

    @Test func cacheGoesInEveryProfile() async throws {
        let p = Process(), out = Pipe()
        p.executableURL = URL(filePath: "/usr/bin/python3")
        (p.arguments, p.standardOutput) = (["-I", "-c", Self.site], out)
        try p.run()
        let said = Lines(out.fileHandleForReading)
        #expect(try await until(10) { !said.all.isEmpty })
        let site = "http://127.0.0.1:\(try #require(said.all.first))", types: Set = [WKWebsiteDataTypeFetchCache]
        let b = Browser(persist: false)
        b.addProfile()
        let id = b.profiles[0].id, store = Web.store(profile: id, isPrivate: false)
        do {
            let t = Samesame.Tab(url: URL(string: site + "/a"), profile: id)
            b.add(t, select: true)
            #expect(try await until(10) { t.title == "Page /a" })
            _ = try await t.webView.callAsyncJavaScript("document.cookie = 'n=1; max-age=999'; await (await caches.open('c')).put('/x', new Response('y'))", contentWorld: .page)
        }
        #expect(try await until { await !store.dataRecords(ofTypes: types).isEmpty })
        await b.clearCache()
        #expect(await store.dataRecords(ofTypes: types).isEmpty)
        #expect(await store.httpCookieStore.allCookies().map(\.name) == ["n"])
        b.deleteProfile(id)
        p.terminate()
    }
}
