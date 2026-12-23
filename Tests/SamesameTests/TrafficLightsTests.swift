import AppKit
import SwiftUI
import Testing
@testable import Samesame

@Observable @MainActor private final class Panel { var shown = true }
private struct Lights: View {
    let panel: Panel
    var body: some View { Color.clear.background(TrafficLights(hidden: !panel.shown)) }
}

/// Whatever makes AppKit lay the title bar out again, the window's buttons stay on the address bar's line.
@MainActor @Test func trafficLightsStayInPlace() async throws {
    let panel = Panel()
    let w = NSWindow(contentRect: NSRect(x: -4000, y: 0, width: 700, height: 400), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
    w.isReleasedWhenClosed = false
    (w.titlebarAppearsTransparent, w.titleVisibility) = (true, .hidden)
    w.contentView = NSHostingView(rootView: Lights(panel: panel))
    w.orderFrontRegardless()
    defer { w.orderOut(nil) }
    let close = try #require(w.standardWindowButton(.closeButton)), bar = try #require(close.superview?.superview)
    let buttons = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap { w.standardWindowButton($0) }
    /// Left edge, and from the top of the window to the middle.
    func places() -> [CGPoint] { buttons.map { b in let p = b.convert(NSPoint(x: 0, y: b.bounds.midY), to: nil); return CGPoint(x: p.x, y: w.frame.height - p.y) } }
    let right = [16, 39, 62].map { CGPoint(x: $0, y: TrafficLights.center) }
    /// Counted in turns, not in seconds: other tests can hold the main thread for longer than any time limit.
    func settled(_ ok: () -> Bool) async throws -> Bool {
        for _ in 0..<250 { w.layoutIfNeeded(); if ok() { return true }; try await Task.sleep(for: .milliseconds(20)) }
        return false
    }
    #expect(try await settled { places() == right }, "\(places())")
    var moved = 0
    let changes: [(String, () -> Void)] = [
        ("bar", { bar.frame = NSRect(x: 0, y: w.frame.height - 32, width: w.frame.width, height: 32) }),
        ("button", { close.setFrameOrigin(NSPoint(x: 9, y: 3)) }),
        ("hide", { panel.shown = false }), ("show", { panel.shown = true }), ("hide and title", { panel.shown = false; w.title = "Third" }), ("show again", { panel.shown = true }),
        ("zoom button", { buttons[2].setFrameOrigin(NSPoint(x: 55, y: 9)) }),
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
        let kept = { places() == right && buttons.allSatisfy { $0.isHidden != panel.shown } }
        #expect(try await settled(kept), "\(name): \(places())")
        try await Task.sleep(for: .milliseconds(60))
        #expect(kept(), "\(name), a moment later: \(places())")
    }
    #expect(moved < 60, "\(moved)") // AppKit and Blue don't push it back and forth
}
