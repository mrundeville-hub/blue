import SwiftUI
import Testing
@testable import Samesame

@MainActor @Test func theStarKeepsAPageInAFolder() {
    let b = Browser(persist: false), page = URL(string: "https://a.example/x")!
    b.importBookmarks([.init(folder: "Work 10", title: "One", url: URL(string: "https://one.example")!), .init(folder: "Work 9", title: "Two", url: URL(string: "https://two.example")!)])
    let t = Samesame.Tab(url: page, title: "A page", lazy: true)
    b.add(t, select: true)
    #expect(b.bookmarkFolders.map(\.name) == ["Bookmarks", "Work 9", "Work 10"] && b.bookmarkFolders.map(\.count) == [0, 1, 1])
    #expect(b.bookmarked(t) == nil)
    b.bookmark(t, in: "Work 9")
    #expect(b.bookmarked(t)?.folder == "Work 9" && b.bookmarked(t)?.title == "A page")
    b.bookmark(t, in: " Trips ") // a new folder, and the page is in one only
    #expect(b.bookmarks.filter { $0.url == page }.map(\.folder) == ["Trips"] && b.bookmarks.count == 3)
    b.bookmark(t, in: "  ")
    #expect(b.bookmarked(t)?.folder == "Trips")
    b.toggleBookmark() // ⇧⌘D takes it away wherever it is
    #expect(b.bookmarked(t) == nil && b.bookmarks.count == 2)
    let own = Samesame.Tab(url: Samesame.Tab.historyURL, lazy: true)
    b.bookmark(own, in: "Work 9")
    #expect(b.bookmarks.count == 2)
}

extension AgentReachTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SNAP"] != nil)) func snapBookmarkPanel() async throws {
        b.importBookmarks(["Work", "Recipes", "Trips"].enumerated().flatMap { i, f in (0...i * 3).map { .init(folder: f, title: "\($0)", url: URL(string: "https://\(f).example/\($0)")!) } })
        let t = Samesame.Tab(url: URL(string: "https://a.example/x")!, title: "A page", lazy: true)
        b.add(t, select: false)
        try await snap("star", CGSize(width: 260, height: 268), dark: true, BookmarkPanel(tab: t) {})
        b.bookmark(t, in: "Recipes")
        try await snap("star-kept", CGSize(width: 260, height: 300), dark: false, BookmarkPanel(tab: t) {})
    }
}
