import SwiftUI
import Testing
@testable import Samesame

/// What another tab opened draws again: the sidebar's rows ask only about themselves.
@MainActor @Test func rowsKnowWhichTabIsOpen() {
    let b = Browser(persist: false)
    let t = (0..<4).map { Samesame.Tab(url: URL(string: "https://s\($0).com")!, lazy: true) }
    for x in t { b.add(x, select: false) }
    b.selectedID = t[0].id
    #expect(t.map(b.isActive) == [true, false, false, false])
    b.split(t[0], with: t[2])
    #expect(t.map(b.isActive) == [true, false, true, false])
    b.selectedID = t[2].id
    #expect(t.map(b.isActive) == [true, false, true, false])
    b.unsplit(t[0])
    #expect(t.map(b.isActive) == [false, false, true, false])
    t[3].splitWith = t[2].id // only one side linked
    #expect(b.isActive(t[3]))
}

/// The kept answer goes as soon as the history changes: a deleted page isn't offered again.
@MainActor @Test func frequentSitesFollowTheHistory() {
    let h = HistoryStore(path: ":memory:"), one = URL(string: "https://one.com/")!, two = URL(string: "https://two.com/")!
    h.record(one, title: "One")
    #expect(h.frequent().map(\.url) == [one] && h.frequent().map(\.url) == [one])
    h.record(two, title: "Two"); h.record(two, title: "Two")
    #expect(h.frequent().map(\.url) == [two, one])
    #expect(h.frequent(limit: 1).map(\.url) == [two])
    h.delete([two])
    #expect(h.frequent().map(\.url) == [one])
    #expect(h.frequent(since: .now + 7200).isEmpty)
    h.clear()
    #expect(h.frequent().isEmpty)
}

/// Getting the command bar ready ahead changes nothing one can see.
@MainActor @Test func theBarWarmsUpUnseen() {
    let b = Browser(persist: false)
    b.add(Samesame.Tab(url: URL(string: "https://one.com")!, lazy: true), select: true)
    let key = NSApp?.keyWindow, seen = NSApp?.windows.filter(\.isVisible).count
    CommandBar.warmUp(b)
    #expect(b.commandBar == nil && NSApp?.keyWindow === key && NSApp?.windows.filter(\.isVisible).count == seen)
}
