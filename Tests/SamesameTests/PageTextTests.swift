import Foundation
import Testing
import WebKit
@testable import Samesame

@MainActor @Test func pagesAreFoundByTheirWords() {
    let h = HistoryStore(path: ":memory:")
    func url(_ s: String) -> URL { URL(string: "https://example.org/\(s)")! }
    for s in ["lease", "bread", "old"] { h.record(url(s), title: s, now: s == "old" ? .now - 90_000 : .now) }
    h.keep("Подписан Договор аренды квартиры на год", of: url("lease"))
    h.keep("Rye bread: 500 g of flour, a café's own recipe", of: url("bread"))
    h.keep("Flour prices last year", of: url("old"))
    h.keep("never visited, so not kept: flour", of: url("nowhere"))
    func found(_ q: String) -> Set<String> { Set(h.find(q, limit: 10).map(\.visit.title)) }
    #expect(found("договора") == ["lease"] && found("КВАРТИРА аренда") == ["lease"] && found("договор flour") == [])
    #expect(found("flo") == ["bread", "old"] && found("cafe") == ["bread"])
    #expect(h.find("аренды", limit: 1).first?.place.contains("Договор аренды") == true)
    // Signs FTS5 reads as orders are only signs here.
    for q in ["", "a", "\"", "flour\" OR \"x", "NOT flour*", "text:flour", "(", "' ; DROP TABLE words"] { _ = h.find(q, limit: 5) }
    #expect(found("flour") == ["bread", "old"])
    // The words are replaced with the page, and go with its visit.
    h.keep("Now about butter", of: url("bread"))
    #expect(found("flour") == ["old"] && found("butter") == ["bread"])
    h.clear(since: .now - 3600)
    #expect(found("butter").isEmpty && found("договор").isEmpty && found("flour") == ["old"])
    h.delete([url("old")])
    h.record(url("new"), title: "new") // may get the row number of a page that is gone
    #expect(found("flour").isEmpty)
}

/// A page found by its words that is open already is that tab, not a second copy; in another profile, privately or as an agent's it isn't.
@MainActor @Test func foundWordsLeadToTheOpenTab() throws {
    let b = Browser(persist: false), page = URL(string: "https://example.org/wave")!
    b.historyStore.record(page, title: "Kanagawa")
    b.historyStore.keep("the use of Prussian blue revolutionised prints", of: page)
    func found() throws -> Suggestion { try #require(b.suggestions(for: "prussian").first { $0.url == page }) }
    #expect(try found().tab == nil)
    for t in [Tab(url: page, lazy: true, isPrivate: true), Tab(url: page, lazy: true)] { b.add(t, select: false); if !t.isPrivate { t.agent = true } }
    #expect(try found().tab == nil)
    let open = Tab(url: page, lazy: true)
    b.add(open, select: false)
    #expect(try found().tab === open && found().place?.contains("Prussian") == true)
    b.commandBar = .edit // an address typed over this page's goes here
    #expect(try found().tab == nil)
    b.commandBar = nil
    b.newTabProfile = UUID()
    #expect(try found().tab == nil)
}

@Test func deletedWordsLeaveTheFile() async throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appending(path: "h.db")
    func bytes() throws -> Data { try ["", "-wal"].reduce(Data()) { $0 + ((try? Data(contentsOf: URL(filePath: file.path + $1))) ?? Data()) } }
    let h = await HistoryStore(path: file.path), page = URL(string: "https://example.org/")!
    await h.record(page, title: "t")
    await h.keep("quetzalcoatlus nests here", of: page)
    #expect(try bytes().contains(Data("quetzalcoatlus".utf8)))
    await h.clear()
    #expect(try !bytes().contains(Data("quetzalcoatlus".utf8)))
}

@MainActor extension AgentReachTests {
    @Test func wordsAreKeptOnlyWhereTheyMayBe() async throws {
        let own = Browser(persist: false)
        func open(_ html: String, _ address: String, change: (Samesame.Tab) -> Void = { _ in }) async throws {
            let t = Tab(url: URL(string: address)!, lazy: true)
            change(t)
            own.add(t, select: false)
            t.webView.loadHTMLString(html, baseURL: URL(string: address))
            #expect(try await until(5) { !t.webView.isLoading && t.webView.url?.absoluteString == address })
        }
        let words = "<p>zebra crossing</p>"
        try await open("<nav>menu</nav>" + words, "https://zoo.example.org/a")
        try await open(words + "<input type=password>", "https://zoo.example.org/signin")
        try await open(words, "https://www.chase.com/a")
        try await open(words, "https://www.google.com/search?q=zebra")
        try await open(words, "https://zoo.example.org/agent") { $0.agent = true }
        #expect(try await until(8) { !own.historyStore.find("zebra", limit: 9).isEmpty })
        try await Task.sleep(for: .seconds(1))
        #expect(own.historyStore.find("zebra", limit: 9).map(\.visit.url.absoluteString) == ["https://zoo.example.org/a"])
        #expect(own.suggestions(for: "crossing").map(\.place) == ["menu zebra crossing"])
        #expect(own.suggestions(for: "crossing.com").isEmpty)
    }
}
