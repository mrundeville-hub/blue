import Testing
import SwiftUI
@testable import Samesame

/// The pointer rests where the test puts it.
private final class Resting: NSWindow {
    var at = NSPoint.zero
    override var mouseLocationOutsideOfEventStream: NSPoint { at }
}

/// A tab in the air, without the user's pointer.
@MainActor private final class InTheAir: NSObject, NSDraggingInfo {
    let draggingDestinationWindow: NSWindow?, draggingPasteboard = NSPasteboard(name: .drag)
    var draggingLocation = NSPoint.zero
    @MainActor init(_ tab: Samesame.Tab, _ window: NSWindow) {
        draggingDestinationWindow = window
        draggingPasteboard.clearContents()
        draggingPasteboard.setString(tab.id.uuidString, forType: .string)
    }
    let draggingSourceOperationMask = NSDragOperation.every, draggedImageLocation = NSPoint.zero, draggedImage: NSImage? = nil, draggingSource: Any? = nil, draggingSequenceNumber = 1
    var draggingFormation = NSDraggingFormation.default, animatesToDestination = false, numberOfValidItemsForDrop = 1
    let springLoadingHighlight = NSSpringLoadingHighlight.none
    func slideDraggedImage(to screenPoint: NSPoint) {}
    func resetSpringLoading() {}
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any], using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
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
        w.at = top ? NSPoint(x: 86 + 2 * (first + 4) - 4 - 14, y: 18) : NSPoint(x: 240 - 8 - 4 - 12, y: 457)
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

    /// Every name in a split's row opens its own tab, and the ✕ over the last of them closes the row.
    @Test(arguments: [false, true]) func splitRowIsClicked(top: Bool) async throws {
        let (w, host) = show(top: top), t = b.ordered
        defer { w.close() }
        b.split(t[0], with: t[1], left: false)
        b.split(t[1], with: t[2], left: false)
        b.selectedID = t[5].id
        try await Task.sleep(for: .milliseconds(300))
        func event(_ type: NSEvent.EventType) -> NSEvent { NSEvent.mouseEvent(with: type, location: w.at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: type == .mouseMoved ? 0 : 1, pressure: 0)! }
        func rest(_ x: CGFloat, _ y: CGFloat) async throws {
            w.at = NSPoint(x: x, y: y)
            for area in host.trackingAreas { host.mouseEntered(with: NSEvent.enterExitEvent(with: .mouseEntered, location: w.at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, trackingNumber: unsafeBitCast(area, to: Int.self), userData: nil)!) }
            host.mouseMoved(with: event(.mouseMoved))
            try await Task.sleep(for: .milliseconds(60))
        }
        func click() { for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] { w.sendEvent(event(type)) } }
        var found: [Samesame.Tab.ID: NSPoint] = [:]
        for y in top ? [18.0] : stride(from: 520.0, to: 440, by: -16).map(\.self) {
            for x in stride(from: top ? 92.0 : 14, to: top ? 260 : 180, by: 12) where found.count < 3 {
                try await rest(x, y)
                if let p = b.pointed, t[0...2].contains(where: { $0.id == p }), found[p] == nil { found[p] = NSPoint(x: x + 4, y: y) }
            }
        }
        if ProcessInfo.processInfo.environment["SNAP"] != nil { w.appearance = NSAppearance(named: .aqua); try await rest(top ? 200 : 100, top ? 18 : 488) }
        if ProcessInfo.processInfo.environment["SNAP"] != nil, let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])!.write(to: URL(filePath: "/tmp/snap-hover-\(top).png"))
        }
        #expect(found.count == 3, "\(found.values)")
        for one in t[0...2] {
            let p = try #require(found[one.id])
            try await rest(p.x, p.y)
            click()
            #expect(try await until { b.selectedID == one.id })
        }
        guard !top else { return }
        try await rest(240 - 8 - 4 - 12, found[t[2].id]!.y)
        click()
        #expect(try await until { b.today.count == 3 }, "\(b.today.map(\.title))")
    }

    /// Let go over the middle of a tab at once, a tab goes above or below it; held there for a moment, it opens beside.
    @Test func opensBesideOnlyAfterAMoment() async throws {
        let (w, host) = show(top: false)
        defer { w.close() }
        try await Task.sleep(for: .milliseconds(300))
        func all(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(all) }
        func rows() -> [String] { b.todayRows.map { r in b.row(r.tab).map(\.title).joined(separator: "|") } }
        func drag(_ tab: Int, over row: Int, at part: CGFloat, _ wait: Int, snap: String? = nil, drop: Bool = true) async throws {
            let places = all(host).filter { !$0.registeredDraggedTypes.isEmpty && $0.bounds.height == Look().rowHeight }.sorted { $0.convert($0.bounds, to: nil).minY > $1.convert($1.bounds, to: nil).minY }
            let air = InTheAir(b.todayRows[tab].tab, w), at = places[row].convert(places[row].bounds, to: nil)
            air.draggingLocation = NSPoint(x: at.midX, y: at.maxY - at.height * part)
            _ = places[row].draggingEntered(air)
            try await Task.sleep(for: .milliseconds(wait))
            _ = places[row].draggingUpdated(air)
            if let snap, ProcessInfo.processInfo.environment["SNAP"] != nil, let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                try await Task.sleep(for: .milliseconds(50))
                host.cacheDisplay(in: host.bounds, to: rep)
                try rep.representation(using: .png, properties: [:])!.write(to: URL(filePath: "/tmp/snap-\(snap).png"))
            }
            if drop { _ = places[row].prepareForDragOperation(air); _ = places[row].performDragOperation(air) } else { places[row].draggingExited(air) }
            try await Task.sleep(for: .milliseconds(300))
        }
        #expect(rows() == ["Tab 5", "Tab 4", "Tab 3", "Tab 2", "Tab 1", "Tab 0"])
        try await drag(0, over: 3, at: 0.4, 60, snap: "drop-above")
        #expect(rows() == ["Tab 4", "Tab 3", "Tab 5", "Tab 2", "Tab 1", "Tab 0"])
        try await drag(0, over: 3, at: 0.6, 60, snap: "drop-below")
        #expect(rows() == ["Tab 3", "Tab 5", "Tab 2", "Tab 4", "Tab 1", "Tab 0"])
        try await drag(0, over: 3, at: 0.05, 700) // held, but at the edge
        #expect(rows() == ["Tab 5", "Tab 2", "Tab 3", "Tab 4", "Tab 1", "Tab 0"])
        try await drag(0, over: 3, at: 0.5, 700, drop: false) // held and carried away
        #expect(rows() == ["Tab 5", "Tab 2", "Tab 3", "Tab 4", "Tab 1", "Tab 0"])
        try await drag(0, over: 3, at: 0.5, 700, snap: "drop-beside")
        #expect(rows() == ["Tab 2", "Tab 3", "Tab 4|Tab 5", "Tab 1", "Tab 0"])
    }

    /// A tab goes between the rows; held a moment in the middle, the two become one row; a third joins them, a fourth pushes nobody out.
    @Test func droppedOnATabOpensBeside() {
        #expect([0.1, 0.5, 0.9].map { DropOnTab.place($0, joins: true) } == [.before, .beside, .after] && [0.1, 0.5, 0.9].map(DropOnTab.waits) == [false, true, false])
        #expect([0.1, 0.45, 0.55].map { DropOnTab.place($0, joins: false) } == [.before, .before, .after])
        let t = (0..<5).map { Samesame.Tab(url: URL(string: "https://e\($0).example/")!, title: "\($0)", lazy: true) }
        for one in t.reversed() { b.add(one, select: false) }
        func rows() -> [String] { b.todayRows.map { r in b.row(r.tab).map(\.title).joined(separator: "|") } }
        #expect(rows() == ["0", "1", "2", "3", "4"])
        b.drop([t[0].id], .beside, t[3])
        #expect(rows() == ["1", "2", "3|0", "4"] && b.selectedID == t[3].id)
        #expect(b.canJoin(t[1].id, t[3]) && !b.canJoin(t[3].id, t[1]) && !b.canJoin(t[1].id, t[1]) && b.canJoin(t[1].id, t[2]))
        b.drop([t[1].id], .beside, t[3])
        #expect(rows() == ["2", "3|0|1", "4"] && !b.canJoin(t[2].id, t[3]))
        b.drop([t[2].id], .beside, t[3]) // full: it goes under them
        #expect(rows() == ["3|0|1", "2", "4"])
        b.detach(t[1])
        b.drop([t[1].id], .after, t[3])
        #expect(rows() == ["3|0", "1", "2", "4"])
        b.drop([t[2].id], .after, t[4])
        b.drop([t[4].id], .before, t[3])
        #expect(rows() == ["4", "3|0", "1", "2"])
        b.unsplit(t[3])
        #expect(rows() == ["4", "3", "0", "1", "2"])
        // On a pinned tab it is pinned too; a favorite only takes it in.
        b.setKind(t[1], .pinned)
        b.drop([t[2].id], .beside, t[1])
        #expect(t[2].kind == .pinned && b.row(t[1]).last === t[2])
        b.setKind(t[4], .favorite)
        #expect(!b.canJoin(t[0].id, t[4]))
        let secret = Samesame.Tab(url: nil, lazy: true, isPrivate: true), pinned = Samesame.Tab(url: nil, lazy: true)
        for one in [secret, pinned] { b.add(one, select: false) }
        b.setKind(pinned, .pinned)
        #expect(!b.canJoin(secret.id, pinned) && b.canJoin(secret.id, t[0]))
    }
}

