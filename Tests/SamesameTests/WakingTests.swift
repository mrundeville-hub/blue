import SwiftUI
import Testing
import WebKit
@testable import Samesame

extension AgentReachTests {
    /// A browser window off the screen, and a site that takes 0.3 s for every page and lets nobody keep one.
    private func shown(_ paths: [String]) async throws -> (tabs: [Samesame.Tab], window: NSWindow, server: Process) {
        let p = Process(), out = Pipe()
        p.executableURL = URL(filePath: "/usr/bin/env")
        p.arguments = ["python3", "-I", "-u", "-c", """
        import http.server, time
        class H(http.server.BaseHTTPRequestHandler):
            def do_GET(s):
                time.sleep(.3)
                body = ('<!doctype html><title>' + s.path + '</title><body style="background:#c00;height:4000px"><p>words').encode()
                s.send_response(200); s.send_header('Content-Type', 'text/html'); s.send_header('Cache-Control', 'no-store'); s.send_header('Content-Length', str(len(body))); s.end_headers(); s.wfile.write(body)
            def log_message(s, *a): pass
        h = http.server.ThreadingHTTPServer(('127.0.0.1', 0), H); print(h.server_port); h.serve_forever()
        """]
        (p.standardOutput, p.standardError) = (out, FileHandle.nullDevice)
        try p.run()
        let port = String(decoding: out.fileHandleForReading.availableData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        let w = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 1000, height: 700), styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: BrowserView().environment(b))
        w.orderBack(nil)
        var tabs: [Samesame.Tab] = []
        for path in paths {
            let t = Samesame.Tab(url: URL(string: "http://127.0.0.1:\(port)/\(path)")!, lazy: true)
            b.add(t, select: true)
            #expect(try await until { !t.isLoading && t.title == "/" + path && t.webView.window != nil })
            tabs.append(t)
        }
        return (tabs, w, p)
    }

    @Test func aSleepingTabShowsItsPageAtOnce() async throws {
        let (tabs, w, server) = try await shown(["one", "two"]), one = tabs[0]
        defer { server.terminate(); w.close() }
        _ = try await one.webView.evaluateJavaScript("scrollTo(0, 500)")
        one.lastActive = .distantPast
        b.sleepIdleTabs(after: 60)
        #expect(try await until { one.picture != nil && !one.isLoaded })
        #expect(one.picture!.count < 200_000)

        b.selectedID = one.id
        #expect(one.cover != nil && one.isLoading) // there before the site has answered
        #expect(try await until { one.cover == nil })
        #expect(one.title == "/one" && one.webView.url?.path == "/one")
        // Short of memory there is no time for a picture.
        b.selectedID = tabs[1].id
        one.lastActive = .distantPast
        b.sleepIdleTabs(after: 0)
        #expect(!one.isLoaded && one.picture == nil)
    }

    @Test func theLastUsedTabsStayAwake() async throws {
        let list = (0..<6).map { _ in Samesame.Tab(url: URL(string: "about:blank")!) }
        for t in list { b.add(t, select: true) }
        for t in list { t.lastActive = .now - 1800 }
        b.sleepIdleTabs(after: 600, keep: 4)
        #expect(list.map(\.isLoaded) == [false, false, true, true, true, true]) // the open one and three before it
        for t in list { t.lastActive = .now - 4000 }
        b.sleepIdleTabs(after: 600, keep: 4)
        #expect(list.map(\.isLoaded) == [false, false, false, false, false, true])
    }

    @Test func aTabWakesUnderThePointer() async throws {
        let (tabs, w, server) = try await shown(["one", "two"]), one = tabs[0]
        defer { server.terminate(); w.close() }
        func visits() -> Int { b.historyStore.recent().first { $0.url.path == "/one" }?.count ?? 0 }
        one.unload()
        let before = visits()
        b.pointing(at: one, true) // passes over it
        b.pointing(at: one, false)
        try await Task.sleep(for: .milliseconds(250))
        #expect(!one.isLoaded)

        b.pointing(at: one, true)
        #expect(try await until { one.ahead && one.isLoaded && !one.isLoading && one.webView.title == "/one" })
        #expect(visits() == before && one.webView.bounds.width > 500) // not opened yet, so not a visit
        one.unload() // nobody came: asleep as before, and it can still be opened
        #expect(!one.ahead && one.asleep != nil)
        one.wakeAhead(size: nil)
        #expect(try await until { !one.isLoading && one.webView.title == "/one" })
        b.selectedID = one.id
        #expect(!one.ahead && visits() == before + 1)
    }
}
