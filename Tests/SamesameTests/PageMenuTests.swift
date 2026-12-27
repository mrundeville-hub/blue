import AppKit
import Testing
import WebKit
@testable import Samesame

/// The page's own menu, with what Blue adds. Never shown: WebKit's proposal is caught on its way.
/// Inside the agents' tests, which run one at a time: they share `Agent.browser`.
extension AgentReachTests { @MainActor @Suite(.serialized) struct PageMenuTests {
    final class Spy: NSObject, WKUIDelegate {
        let tab: Tab
        var menu: NSMenu?
        init(_ tab: Tab) { self.tab = tab }
        @objc(_webView:getContextMenuFromProposedMenu:forElement:userInfo:completionHandler:)
        func ask(_ v: WKWebView, _ m: NSMenu, _ e: NSObject, _ u: AnyObject?, _ done: @escaping @convention(block) (NSMenu?) -> Void) {
            tab.pageMenu(v, m, e, u) { _ in }
            menu = m
            done(nil)
        }
    }

    @Test func linksAndElements() async throws {
        let b = Browser(persist: false), t = Tab(url: nil), spy = Spy(t), host = "menu-test.example"
        defer { b.boosts[host] = nil; b.saveBoosts() }
        let w = NSWindow(contentRect: NSRect(x: -4000, y: 0, width: 800, height: 600), styleMask: [.borderless], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        defer { w.close() }
        b.add(t, select: true)
        let v = t.webView
        v.frame = w.contentView!.bounds
        w.contentView!.addSubview(v)
        w.orderFrontRegardless()
        v.loadHTMLString("<body style='margin:0'><a id=one href='/there?utm_source=x' style='display:block;height:100px'><b>Link words</b></a><p id=two style='height:100px;margin:0'>plain</p>", baseURL: URL(string: "https://\(host)/")!)
        for _ in 0..<100 where t.commits == 0 || v.isLoading { try await Task.sleep(for: .milliseconds(20)) }
        v.uiDelegate = spy

        func menu(_ y: Double) async throws -> NSMenu {
            spy.menu = nil
            let e = try #require(NSEvent.mouseEvent(with: .rightMouseDown, location: NSPoint(x: 10, y: 600 - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            v.rightMouseDown(with: e)
            for _ in 0..<100 where spy.menu == nil { try await Task.sleep(for: .milliseconds(20)) }
            let m = try #require(spy.menu)
            v.willOpenMenu(m, with: e)
            return m
        }
        func press(_ m: NSMenu, _ title: String) throws {
            let i = try #require(m.items.first { $0.title == title }, "\(title) in \(m.items.map(\.title))")
            NSApp.sendAction(try #require(i.action), to: i.target, from: i)
        }

        var m = try await menu(10)
        #expect(Array(m.items.prefix(4).map(\.title)) == ["Open Link in New Tab", "Open Link in Split View", "Open Link in Private Tab", "Open Link"])
        #expect(!m.items.contains { $0.title.contains("New Window") } && m.items.contains { $0.identifier?.rawValue == "WKMenuItemIdentifierInspectElement" })
        #expect(m.items.contains { $0.title.hasPrefix("Translate Page") })
        #expect(m.items.filter { $0.title.hasPrefix("Open") || $0.title.hasPrefix("Copy") || $0.title.hasPrefix("Hide") || $0.title.hasPrefix("Translate Page") }.allSatisfy { $0.image != nil })
        try press(m, "Open Link in New Tab")
        #expect(b.selectedID == t.id && b.tabs.count == 2 && b.tabs.contains { $0.url?.absoluteString == "https://\(host)/there" }) // without the marks
        try press(m, "Open Link in Private Tab")
        #expect(b.selected?.isPrivate == true)
        try press(m, "Open Link in Split View")
        #expect(b.partner(of: t)?.url?.path() == "/there" && b.partner(of: t)?.isPrivate == false)

        m = try await menu(110)
        #expect(!m.items.contains { $0.title.hasPrefix("Open Link") })
        Agent.browser = b
        try press(m, "Hide Element")
        for _ in 0..<100 where b.boosts[host] == nil { try await Task.sleep(for: .milliseconds(20)) }
        #expect(b.boosts[host]?.css == "#two { display: none !important; }")
        #expect(try await v.evaluateJavaScript("two.offsetHeight") as? Int == 0)
        // Hide Elements…, which picks many, shares the script.
        #expect(try await v.evaluateJavaScript(ElementHider.js + "; window.__ssHide", in: nil, contentWorld: .defaultClient) as? Bool == true)
    }

    /// A picture with these lines, on white; none for an empty one.
    static func picture(_ lines: [String], size: CGFloat = 28) -> CGImage {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 700, pixelsHigh: 240, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: 700, height: 240).fill()
        for (n, line) in lines.enumerated() { (line as NSString).draw(at: NSPoint(x: 30, y: 180 - CGFloat(n) * 50), withAttributes: [.font: NSFont.systemFont(ofSize: size), .foregroundColor: NSColor.black]) }
        NSGraphicsContext.restoreGraphicsState()
        return rep.cgImage!
    }

    @Test func wordsOfAPicture() async throws {
        let lines = ["Выставка Хокусая", "12 января, 19:00", "Rijksmuseum, Amsterdam"]
        #expect(try await PictureText.read(Self.picture(lines)) == lines.joined(separator: "\n"))
        #expect(try await PictureText.read(Self.picture([])) == "")
    }
} }