@MainActor extension AgentReachTests {
    /// ⌥-click: the link opens beside its page, the next one in the same place; what the user put there isn't lost.
    @Test func linkOpensBeside() async throws {
        let t = try await load("<body style='margin:0'><a href='https://one.example/a' style='display:block;height:100px'>one</a><a href='https://two.example/b' style='display:block;height:100px'>two</a>", "https://text.example/")
        let w = NSWindow(contentRect: CGRect(x: -4000, y: 0, width: 900, height: 400), styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        defer { w.close() }
        t.webView.removeFromSuperview()
        t.webView.frame = w.contentView!.bounds
        w.contentView!.addSubview(t.webView)
        w.orderFrontRegardless()
        try await Task.sleep(for: .milliseconds(300))
        func click(_ y: CGFloat, _ flags: NSEvent.ModifierFlags) throws {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                w.sendEvent(try #require(NSEvent.mouseEvent(with: type, location: NSPoint(x: 20, y: 400 - y), modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
            }
        }
        let before = b.tabs.count
        try click(50, .option)
        #expect(try await until { b.partner(of: t)?.url?.host() == "one.example" })
        let right = try #require(b.partner(of: t))
        #expect(b.row(t).map(\.id) == [t.id, right.id] && b.selectedID == t.id && t.url?.host() == "text.example")
        try click(150, .option)
        #expect(try await until { right.url?.host() == "two.example" })
        #expect(b.tabs.count == before + 1 && b.partner(of: t) === right)
        // The user's own pair: a third pane.
        right.besideOf = nil
        try click(50, .option)
        #expect(try await until { b.panes(t).count == 3 })
        #expect(b.panes(t).map { $0.url?.host() } == ["text.example", "one.example", "two.example"] && b.tabs.count == before + 2)
        // Switched off, or with ⌥ given to Peek, it is a link like any other.
        UserDefaults.standard.set("option", forKey: Prefs.peekKey)
        defer { UserDefaults.standard.removeObject(forKey: Prefs.peekKey); UserDefaults.standard.removeObject(forKey: Prefs.linksBeside) }
        #expect(!Prefs.opensBeside(.option))
        UserDefaults.standard.removeObject(forKey: Prefs.peekKey)
        #expect(Prefs.opensBeside(.option) && !Prefs.opensBeside([.option, .shift]) && !Prefs.opensBeside([]))
        UserDefaults.standard.set(false, forKey: Prefs.linksBeside)
        #expect(!Prefs.opensBeside(.option))
    }
}
