import AppKit
import Foundation
import Testing
import UserNotifications
import WebKit
@testable import Samesame

/// Pages as they are kept: a line each, "\t" before what changes by itself.
private func offered(_ old: String, _ new: String, _ care: Compare.Care = .visit, restless: Set<UInt32> = []) -> [Compare.Change] { Compare.run(old, new, care, restless: restless).changes }

private let plans = """
    \u{C}Plans and prices
    Choose the plan that suits your team. You can change it or leave at any time, and your files stay yours.
    \u{C}Basic
    $9 / month
    5 GB of storage and up to 3 projects for one person who only starts to work with us
    \u{C}Team
    $29 / month
    100 GB of storage, shared folders and support by mail within 24 hours on working days
    \u{C}Questions
    A refund is possible within 30 days after the payment, without a reason, to the same card.
    Updated December 3, 2026 · 1,204 teams joined this week
    """

@Test func whatIsAChange() {
    func edit(_ pairs: (String, String)...) -> [Compare.Change] { offered(plans, pairs.reduce(plans) { $0.replacing($1.0, with: $1.1) }) }
    func marked(_ c: Compare.Change) -> [String] { c.marks.map { String(decoding: Array((c.now ?? "").utf16)[$0], as: UTF16.self) } }
    #expect(offered(plans, plans).isEmpty)
    // A price, a term, a limit, words in a sentence.
    let price = edit(("$9 /", "$12 /"))
    #expect(price.count == 1 && price.first?.was == "$9 / month" && price.first.map(marked) == ["12"] && price.first?.brief == "“$9 / month” → “$12 / month”")
    #expect(edit(("within 30 days", "within 14 days")).first.map(marked) == ["14"] && edit(("up to 3 projects", "up to 2 projects")).count == 1)
    #expect(edit(("without a reason", "only with a written reason")).first.map(marked) == ["only with", "written"])
    // A paragraph more, or less.
    let more = edit(("\u{C}Questions", "Since this year every plan is paid for twelve months in advance.\n\u{C}Questions"))
    #expect(more.count == 1 && more[0].was == nil && more[0].now?.hasPrefix("Since this year") == true)
    let less = edit(("\nA refund is possible within 30 days after the payment, without a reason, to the same card.", ""))
    #expect(less.count == 1 && less[0].now == nil && less[0].was?.hasPrefix("A refund") == true)

    // Dates, counters, "ago", another order: nothing.
    #expect(edit(("December 3, 2026", "January 14, 2027"), ("1,204 teams", "1,391 teams")).isEmpty)
    for (a, b) in [("Posted 3 minutes ago by the editor of this page", "Posted 2 days ago by the editor of this page"), ("Опубликовано 5 минут назад, 1 204 просмотра", "Опубликовано вчера, 3 871 просмотр"),
                   ("4.7 out of 5, 1,234 reviews so far", "4.8 out of 5, 1,250 reviews so far"), ("Сейчас 3 декабря 2026 г., 14:05", "Сейчас 24 декабря 2026 г., 09:30"), ("Ends in 5 hours", "Ends in 2 hours"), ("Version 2.3, build 1504", "Version 2.4, build 1620")] {
        #expect(offered(plans + "\n" + a, plans + "\n" + b).isEmpty, "\(a) → \(b)")
    }
    // …but a date that is a condition counts, and so does a vacancy's pay.
    #expect(offered(plans + "\nApply by January 5, 2027 with a letter", plans + "\nApply by January 12, 2027 with a letter").count == 1)
    #expect(offered(plans + "\nЗарплата от 200 000 до 250 000 ₽ на руки", plans + "\nЗарплата от 220 000 до 280 000 ₽ на руки").count == 1)
    #expect(offered(plans + "\nОпыт от 3 лет", plans + "\nОпыт от 5 лет").count == 1)
    // A place known to change by itself says nothing.
    #expect(offered(plans, plans.replacing("$9", with: "$12"), restless: [Compare.hash("basic")]).isEmpty)
    // Another language, a stub, something half new: not the same page.
    #expect(offered(plans, "\u{C}Тарифы\n" + String(repeating: "Выберите тариф, который подходит вашей команде, и начните работать сегодня же.\n", count: 6)).isEmpty)
    #expect(offered(plans, plans.split(separator: "\n").prefix(5).joined(separator: "\n")).isEmpty)
}

