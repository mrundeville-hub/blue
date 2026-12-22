import Foundation
import Testing
@testable import Samesame

private let base = URL(string: "https://blog.example/")!

@Test func rssAndAtom() throws {
    let rss = """
        <?xml version="1.0"?><rss version="2.0" xmlns:media="http://search.yahoo.com/mrss/"><channel><title>The &amp; Blog</title><image><title>Logo</title></image>
        <item><title><![CDATA[It&#8217;s <b>new</b>]]></title><link>https://blog.example/1</link><guid>g1</guid><media:content><title>Not this</title></media:content></item>
        <item><title>Второй</title><link>/2</link></item>
        <item><title>Bad</title><link>javascript:alert(1)</link></item></channel></rss>
        """
    let f = try #require(Feeds.parse(Data(rss.utf8), base))
    #expect(f.title == "The & Blog" && f.items.map(\.title) == ["It’s new", "Второй"])
    #expect(f.items.map(\.id) == ["g1", "https://blog.example/2"])
    let atom = """
        <feed xmlns="http://www.w3.org/2005/Atom"><title>Notes</title><entry><id>tag:1</id><title>v2</title><link rel="self" href="https://x.example/self"/><link rel="alternate" href="https://x.example/v2"/>
        <author><name>A</name></author></entry></feed>
        """
    #expect(Feeds.parse(Data(atom.utf8), base)?.items == [FeedItem(id: "tag:1", title: "v2", url: URL(string: "https://x.example/v2")!)])
    #expect(Feeds.parse(Data("<html><title>x</title></html>".utf8), base) == nil && Feeds.parse(Data(), base) == nil)
}

@Test func feedAddresses() {
    #expect(Feeds.address("blog.example")?.absoluteString == "https://blog.example")
    #expect(Feeds.address("file:///etc/passwd") == nil && Feeds.address("words") == nil)
    func s(_ u: String) -> String { Feeds.source(URL(string: u)!).absoluteString }
    #expect(s("https://github.com/a/b/pulls").hasPrefix("https://api.github.com/repos/a/b/pulls?"))
    #expect(s("https://github.com/a/b") == "https://github.com/a/b/releases.atom" && s("https://blog.example/x") == "https://blog.example/x")
    let html = "<head><LINK rel=stylesheet href=/a.css><link rel=\"alternate\" type=\"application/rss+xml\" title=\"T\" href=\"/feed?a=1&amp;b=2\"></head>"
    #expect(Feeds.discover(html, base)?.absoluteString == "https://blog.example/feed?a=1&b=2")
    #expect(Feeds.discover("<link rel=icon href=/i.png>", base) == nil)
}

@Test func issuesWithoutPullRequests() {
    let json = #"[{"title":"Bug","html_url":"https://github.com/a/b/issues/1"},{"title":"PR","html_url":"https://github.com/a/b/pull/2","pull_request":{}}]"#
    #expect(Feeds.github(Data(json.utf8))?.map(\.title) == ["Bug"])
    #expect(Feeds.github(Data(#"{"message":"Not Found"}"#.utf8)) == nil)
}

@MainActor @Test func liveFolderRemembersWhatWasRead() throws {
    let b = Browser(persist: false)
    let items = (1...3).map { FeedItem(id: "\($0)", title: "\($0)", url: URL(string: "https://blog.example/\($0)")!) }
    b.folders = [Folder(name: "News", feed: base, items: items)]
    b.open(items[1], in: b.folders[0].id)
    #expect(b.selected?.url == items[1].url && b.folders[0].items?.map(\.read) == [false, true, false])
    let merged = Feeds.merged(b.folders[0].items!, [FeedItem(id: "4", title: "4", url: base)] + items + [items[0]])
    #expect(merged.map(\.id) == ["4", "1", "2", "3"] && merged.map(\.read) == [false, false, true, false])
    // Folders saved before this still open.
    #expect(try JSONDecoder().decode(Folder.self, from: Data(#"{"id":"\#(UUID())","name":"Old","open":true}"#.utf8)).feed == nil)
}

/// The network, by hand: LIVE=1.
@Test(.enabled(if: ProcessInfo.processInfo.environment["LIVE"] != nil), arguments: ["https://webkit.org/blog/", "https://github.com/WebKit/WebKit/pulls", "https://github.com/WebKit/standards-positions/issues", "https://github.com/swiftlang/swift/releases"])
func realFeeds(_ address: String) async throws {
    let (feed, found) = try await Feeds.load(URL(string: address)!)
    print("FEED", found, feed.title, feed.items.count, feed.items.first?.title ?? "-")
    #expect(!feed.items.isEmpty)
}
