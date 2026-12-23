import AppKit
import Testing
import WebKit
@testable import Samesame

@Test func linksLoseTrackingMarks() {
    func clean(_ s: String) -> String { CleanLinks.clean(URL(string: s)!).absoluteString }
    #expect(clean("https://a.com/p?utm_source=x&id=5&UTM_Medium=y&fbclid=z#part") == "https://a.com/p?id=5#part")
    #expect(clean("https://a.com/?gclid=1") == "https://a.com/")
    // What stays is kept letter by letter, and an address without marks isn't touched at all.
    for same in ["https://a.com/s?sig=a%2Bb%2f+c&&x", "https://a.com/?q=utm_source%3Dx", "https://a.com/?s=20&t=1&si=2&feature=x&ref=home", "https://a.com/unsubscribe?mc_eid=7", "file:///a?utm_source=x", "https://a.com?"] { #expect(clean(same) == same) }
    #expect(clean("https://a.com/s?utm_id=1&sig=a%2Bb%2f+c") == "https://a.com/s?sig=a%2Bb%2f+c")
    #expect(clean("https://youtu.be/abc?si=XYZ&t=42") == "https://youtu.be/abc?t=42" && clean("https://www.youtube.com/watch?v=abc&pp=q&t=42s") == "https://www.youtube.com/watch?v=abc&t=42s")
    #expect(clean("https://x.com/a/status/1?s=20&t=q") == "https://x.com/a/status/1" && clean("https://x.com/search?q=a&s=20") == "https://x.com/search?q=a&s=20")
    #expect(clean("https://notyoutube.com/?si=1") == "https://notyoutube.com/?si=1")
}

@MainActor extension AgentReachTests {
    /// Answers every path with a page of links and prints what it was asked for; /again puts the mark back, as some sites do.
    private static let server = """
    import http.server
    class H(http.server.BaseHTTPRequestHandler):
        def do_GET(s):
            print(s.path, flush=True)
            if s.path == '/again': s.send_response(302); s.send_header('Location', '/again?utm_source=me'); s.end_headers(); return
            b = b'<title>P</title><a id=a href="/next?utm_source=x&id=5">a</a><a id=b target=_blank href="/blank?id=6&fbclid=1">b</a>'
            s.send_response(200); s.send_header('Content-Type', 'text/html'); s.send_header('Content-Length', str(len(b))); s.end_headers(); s.wfile.write(b)
        def log_message(s, *a): pass
    h = http.server.ThreadingHTTPServer(('127.0.0.1', 0), H)
    print(h.server_port, flush=True)
    h.serve_forever()
    """

    @Test func pagesAreAskedForWithoutMarks() async throws {
        let p = Process(), out = Pipe()
        p.executableURL = URL(filePath: "/usr/bin/python3")
        (p.arguments, p.standardOutput) = (["-I", "-c", Self.server], out)
        try p.run()
        defer { p.terminate() }
        let seen = Lines(out.fileHandleForReading)
        #expect(try await until(10) { !seen.all.isEmpty })
        let site = "http://127.0.0.1:\(try #require(seen.all.first))"
        let b = Browser(persist: false)
        let t = Tab(url: URL(string: site + "/first?utm_campaign=q&n=1")!)
        b.add(t, select: true)
        #expect(try await until(10) { t.webView.url?.absoluteString == site + "/first?n=1" && !t.webView.isLoading })
        for _ in 0..<2 { // the same link a second time too
            t.cleanedLast?.at = .distantPast
            let before = t.commits // the address is the same the second time
            _ = try? await t.webView.evaluateJavaScript("document.querySelector('#a').click()")
            #expect(try await until(10) { t.commits > before && t.webView.url?.absoluteString == site + "/next?id=5" && !t.webView.isLoading })
        }
        #expect(t.webView.canGoBack && t.loadError == nil)
        _ = try? await t.webView.evaluateJavaScript("document.querySelector('#b').click()")
        #expect(try await until(10) { b.tabs.contains { $0 !== t && $0.webView.url?.absoluteString == site + "/blank?id=6" } })
        t.load(URL(string: site + "/again")!)
        #expect(try await until(10) { t.webView.url?.path() == "/again" && !t.webView.isLoading && t.title == "P" }) // no endless loop
        #expect(!seen.all.contains { ($0.contains("utm_") || $0.contains("fbclid")) && !$0.hasPrefix("/again") }, "\(seen.all)")
        #expect(seen.all.filter { $0.hasPrefix("/again") }.count < 6)
    }
}

@MainActor @Test func tabsComeBackFromACopy() throws {
    let fm = FileManager.default, dir = fm.temporaryDirectory.appending(path: UUID().uuidString), file = dir.appending(path: "session.json"), copies = dir.appending(path: "copies")
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: dir) }
    func tab(_ s: String) -> Tab { Tab(url: URL(string: s)!, lazy: true) }
    let b = Browser(persist: false)
    let a = tab("https://a.com"), c = tab("https://c.com"), d = tab("https://d.com")
    for t in [a, c, d] { b.add(t, select: false) }
    let f = b.newFolder(with: a)
    d.parent = c.id
    func save(_ at: Date) throws {
        try JSONEncoder().encode(b.makeSession()).write(to: file)
        try fm.setAttributes([.modificationDate: at], ofItemAtPath: file.path)
    }
    let start = Date(timeIntervalSince1970: 1_790_000_000)
    try save(start)
    TabCopies.keep(file, in: copies)
    TabCopies.keep(file, in: copies) // nothing new
    try save(start + 3600)
    TabCopies.keep(file, in: copies, after: 4 * 3600) // too soon
    #expect(TabCopies.all(copies).map(\.date) == [start])
    // An empty or damaged file never takes a copy's place.
    for junk in [#"{"tabs":[]}"#, "{"] {
        try Data(junk.utf8).write(to: file)
        TabCopies.keep(file, in: copies)
    }
    #expect(TabCopies.all(copies).count == 1)

    let s = try #require(TabCopies.read(TabCopies.all(copies)[0].file))
    let other = Browser(persist: false)
    other.add(tab("https://c.com"), select: false)
    #expect(other.bringBack(s) == 2 && other.tabs.count == 3 && other.folders.map(\.id) == [f])
    #expect(other.pinned(in: f).map { $0.url?.host() } == ["a.com"])
    #expect(other.todayRows.map(\.depth) == [0, 1])
    #expect(other.bringBack(s) == 0 && other.tabs.count == 3)
}

@Test func copiesAreThinnedOut() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    let noon = Date(timeIntervalSince1970: 1_790_000_000 - 1_790_000_000.truncatingRemainder(dividingBy: 86400) + 43200)
    let dates = (0..<30).flatMap { day in [0.0, 3600, 7200].map { noon - Double(day) * 86400 + $0 } }
    let kept = TabCopies.kept(dates, calendar: calendar)
    #expect(kept.count == 14 + 3) // three of the last five aren't their day's last
    #expect((0..<14).allSatisfy { kept.contains(noon - Double($0) * 86400 + 7200) })
}