@Test func listsStaySilent() {
    let intro = "\u{C}The city paper\n" + (0..<6).map { "This paragraph number \(["one", "two", "three", "four", "five", "six"][$0]) tells what the paper is and who writes for it every morning." }.joined(separator: "\n")
    func items(_ r: Range<Int>, _ mark: String) -> String { r.map { "\(mark)Story \(["river", "bridge", "school", "market", "tram", "winter", "museum", "harbour"][$0 % 8]) and what the town council said about it on Monday evening" }.joined(separator: "\n") }
    for mark in ["\t", "\u{B}"] { #expect(offered(intro + "\n" + items(0..<5, mark), intro + "\n" + items(2..<7, mark)).isEmpty) }
    // On a card that stays, the price counts; next to a changed link it is another thing's price.
    #expect(offered(intro + "\n\u{B}Lamp for the desk\n\u{B}$40", intro + "\n\u{B}Lamp for the desk\n\u{B}$35").count == 1)
    #expect(offered(intro + "\n\tLamp for the desk\n$40", intro + "\n\tChair with a high back\n$95").isEmpty)
    // A table of rates.
    func rates(_ k: Int) -> String { (0..<15).map { "Currency \(String(repeating: "abcdefghijklmno".map(String.init)[$0], count: 3)) $\(k + $0).\(10 + k)" }.joined(separator: "\n") }
    #expect(offered(intro + "\n" + rates(10), intro + "\n" + rates(30)).isEmpty)
    // For a page the user watches a new headline is what they wait for.
    #expect(!offered(intro + "\n" + items(0..<5, "\t"), intro + "\n" + items(0..<6, "\t"), .page).isEmpty)
    // Of a chosen part every word and number counts, only "ago" doesn't.
    #expect(offered("Next free day: 14 January", "Next free day: 9 January", .part).count == 1 && offered("Seats: 3", "Seats: 2", .part).count == 1)
    #expect(offered("Seen 3 minutes ago", "Seen 4 minutes ago", .part).isEmpty)
}

@Test func longPagesAreComparedToTheCut() {
    let old = (0..<900).map { "Clause \(String($0, radix: 2).map { $0 == "0" ? "alpha" : "beta" }.joined(separator: " ")) stays as it was agreed upon." }
    func kept(_ lines: [String]) -> String {
        var n = 0
        return lines.prefix { n += $0.count; return n - $0.count < PageLines.letters }.joined(separator: "\n")
    }
    var new = old
    new.insert("The company may from now on change these terms without telling you about it.", at: 40)
    let found = offered(kept(old), kept(new)) // what the new clause pushed over the edge isn't "taken away"
    #expect(old.joined().count > PageLines.letters && found.count == 1 && found.first?.now?.hasPrefix("The company may") == true)
}

@MainActor @Test func whatPagesSaidIsKept() throws {
    let h = HistoryStore(path: ":memory:"), url = URL(string: "https://example.org/terms")!, work = UUID(), day = Date(timeIntervalSince1970: 1_796_000_000)
    h.keep(.init(lines: "never visited", at: day), of: url, in: nil)
    #expect(h.said(url, in: nil) == nil)
    h.record(url, title: "Terms")
    h.keep(.init(lines: plans, at: day, restless: [7: 3, 4_000_000_000: 1]), of: url, in: nil)
    let said = try #require(h.said(url, in: nil))
    #expect(said.lines == plans && said.at == day && said.restless == [7: 3, 4_000_000_000: 1])
    #expect(h.said(url, in: work) == nil) // another profile sees another page
    #expect(h.copy(of: url, in: nil)?.title == "Terms" && h.copy(of: url, in: nil)?.at == day)
    // A page kept only as words, by the version before: these, and the day of the visit.
    let old = URL(string: "https://example.org/old")!
    h.record(old, title: "Old", now: day)
    h.keep(String(repeating: "words of the page ", count: 20), of: old)
    #expect(h.copy(of: old, in: nil)?.at == day && h.copy(of: old, in: nil)?.lines.hasPrefix("words of") == true)
    // They go with the visit, and with the words.
    h.delete([url])
    h.record(url, title: "Terms")
    #expect(h.said(url, in: nil) == nil && h.copy(of: url, in: nil) == nil)
    h.keep(.init(lines: plans, at: day), of: url, in: nil)
    h.forgetWords()
    #expect(h.said(url, in: nil) == nil && h.copy(of: old, in: nil) == nil)
    // Never more than so many.
    for i in 0..<HistoryStore.said + 20 { let u = URL(string: "https://example.org/\(i)")!; h.record(u, title: ""); h.keep(.init(lines: "x", at: day + Double(i)), of: u, in: nil) }
    #expect(h.said(URL(string: "https://example.org/19")!, in: nil) == nil && h.said(URL(string: "https://example.org/20")!, in: nil) != nil)
}

@Test func watchesComeDue() {
    var w = Watch(url: URL(string: "https://example.org/")!, title: "", last: Date(timeIntervalSince1970: 0))
    func due(_ hours: Double, _ battery: Bool = false) -> Bool { w.isDue(now: Date(timeIntervalSince1970: hours * 3600), battery: battery) }
    #expect(!due(5.9) && due(6) && !due(6, true) && due(12, true))
    w.fails = 1
    #expect(due(1)) // it may have been a passing trouble
    w.fails = 5
    #expect(!due(1) && due(6))
    w.on = false
    #expect(!due(100))
}

@MainActor extension AgentReachTests {
    /// A page whose file the test rewrites, served from a folder; "404" in the file makes it gone.
    private func site(_ pages: [String: String]) async throws -> (stop: Process, seen: Lines, at: String, write: (String, String) throws -> Void) {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let write = { (name: String, body: String) in try body.write(to: dir.appending(path: name), atomically: true, encoding: .utf8) }
        for (n, b) in pages { try write(n, b) }
        let code = """
        import http.server, os, sys
        class H(http.server.BaseHTTPRequestHandler):
            def do_GET(s):
                print(s.path, flush=True)
                try: body = open(os.path.join(sys.argv[1], s.path.split('?')[0][1:]), 'rb').read()
                except OSError: body = b'404'
                code = 404 if body.startswith(b'404') else 200
                if body.startswith(b'to '): s.send_response(302); s.send_header('Location', body[3:].decode()); s.end_headers(); return
                s.send_response(code); s.send_header('Content-Type', 'text/html; charset=utf-8'); s.send_header('Content-Length', str(len(body))); s.end_headers(); s.wfile.write(body)
            def log_message(s, *a): pass
        h = http.server.ThreadingHTTPServer(('127.0.0.1', 0), H)
        print(h.server_port, flush=True)
        h.serve_forever()
        """
        let p = Process(), out = Pipe()
        p.executableURL = URL(filePath: "/usr/bin/python3")
        (p.arguments, p.standardOutput) = (["-I", "-c", code, dir.path], out)
        try p.run()
        let seen = Lines(out.fileHandleForReading)
        #expect(try await until(10) { !seen.all.isEmpty })
        return (p, seen, "http://127.0.0.1:\(try #require(seen.all.first))/", write)
    }

    private static func html(_ price: String = "$9", _ extra: String = "", views: Int = 10) -> String {
        """
        <title>Plans</title><nav>Home <a href=/x>Shop \(views)</a></nav><main><h1>Plans and <i>prices</i></h1>
        <p>Choose the plan that suits your team. You can change it or leave at any time, and your files stay yours for as long as you like.</p>
        <section><h2>Basic</h2><div style="display:flex"><span class=price id=p1>\(price)</span><span>/ month</span></div><p>Storage for one person who only starts to work with us.</p></section>
        \(extra)<p id=refund>A refund is possible within 30 days after the payment, without a reason, to the same card you paid with.</p><p>Seen \(views) times, last \(views) minutes ago</p></main>
        <div class="latest-posts"><p>Our news today: \(views) things happened in the office and we will tell you about all of them soon.</p></div>
        <script>window.moved = 0; new MutationObserver(l => window.moved += l.length).observe(document, { subtree: true, childList: true, attributes: true, characterData: true })</script>
        """
    }

    private func visit(_ own: Browser, _ url: String, ago: Double) {
        let u = URL(string: url)!
        guard var said = own.historyStore.said(u, in: nil) else { Issue.record("nothing kept"); return }
        said.at = .now - ago
        own.historyStore.keep(said, of: u, in: nil)
    }

    /// Made-up pages built the way real ones are: what each says on two visits, and what should be told of it.
    @Test func realisticPages() async throws {
        let prose = (1...6).map { "<p>Paragraph \(["one", "two", "three", "four", "five", "six"][$0 - 1]) of the text explains at some length how things are done here, who does them and what to expect from it.</p>" }.joined()
        func each(_ n: Range<Int>, _ f: (Int) -> String) -> String { n.map(f).joined() }
        let word = ["river", "bridge", "school", "market", "tram", "winter", "museum", "harbour", "forest", "library", "stadium", "airport"]
        func cards(_ r: Range<Int>, _ time: String = "") -> String { "<div class=grid>" + each(r) { "<div class='card x\($0)'><img src=data:,><h3>What the \(word[$0 % 12]) will look like next year</h3><p>The council has said what it wants to do with the \(word[$0 % 12]) and how much it is going to cost.</p>\(time)<a href=/s\($0)>Read more</a></div>" } + "</div>" }
        func terms(_ change: (Int) -> String?) -> String {
            "<header><a href=/>Acme</a></header><main><h1>Terms of service</h1><p>Last updated: <time>December \(change(0) == nil ? 3 : 19), 2026</time></p>" + each(1..<40) { i in
                change(i) ?? "<section><h2>\(i). About the \(word[i % 12])</h2><p>You agree that rule \(word[i % 12]) \(word[(i * 5) % 12]) applies to all use of the service. We may keep records for 90 days. See <a href=/privacy>our policy</a> for more on it.</p></section>" } + "</main><footer>© 2026</footer>"
        }
        func shop(_ price: String, _ others: Range<Int>) -> String {
            "<main><h1>Desk lamp</h1><div class=buy><span class=cur>$</span><span class=whole>\(price)</span></div>\(prose)<p>4.6 out of 5 · \(others.lowerBound * 37 + 100) ratings</p><h2>More to look at</h2><ul class=row>" + each(others) { "<li class=tile><a href=/p\($0)><img src=data:,><span>Lamp model \(word[$0 % 12])</span></a><b>$\(20 + $0 * 7)</b></li>" } + "</ul></main>"
        }
        func thread(_ n: Int) -> String { "<main><h1>How do I clean a lamp</h1>\(prose)<ol>" + each(0..<n) { "<li class=post id=post\($0)><b>user\($0)</b> <span>\($0 + 1) days ago</span><p>I would take a soft cloth and some warm water, as with the \(word[$0 % 12]) at our house.</p></li>" } + "</ol></main>" }
        func job(_ pay: String, _ apply: String, _ seen: Int) -> String { "<main><h1>Swift-разработчик</h1><p>Зарплата от \(pay) ₽ на руки</p><p>Опыт 3–6 лет, полная занятость</p><p>Сейчас эту вакансию смотрят \(seen) человек</p><p>Вакансия опубликована \(seen) декабря 2026 в Алматы</p>\(prose)<h2>Условия</h2><ul><li>Работа из офиса \(apply) в неделю</li><li>Медицинская страховка после испытательного срока</li></ul></main>" }
        func plan(_ year: Int, _ quota: String) -> String { "<main><h1>Pricing</h1>\(prose)<div class='grid md:grid-cols-3'>" + each(0..<3) { "<div class='rounded-xl p-6'><h3>\(["Free", "Pro", "Max"][$0])</h3><p class='flex items-baseline'><span>$\([0, year, 90][$0])</span><span>/mo</span></p><button>Choose \(["Free", "Pro", "Max"][$0])</button><ul><li>\($0 == 1 ? quota : "\($0 + 1) GB of space")</li><li>Help by mail</li></ul></div>" } + "</div></main>" }
        func table(_ limit: String) -> String { "<main><h1>Limits</h1>\(prose)<table><tr><th>Plan<th>Calls a day<th>Size</tr><tr><td>Small<td>1000<td>5 MB</tr><tr><td>Large<td>\(limit)<td>50 MB</tr></table></main>" }
        func wiki(_ text: String) -> String { "<div id=content>\(prose)<p>The town has a bridge of stone over the river\(text).</p><div class=reflist>[1] [2]</div></div><div>This page was last edited on \(text.count) December 2026, at 1\(text.count % 10):05.</div>" }
        func app(_ open: Bool, _ n: Int) -> String { "<div class=sidebar-left>chats \(n)</div><main>\(prose)<div role=log>message \(n)</div><div style='position:fixed'>We use cookies for \(n) things and would like you to agree to every one of them.</div><details \(open ? "open" : "")><summary>More</summary></details></main>" }
        func quotes(_ k: Int) -> String { "<main><h1>Studio</h1>\(prose)" + each(0..<3) { "<blockquote \($0 == k ? "" : "style='display:none'")>“They built the \(word[$0]) for us and we would go to them again at any time.”</blockquote>" } + "</main>" }

        let cases: [(name: String, String, String, told: Int)] = [
            ("terms: a clause rewritten, a clause added", terms { _ in nil }, terms { $0 == 0 ? "" : $0 == 7 ? "<section><h2>7. About the harbour</h2><p>You agree that rule harbour winter applies to all use of the service. We may keep records for 365 days. See <a href=/privacy>our policy</a> for more on it.</p></section>"
                : $0 == 20 ? "<section><h2>19b. Disputes</h2><p>Every dispute goes to an arbitrator chosen by us, and you give up the right to a court.</p></section>" + "<section><h2>20. About the forest</h2><p>You agree that rule forest tram applies to all use of the service. We may keep records for 90 days. See <a href=/privacy>our policy</a> for more on it.</p></section>" : nil }, 2),
            ("terms: a new date only", terms { _ in nil }, terms { $0 == 0 ? "" : nil }, 0),
            ("a vacancy: pay and days", job("200 000", "2 дня", 3), job("250 000", "5 дней", 21), 2),
            ("a vacancy: only its counters", job("200 000", "2 дня", 3), job("200 000", "2 дня", 21), 0),
            ("plans: a price and a quota", plan(19, "10 GB of space"), plan(24, "8 GB of space"), 2),
            ("a table: a limit without a unit is a bare number", table("5000"), table("8000"), 0),
            ("a shop: the price, with other things below it", shop("40", 0..<6), shop("35", 6..<12), 1),
            ("a shop: other things below", shop("40", 0..<6), shop("40", 6..<12), 0),
            ("a wiki: words added", wiki(""), wiki(" and a second one of steel, opened by the mayor"), 1),
            ("a news front", "<h1>The Paper</h1>" + cards(0..<9), "<h1>The Paper</h1>" + cards(4..<12), 0),
            ("a company page with its latest posts, undated", "<h1>Acme</h1>" + prose + cards(0..<3), "<h1>Acme</h1>" + prose + cards(1..<4), 0),
            ("a blog: one more dated post", "<h1>Blog</h1>" + prose + cards(1..<6, "<time>Dec 3</time>"), "<h1>Blog</h1>" + prose + cards(0..<6, "<time>Dec 3</time>"), 0),
            ("a forum: more answers", thread(5), thread(8), 0),
            ("an article: more comments", "<h1>A</h1>\(prose)<section id=comments><p>I like it a lot and will come back here again.</p></section>", "<h1>A</h1>\(prose)<section id=comments><p>I like it a lot and will come back here again.</p><p>Nobody asked, but here is what I think of it anyway.</p></section>", 0),
            ("an app: messages, a banner, a sidebar", app(false, 3), app(true, 9), 0),
            ("a slide show of quotes", quotes(0), quotes(1), 0),
            ("signed out", "<h1>Mine</h1>" + prose, "<h1>Sign in</h1><p>To go on you have to sign in to the account.</p>", 0),
        ]
        let t = Samesame.Tab(url: nil, lazy: true)
        func read(_ html: String) async throws -> String {
            let before = t.commits
            t.webView.loadHTMLString("<body>" + html, baseURL: URL(string: "https://shop.example.org/page"))
            #expect(try await until(10) { t.commits > before && !t.webView.isLoading })
            return try #require(await PageLines.read(t.webView))
        }
        for c in cases {
            let old = try await read(c.1), new = try await read(c.2)
            var found = Compare.run(old, new, .visit).changes
            let hidden = try await t.webView.callAsyncJavaScript(PageChanges.hidden, arguments: ["was": found.map { $0.was ?? "" }, "shown": PageLines.plain(new)], contentWorld: .defaultClient) as? [Bool] ?? []
            found = zip(found, hidden).filter { !$1 }.map(\.0)
            #expect(found.count == c.told, "\(c.name): \(found.map(\.brief))\n\(new.prefix(1500))")
        }
        for (address, may) in [("https://a.example/", false), ("https://a.example/en", false), ("https://a.example/search?q=x", false), ("https://a.example/list?query=x", false), ("https://a.example/news/", false), ("https://a.example/pricing", true), ("https://a.example/jobs/12?ref=1", true)] {
            #expect(PageChanges.offers(URL(string: address)!) == may, "\(address)")
        }
    }

    /// Each world has its own list of highlights: a page that looked before Blue marked anything doesn't see them.
    private func marks(_ t: Samesame.Tab, _ s: String) async -> String { (try? await t.webView.evaluateJavaScript(s, contentWorld: .defaultClient) as? String) ?? "?" }

    @Test func changesAreOfferedAndShown() async throws {
        let (p, _, at, write) = try await site(["plans": Self.html()])
        defer { p.terminate() }
        let own = Browser(persist: false), url = at + "plans"
        let t = Samesame.Tab(url: URL(string: url)!)
        own.add(t, select: true)
        let window = FrontWindow(t.webView)
        window.setContentSize(NSSize(width: 700, height: 300))
        defer { window.close() }
        #expect(try await until(10) { own.historyStore.said(URL(string: url)!, in: nil) != nil })
        let kept = own.historyStore.said(URL(string: url)!, in: nil)!.lines
        #expect(kept.hasPrefix("\u{C}Plans and prices\n") && kept.contains("\n$9 / month\n") && !kept.contains("Shop") && !kept.contains("office"), "\(kept)")

        // Only a counter, a day later: silence.
        visit(own, url, ago: 90_000)
        try write("plans", Self.html(views: 99))
        t.reload()
        #expect(try await until(10) { own.historyStore.said(URL(string: url)!, in: nil)!.at.timeIntervalSinceNow > -30 })
        try await Task.sleep(for: .seconds(2))
        #expect(t.news == nil)

        // A price and a paragraph.
        visit(own, url, ago: 90_000)
        try write("plans", Self.html("$12", "<p>Every plan is now paid for twelve months in advance.</p>", views: 500))
        t.reload()
        #expect(try await until(12) { t.news != nil })
        #expect(t.news?.list.count == 2 && t.news?.at == nil && t.news?.list.first?.was == "$9 / month")
        #expect(await js(t, "CSS.highlights.size + ' ' + document.adoptedStyleSheets.length") == "0 0") // offered, nothing done
        let moved = await js(t, "window.moved")

        await own.showNews(t)
        #expect(t.news?.at == 0 && t.news?.painted == true)
        #expect(await marks(t, "[...CSS.highlights.get('blue-new')].map(r => r.toString()).join('|')") == "12|Every plan is now paid for twelve months in advance.")
        #expect(await marks(t, "[...CSS.highlights.get('blue-now')].map(r => r.toString()).join('|')") == "12")
        own.stepNews(t, 1)
        #expect(try await until { await marks(t, "[...CSS.highlights.get('blue-now')].join('|')").hasPrefix("Every plan") })
        #expect(await js(t, "window.moved") == moved) // not one element of the page was touched

        // Loaded again at once it is the same visit, so still offered; closed, it isn't.
        t.reload()
        #expect(try await until { t.news == nil })
        try await Task.sleep(for: .seconds(5))
        #expect(t.news == nil)
    }

    @Test func aReloadKeepsTheOffer() async throws {
        let (p, _, at, write) = try await site(["plans": Self.html()])
        defer { p.terminate() }
        let own = Browser(persist: false), url = at + "plans", u = URL(string: url)!
        let t = Samesame.Tab(url: u)
        own.add(t, select: true)
        #expect(try await until(10) { own.historyStore.said(u, in: nil) != nil })
        visit(own, url, ago: 90_000)
        try write("plans", Self.html("$12"))
        t.reload()
        #expect(try await until(12) { t.news != nil })
        t.reload()
        #expect(try await until(5) { t.news == nil })
        #expect(try await until(12) { t.news?.list.first?.was == "$9 / month" })
        // The old words still there, only hidden: a switch between two prices, not a change.
        own.closeNews(t)
        visit(own, url, ago: 90_000)
        own.historyStore.keep(.init(lines: own.historyStore.said(u, in: nil)!.lines, at: .now - 90_000), of: u, in: nil)
        try write("plans", Self.html("$15", "<p hidden>$12 / month</p>"))
        t.reload()
        #expect(try await until(12) { own.historyStore.said(u, in: nil)!.lines.contains("$15") })
        try await Task.sleep(for: .seconds(3))
        #expect(t.news == nil)
    }

    @Test func aPageThatIsGoneIsRemembered() async throws {
        let (p, _, at, write) = try await site(["plans": Self.html(), "moved": Self.html()])
        defer { p.terminate() }
        let own = Browser(persist: false)
        for name in ["plans", "moved"] {
            let u = URL(string: at + name)!, t = Samesame.Tab(url: u)
            own.add(t, select: true)
            #expect(try await until(10) { own.historyStore.said(u, in: nil) != nil })
            visit(own, at + name, ago: 90_000)
            if name == "moved" { try write("moved", "to /nothing") }; try write("plans", "404<title>Oops</title><h1>Not found</h1>")
            t.reload()
            #expect(try await until(12) { t.copyHere != nil })
            // The site's page stays, and so does what history knows.
            #expect(t.copyHere?.shown == false && t.copyHere?.title == "Plans" && t.copyHere?.lines.contains("$9 / month") == true)
            #expect(own.historyStore.said(u, in: nil)!.at.timeIntervalSinceNow < -80_000)
            #expect(own.historyStore.recent().first { $0.url == u }?.title == "Plans")
            #expect(CopyView.text(t.copyHere!).string.contains("Storage for one person"))
        }
        // "Not found" with the whole page all the same: not gone.
        let u = URL(string: at + "plans")!, t = own.tabs[0]
        try write("plans", "404" + Self.html("$10"))
        t.load(u)
        #expect(try await until(12) { own.historyStore.said(u, in: nil)!.lines.contains("$10") })
        #expect(t.copyHere == nil)
        // An address that is no more.
        let gone = URL(string: "http://gone.invalid/page")!
        own.historyStore.record(gone, title: "Gone")
        own.historyStore.keep(.init(lines: plans, at: .now - 90_000), of: gone, in: nil)
        t.load(gone)
        #expect(try await until(15) { t.loadError != nil })
        #expect(t.loadError?.offline == true || t.loadError?.nowhere == true && t.copyHere?.title == "Gone")
    }

    @Test func watchedPagesTell() async throws {
        let (p, seen, at, write) = try await site(["plans": Self.html(), "never": ""])
        let deliver = Watching.deliver
        var told: [(String, String)] = []
        Watching.deliver = { told.append(($0.content.title, $0.content.body)) }
        Watching.pause = .milliseconds(100)
        defer { p.terminate(); (Watching.deliver, Watching.pause) = (deliver, .seconds(8)) }
        let own = Browser(persist: false), u = URL(string: at + "plans")!, t = Samesame.Tab(url: u)
        own.add(t, select: true)
        try await show(t, "Plans")
        Watching.start(t, own)
        func watch() -> Watch { own.watches[0] }
        func look() async { await Watching.look(watch().id, own) }
        #expect(try await until(20) { Watching.busy == nil && watch().said != nil })
        #expect(own.watches.count == 1 && told.isEmpty && watch().title == "Plans")
        let visits = own.historyStore.recent().map(\.count)

        try write("plans", Self.html(views: 77)) // counters and "ago"
        await look()
        #expect(told.isEmpty && watch().news == nil && own.tabs.count == 1)
        try write("plans", Self.html("$12"))
        await look()
        #expect(told.count == 1 && told.last?.0 == "Plans" && told.last?.1 == "“$9 / month” → “$12 / month”", "\(told)")
        await look()
        #expect(told.count == 1)
        #expect(own.historyStore.recent().map(\.count) == visits) // not a visit
        #expect(Watching.news(own).count == 1)

        // The click opens the page with the change on it.
        Watching.open(watch().id, own)
        #expect(try await until(12) { t.news?.painted == true })
        #expect(t.news?.list.map(\.was) == ["$9 / month"] && watch().news == nil && own.tabs.count == 1)

        // A page that is down, or asks to sign in, isn't a change. Said once, the third time.
        try write("plans", "404 nothing")
        for _ in 0..<4 { await look() }
        #expect(told.count == 2 && watch().trouble == .failed)
        try write("plans", "<form><input type=password></form>")
        await look()
        #expect(told.count == 2 && watch().trouble == .signIn && watch().news == nil)
        try write("plans", Self.html("$12"))
        await look()
        #expect(told.count == 2 && watch().trouble == nil && watch().on)
        // Clearing the history takes the text with it.
        own.clearHistory()
        #expect(watch().said == nil && watch().last == .distantPast)
        Watching.stop(watch().id, own)
        #expect(own.watches.isEmpty && seen.all.contains("/plans"))
    }

    @Test func watchedPartsAndNoise() async throws {
        let (p, seen, at, write) = try await site(["plans": Self.html()])
        let deliver = Watching.deliver
        var told: [String] = []
        Watching.deliver = { told.append($0.content.body) }
        Watching.pause = .milliseconds(100)
        defer { p.terminate(); (Watching.deliver, Watching.pause) = (deliver, .seconds(8)) }
        let own = Browser(persist: false), t = Samesame.Tab(url: URL(string: at + "plans")!)
        own.add(t, select: true)
        try await show(t, "Plans")
        func begin(_ part: Part?) async throws { Watching.start(t, own, part: part); #expect(try await until(20) { Watching.busy == nil && own.watches[0].last != .distantPast }) }
        func look() async { await Watching.look(own.watches[0].id, own) }

        // Chosen with the pointer.
        Watching.choosePart(t, own)
        #expect(try await until(10) { try await t.webView.evaluateJavaScript("window.__ssHide === true", in: nil, contentWorld: .defaultClient) as? Bool == true })
        _ = try await t.webView.evaluateJavaScript("for (const n of ['mousemove', 'click']) document.getElementById('p1').dispatchEvent(new MouseEvent(n, {bubbles: true, cancelable: true})); 1")
        #expect(try await until(20) { Watching.busy == nil && own.watches.first.map { $0.last != .distantPast } == true })
        #expect(own.watches[0].part == Part(path: "#p1", tag: "span") && own.watches[0].said == "$9")
        try write("plans", Self.html("$9", "<p>Something else entirely was added to this page today.</p>"))
        await look()
        #expect(told.isEmpty)
        try write("plans", Self.html("$11"))
        await look()
        #expect(told == ["“$9” → “$11”"])
        // The part is no longer there: that is said, not a change.
        try write("plans", Self.html().replacing("id=p1", with: ""))
        for _ in 0..<3 { await look() }
        #expect(told.count == 2 && own.watches[0].trouble == .missing && own.watches[0].news == "“$9” → “$11”", "\(told) \(own.watches[0])")

        // Different on every loading: said at once, and no more looks.
        try write("plans", Self.html("<script>document.write(Math.random())</script>"))
        try await begin(Part(path: "#p1", tag: "span"))
        #expect(own.watches.count == 1 && own.watches[0].trouble == .restless && !own.watches[0].on)
        // On a whole page only that place is left out.
        try await begin(nil)
        #expect(own.watches[0].trouble == nil && own.watches[0].on)
        told = []
        await look()
        #expect(told.isEmpty)
        try write("plans", Self.html("<script>document.write(Math.random())</script>").replacing("within 30 days", with: "within 3 days"))
        await look()
        #expect(told.count == 1 && told[0].contains("3 days"), "\(told)")
        // Nothing the page tries by itself reaches the user.
        let before = seen.all.count
        try write("plans", Self.html() + "<script>window.open('/popup'); alert(1); if (confirm(2) || prompt(3)) fetch('/said-yes'); location.href = 'mailto:a@example.org'; fetch('/state-' + document.visibilityState)</script>")
        await look()
        #expect(own.tabs.count == 1 && seen.all.dropFirst(before).contains("/state-hidden") && !seen.all.contains("/popup") && !seen.all.contains("/said-yes"))
        own.watches = []
    }
}
