import Testing
import SwiftUI
@testable import Samesame

/// The pointer rests where the test puts it.
private final class Resting: NSWindow {
    var at = NSPoint.zero
    override var mouseLocationOutsideOfEventStream: NSPoint { at }
}

@Suite(.serialized) @MainActor struct TabRowTests {
    let b = Browser(persist: false)

    private func until(_ ok: () -> Bool) async throws -> Bool {
        for _ in 0..<60 { if ok() { return true }; try await Task.sleep(for: .milliseconds(50)) }
        return false
    }

    private func show(top: Bool) -> (Resting, NSView) {
        _ = NSApplication.shared
        for i in 0..<6 { b.add(Samesame.Tab(url: URL(string: "https://e\(i).example/")!, title: "Tab \(i)", lazy: true), select: false) }
        let w = Resting(contentRect: CGRect(x: -4000, y: 0, width: top ? 760 : 240, height: top ? 44 : 600), styleMask: .borderless, backing: .buffered, defer: false)
        let host = NSHostingView(rootView: Group { if top { TopTabs() } else { Sidebar() } }.environment(b))
        w.isReleasedWhenClosed = false
        w.contentView = host
        w.orderFrontRegardless()
        b.window = w
        return (w, host)
    }

    /// ✕ pressed again and again closes tab after tab, wherever in its square the pointer rests: a click past it opens the tab.
    @Test(arguments: [false, true], [-9.0, 0, 9]) func closesOneAfterAnother(top: Bool, off: Double) async throws {
        let (w, host) = show(top: top)
        defer { w.close() }
        func event(_ t: NSEvent.EventType) -> NSEvent { NSEvent.mouseEvent(with: t, location: w.at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: t == .mouseMoved ? 0 : 1, pressure: 0)! }
        try await Task.sleep(for: .milliseconds(300))
        let first = TopTabs.width(760 - 86 - 10 - 32, 6) // the row without the lights' place and Downloads
        w.at = top ? NSPoint(x: 86 + 2 * (first + 4) - 4 - 14, y: 18) : NSPoint(x: 240 - 8 - 4 - 12, y: 444)
        w.at.x += off
        w.at.y += off
        for area in host.trackingAreas { host.mouseEntered(with: NSEvent.enterExitEvent(with: .mouseEntered, location: w.at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, trackingNumber: unsafeBitCast(area, to: Int.self), userData: nil)!) }
        try await Task.sleep(for: .milliseconds(100))
        host.mouseMoved(with: event(.mouseMoved))
        #expect(try await until { b.pointed != nil })
        for left in [5, 4, 3] {
            try await Task.sleep(for: .milliseconds(100))
            for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] { w.sendEvent(event(t)) }
            #expect(try await until { b.today.count == left && b.pointed != nil }, "\(b.today.map(\.title))")
        }
        #expect(b.selectedID == nil)
    }

    /// Near an edge a tab goes between the rows, in the middle the two become one row; a third pushes nobody out.
    @Test func droppedOnATabOpensBeside() {
        #expect([0.1, 0.5, 0.9].map { DropOnTab.place($0, joins: true) } == [.before, .beside, .after])
        #expect([0.1, 0.45, 0.55].map { DropOnTab.place($0, joins: false) } == [.before, .before, .after])
        let t = (0..<5).map { Samesame.Tab(url: URL(string: "https://e\($0).example/")!, title: "\($0)", lazy: true) }
        for one in t.reversed() { b.add(one, select: false) }
        func rows() -> [String] { b.todayRows.map { r in r.tab.title + (b.rowPartner(r.tab).map { "|" + $0.title } ?? "") } }
        #expect(rows() == ["0", "1", "2", "3", "4"])
        b.drop([t[0].id], .beside, t[3])
        #expect(rows() == ["1", "2", "3|0", "4"] && b.selectedID == t[3].id)
        #expect(!b.canJoin(t[1].id, t[3]) && !b.canJoin(t[3].id, t[1]) && !b.canJoin(t[1].id, t[1]) && b.canJoin(t[1].id, t[2]))
        b.drop([t[1].id], .beside, t[3]) // full: it goes under them
        #expect(rows() == ["2", "3|0", "1", "4"])
        b.drop([t[2].id], .after, t[4])
        b.drop([t[4].id], .before, t[3])
        #expect(rows() == ["4", "3|0", "1", "2"])
        b.unsplit(t[3])
        #expect(rows() == ["4", "3", "0", "1", "2"])
        // On a pinned tab it is pinned too; a favorite only takes it in.
        b.setKind(t[1], .pinned)
        b.drop([t[2].id], .beside, t[1])
        #expect(t[2].kind == .pinned && b.rowPartner(t[1]) === t[2])
        b.setKind(t[4], .favorite)
        #expect(!b.canJoin(t[0].id, t[4]))
        let secret = Samesame.Tab(url: nil, lazy: true, isPrivate: true), pinned = Samesame.Tab(url: nil, lazy: true)
        for one in [secret, pinned] { b.add(one, select: false) }
        b.setKind(pinned, .pinned)
        #expect(!b.canJoin(secret.id, pinned) && b.canJoin(secret.id, t[0]))
    }
}
