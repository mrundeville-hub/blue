import Foundation
import Testing
@testable import Samesame

@MainActor @Test func linksNestUnderTheirPage() {
    let b = Browser(persist: false)
    func tab(_ name: String, under: Tab? = nil) -> Tab {
        let t = Tab(url: URL(string: "https://\(name).com")!, lazy: true)
        t.parent = under?.id
        b.add(t, select: false)
        return t
    }
    func shown() -> [String] { b.todayRows.map { String(repeating: "-", count: $0.depth) + $0.tab.url!.host()!.prefix(1) } }
    let z = tab("z"), a = tab("a")
    let c = tab("c", under: a), d = tab("d", under: a), e = tab("e", under: c)
    #expect(shown() == ["a", "-c", "--e", "-d", "z"] && b.today.map(\.id) == [a, c, e, d, z].map(\.id))

    // Folded away, but the tab on screen stays in sight.
    a.collapsed = true
    #expect(shown() == ["a", "z"] && b.todayRows[0].inside == 3)
    b.selectedID = e.id
    #expect(shown() == ["a", "-e", "z"])
    a.collapsed = false

    // Dropped before a tab, it stands beside it; never under itself.
    b.move(a.id, before: e.id, kind: .today)
    #expect(shown() == ["a", "-c", "--e", "-d", "z"])
    b.move(z.id, before: d.id, kind: .today)
    #expect(shown() == ["a", "-c", "--e", "-z", "-d"])
    b.selectedID = d.id
    b.moveSelected(by: -1)
    #expect(shown() == ["a", "-c", "--e", "-d", "-z"])

    // Closing or pinning the page above lifts the rest.
    b.shut(c)
    #expect(shown().contains("-e") && b.today.count == 4)
    b.setKind(a, .pinned)
    #expect(Set(shown()) == ["e", "d", "z"])

    // A loop loses nothing.
    (d.parent, z.parent) = (z.id, d.id)
    #expect(b.today.count == 3)
    b.flatten()
    #expect(shown().allSatisfy { !$0.hasPrefix("-") } && b.today.count == 3)
}

@Test func topTabsShareTheRow() {
    #expect(TopTabs.width(1000, 2) == 200 && TopTabs.width(1000, 8) < 130 && TopTabs.width(1000, 60) == 84)
}
