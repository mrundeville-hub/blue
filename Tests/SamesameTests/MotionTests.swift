import AppKit
import SwiftUI
import Testing
import WebKit
@testable import Samesame

/// The pointer rests where the test puts it.
private final class Resting: NSWindow {
    var at = NSPoint(x: 700, y: 300)
    override var mouseLocationOutsideOfEventStream: NSPoint { at }
    override var occlusionState: NSWindow.OcclusionState { .visible }
}

@MainActor extension AgentReachTests {
    private func shown(_ size: CGSize = CGSize(width: 1000, height: 640)) async throws -> (Resting, NSView, Samesame.Tab) {
        let (t, _) = try await open("<body style='background:#e4572e'><h1>A page</h1>")
        t.agent = false
        b.selectedID = t.id
        let w = Resting(contentRect: CGRect(origin: CGPoint(x: -4000, y: 0), size: size), styleMask: .borderless, backing: .buffered, defer: false), host = NSHostingView(rootView: BrowserView().environment(b))
        w.isReleasedWhenClosed = false
        w.contentView = host
        w.orderFrontRegardless()
        b.window = w
        #expect(try await until { t.webView.window === w && !b.contentFrame.isEmpty })
        return (w, host, t)
    }

    private func event(_ type: NSEvent.EventType, _ w: NSWindow, _ at: NSPoint, _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: at, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: type == .mouseMoved ? 0 : 1, pressure: 0)!
    }

    /// Only from a page the user sees, and only when animations are switched on.
    @Test func downloadsFlyToTheirButton() async throws {
        let (w, _, t) = try await shown()
        defer { UserDefaults.standard.removeObject(forKey: Prefs.animations); b.window = nil; w.close() }
        b.fly(from: t)
        #expect(b.flights.isEmpty)
        UserDefaults.standard.set(true, forKey: Prefs.animations)
        t.agent = true
        b.fly(from: t)
        #expect(b.flights.isEmpty)
        t.agent = false
        b.fly(from: t)
        #expect(b.flights.map(\.from) == [CGPoint(x: 700, y: 340)])
        #expect(try await until { b.flights.isEmpty })
    }

    /// "Open as Tab": the page takes the size it will have at once, and the tab opens when the card has come to its place.
    @Test(arguments: [false, true]) func peekGrowsIntoATab(on: Bool) async throws {
        let (w, _, _) = try await shown()
        defer { UserDefaults.standard.removeObject(forKey: Prefs.animations); b.window = nil; w.close() }
        UserDefaults.standard.set(on, forKey: Prefs.animations)
        let peek = Samesame.Tab(url: nil)
        b.openPeek(peek)
        peek.webView.loadHTMLString("<body style='margin:0;background:#fff'><div style='height:200px;background:#087f5b'>", baseURL: URL(string: "https://green-top.example/"))
        #expect(try await until { peek.webView.window === w })
        #expect(try await until { (peek.themeColor?.greenComponent ?? 0) > 0.4 && peek.themeColor!.redComponent < 0.2 }) // the bar it grows has the page's colour already
        try await Task.sleep(for: .milliseconds(400))
        let small = peek.webView.bounds.size, card = PeekView.card(in: b.contentFrame.size).offsetBy(dx: b.contentFrame.minX, dy: b.contentFrame.minY)
        let button = NSPoint(x: card.maxX - 7 - 34 * 2 - 15, y: 640 - card.minY - 20)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] { w.sendEvent(event(type, w, button)) }
        if on {
            try await Task.sleep(for: .milliseconds(80))
            #expect(b.peek === peek && peek.webView.bounds.size != small)
        }
        let grown = peek.webView.bounds.size
        #expect(try await until { b.peek == nil && b.selectedID == peek.id })
        try await Task.sleep(for: .milliseconds(200))
        #expect(peek.webView.window === w && peek.webView.bounds.width == b.contentFrame.width)
        if on { #expect(peek.webView.bounds.size == grown) }
    }

    /// The card belongs to its tab: it lies over the page and not the sidebar, waits while another tab is on screen, and goes with its own.
    @Test func peekStaysWithItsTab() async throws {
        let (w, _, t) = try await shown()
        defer { b.window = nil; w.close() }
        let peek = Samesame.Tab(url: nil), other = Samesame.Tab(url: nil)
        b.openPeek(peek)
        #expect(try await until { peek.webView.window === w })
        try await Task.sleep(for: .milliseconds(400))
        let place = peek.webView.convert(peek.webView.bounds, to: nil)
        #expect(place.minX > b.contentFrame.minX + 50 && place.maxX < b.contentFrame.maxX - 50 && place.minY < 20)
        b.add(other, select: true)
        #expect(b.peek == nil && b.store.peeks[t.id] === peek)
        #expect(try await until { peek.webView.window == nil })
        b.selectedID = t.id
        #expect(b.peek === peek)
        #expect(try await until { peek.webView.window === w })
        b.closeTabOrWindow() // ⌘W: what is in front
        #expect(b.peek == nil && b.tabs.contains { $0 === t })
        b.openPeek(peek)
        b.shut(t)
        #expect(b.store.peeks.isEmpty)
    }

    /// "Open in Split View": the page goes on beside the one it was opened from.
    @Test func peekOpensBeside() async throws {
        let (w, _, t) = try await shown(CGSize(width: 1200, height: 640))
        defer { b.window = nil; w.close() }
        let peek = Samesame.Tab(url: nil)
        b.openPeek(peek)
        #expect(try await until { peek.webView.window === w })
        b.peekBeside()
        #expect(b.peek == nil && b.panes(t).map(\.id) == [t.id, peek.id] && b.selectedID == peek.id)
        #expect(try await until { peek.webView.window === w && t.webView.window === w })
    }

    /// A tab pressed in the sidebar has its page's picture ready for a drag; let go, it keeps nothing.
    @Test func pressedTabHasItsPicture() async throws {
        let (w, host, t) = try await shown()
        defer { Press.shared.letGo(); b.window = nil; w.close() }
        for y in stride(from: 100.0, to: 180, by: 10) where b.pointed != t.id {
            w.at = NSPoint(x: 90, y: 640 - y)
            for area in host.trackingAreas { host.mouseEntered(with: NSEvent.enterExitEvent(with: .mouseEntered, location: w.at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, trackingNumber: unsafeBitCast(area, to: Int.self), userData: nil)!) }
            host.mouseMoved(with: event(.mouseMoved, w, w.at))
            try await Task.sleep(for: .milliseconds(60))
        }
        #expect(b.pointed == t.id)
        let press = Press.shared
        press.take(event(.leftMouseDown, w, w.at, .control)) // that is the menu
        #expect(!press.down)
        press.take(event(.leftMouseDown, w, w.at))
        #expect(try await until { press.picture(of: t) != nil })
        press.take(event(.leftMouseDragged, w, NSPoint(x: w.at.x + 2, y: w.at.y)))
        #expect(press.down)
        press.take(event(.leftMouseDragged, w, NSPoint(x: w.at.x + 9, y: w.at.y)))
        #expect(!press.down && press.picture(of: t) != nil)
        press.take(event(.leftMouseUp, w, w.at))
        #expect(press.picture == nil)
        // What is hidden stays hidden.
        let (other, _) = try await open("<h1>Another page</h1>")
        other.agent = false
        b.store.hidesByHand = true
        defer { b.store.hidesByHand = false }
        press.hold(other, b)
        try await Task.sleep(for: .milliseconds(200))
        #expect(b.hides(other) && press.picture == nil)
        b.store.hidesByHand = false
        press.hold(other, b)
        #expect(try await until { press.picture(of: other) != nil })
    }
}
