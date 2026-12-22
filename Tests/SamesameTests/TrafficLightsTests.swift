import AppKit
import SwiftUI
import Testing
@testable import Samesame

/// Whatever makes AppKit lay the title bar out again, the window's buttons stay on the address bar's line.
@MainActor @Test func trafficLightsStayInPlace() async throws {
    let w = NSWindow(contentRect: NSRect(x: -4000, y: 0, width: 700, height: 400), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
    w.isReleasedWhenClosed = false
    (w.titlebarAppearsTransparent, w.titleVisibility) = (true, .hidden)
    w.contentView = NSHostingView(rootView: Color.clear.background(TrafficLights(hidden: false)))
    w.orderFrontRegardless()
    defer { w.orderOut(nil) }
    let close = try #require(w.standardWindowButton(.closeButton)), bar = try #require(close.superview?.superview)
    /// From the top of the window to the middle of the button.
    func center() -> CGFloat { w.frame.height - close.convert(NSPoint(x: 0, y: close.bounds.midY), to: nil).y }
    let start = ContinuousClock.now
    while center() != TrafficLights.center, ContinuousClock.now - start < .seconds(5) { try await Task.sleep(for: .milliseconds(20)) }
    #expect(center() == TrafficLights.center)
    var moved = 0
    let changes: [(String, () -> Void)] = [
        ("bar", { bar.frame = NSRect(x: 0, y: w.frame.height - 32, width: w.frame.width, height: 32) }),
        ("button", { close.setFrameOrigin(NSPoint(x: 9, y: 3)) }),
        ("movable", { w.isMovable = false }), ("movable again", { w.isMovable = true }),
        ("title", { w.title = "Another page" }), ("dark", { w.appearance = NSAppearance(named: .darkAqua) }),
        ("size", { w.setFrame(NSRect(x: -4000, y: 0, width: 800, height: 500), display: true) }),
        ("style", { w.styleMask.remove(.resizable) }), ("style again", { w.styleMask.insert(.resizable) }),
        ("edited", { w.isDocumentEdited = true }), ("title seen", { w.titleVisibility = .visible; w.titleVisibility = .hidden }),
        ("bar style", { w.titlebarAppearsTransparent = false; w.titlebarAppearsTransparent = true }),
        ("key", { NotificationCenter.default.post(name: NSWindow.didChangeScreenNotification, object: w); w.orderOut(nil); w.orderFrontRegardless() }),
    ]
    let o = NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: bar, queue: nil) { _ in MainActor.assumeIsolated { moved += 1 } }
    defer { NotificationCenter.default.removeObserver(o) }
    for (name, change) in changes {
        change()
        w.contentView?.superview?.needsLayout = true
        w.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(60))
        #expect(center() == TrafficLights.center && close.frame.minX == 16, "\(name): \(center())")
    }
    #expect(moved < 60, "\(moved)") // AppKit and Blue don't push it back and forth
}
