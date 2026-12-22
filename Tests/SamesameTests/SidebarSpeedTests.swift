import SwiftUI
import Testing
import WebKit
@testable import Samesame

/// ⌘S and Focus Mode on a heavy page resize it once, at once. An animation there means a relayout per frame.
@MainActor @Test func sidebarToggleIsInstant() async throws {
    let b = Browser(persist: false)
    let t = Tab(url: nil, lazy: true)
    b.add(t, select: true)
    let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: 1400, height: 900), styleMask: .borderless, backing: .buffered, defer: false)
    window.contentView = NSHostingView(rootView: BrowserView().environment(b))
    window.orderBack(nil)
    defer { window.orderOut(nil) }
    let set = NSSelectorFromString("_setWindowOcclusionDetectionEnabled:")
    typealias Setter = @convention(c) (NSObject, Selector, Bool) -> Void
    t.webView.loadHTMLString("<body>" + String(repeating: "<div style='display:inline-flex;flex-wrap:wrap;width:33%'>Lorem ipsum dolor sit amet <b>consectetur</b> adipiscing elit</div>", count: 6000)
        + "<script>window.log=[];addEventListener('resize',()=>log.push([Date.now(),innerWidth]))</script>", baseURL: nil)
    let asked = ContinuousClock.now // beside the other tests the page can take its time
    while try await t.webView.evaluateJavaScript("typeof log == 'object' && document.readyState == 'complete'") as? Bool != true, ContinuousClock.now - asked < .seconds(15) { try await Task.sleep(for: .milliseconds(50)) }
    try await Task.sleep(for: .seconds(1))
    unsafeBitCast(t.webView.method(for: set), to: Setter.self)(t.webView, set, false)
    try await Task.sleep(for: .milliseconds(300))
    for name in ["hide", "show", "focus"] {
        _ = try await t.webView.evaluateJavaScript("log.length = 0")
        let start = Date.now.timeIntervalSince1970 * 1000
        if name == "focus" { b.focusMode = true } else { b.showSidebar = name == "show" }
        try await Task.sleep(for: .milliseconds(700))
        let log = try await t.webView.evaluateJavaScript("log") as? [[Double]] ?? []
        #expect((1...2).contains(log.count), "\(name): \(log.count) resizes")
        #expect((log.last?[0] ?? .infinity) - start < 250, "\(name)")
        print("SPEED \(name): \(log.count) resizes, \(Int((log.last?[0] ?? 0) - start)) ms")
    }
}
