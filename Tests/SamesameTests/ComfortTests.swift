import SwiftUI
import Testing
import WebKit
@testable import Samesame

/// A drag from the sidebar, as the page sees it.
final class SidebarDrag: NSObject, NSDraggingInfo {
    let draggingPasteboard = NSPasteboard(name: .init("samesame.test." + UUID().uuidString))
    @MainActor init(_ text: String) { super.init(); draggingPasteboard.clearContents(); draggingPasteboard.setString(text, forType: .string) }
    var draggingDestinationWindow: NSWindow? { nil }
    var draggingSourceOperationMask: NSDragOperation { .copy }
    var draggingLocation: NSPoint { .zero }
    var draggedImageLocation: NSPoint { .zero }
    var draggedImage: NSImage? { nil }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 1 }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    var draggingFormation: NSDraggingFormation = .none
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any], using block: @escaping (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func resetSpringLoading() {}
}

@MainActor @Test func downloadRulesPickTheFolder() {
    let here = URL.temporaryDirectory.path(percentEncoded: false)
    let rules = [DownloadRule(what: ".pdf, epub", folder: here), DownloadRule(what: "figma.com", folder: "/nowhere/at/all"), DownloadRule(what: "*.example.org", folder: here)]
    func goes(_ file: String, _ host: String?) -> Bool { DownloadRule.folder(for: file, from: [host], in: rules) != nil }
    #expect(goes("Report.PDF", nil) && goes("a.epub", "x.com") && goes("a.zip", "cdn.example.org") && goes("a.zip", "example.org"))
    #expect(!goes("pdf", nil) && !goes("a.zip", "notexample.org") && !goes("a.pdfx", nil))
    #expect(!goes("a.fig", "www.figma.com")) // its folder is gone
}

@MainActor @Test func historyOfTheLastHour() {
    let h = HistoryStore(path: ":memory:")
    for (path, ago) in [("now", 60.0), ("morning", 7200), ("old", 200_000)] { h.record(URL(string: "https://example.org/\(path)")!, title: path, now: .now - ago) }
    h.clear(since: .now - 3600)
    #expect(h.recent().map(\.title) == ["morning", "old"])
    h.clear(since: .now - 86400)
    #expect(h.recent().map(\.title) == ["old"])
    h.clear()
    #expect(h.count == 0)
}

@MainActor extension AgentReachTests {
    @Test func cookieBannersAreRefused() async throws {
        let click = "onclick=\"window.said = this.textContent; this.closest('.b').remove()\""
        func said(_ html: String) async throws -> String? {
            let t = try await load(html, "https://shop.example.org/")
            _ = try await until(2) { try await t.webView.evaluateJavaScript("window.said", in: nil, contentWorld: .page) as? String != nil }
            defer { b.shut(t, remove: true) }
            return try await t.webView.evaluateJavaScript("window.said", in: nil, contentWorld: .page) as? String
        }
        // By its maker's button, whatever it says.
        #expect(try await said("<div class=b><button \(click)>Accept</button><button id=onetrust-reject-all-handler \(click)>No, thanks</button></div>") == "No, thanks")
        // By its words, in Russian too.
        #expect(try await said("<div class=b style='position:fixed;bottom:0'>Мы используем файлы cookie.<button \(click)>Принять все</button><button \(click)>Только необходимые</button></div>") == "Только необходимые")
        #expect(try await said("<div class='b' role=dialog>We use cookies<button \(click)>Accept all</button><button \(click)>Reject  all</button></div>") == "Reject  all")
        // No way to refuse, or not about cookies: hands off.
        async let only = said("<div class='b' role=dialog>We use cookies<button \(click)>Accept all</button><button \(click)>Settings</button></div>")
        async let invitation = said("<div class='b' role=dialog>Anna invites you to a meeting<button \(click)>Decline</button></div>")
        async let article = said("<p>All about cookies: how to bake them</p><main class=b><button \(click)>Reject</button></main>")
        #expect(try await [only, invitation, article] == [nil, nil, nil])
        UserDefaults.standard.set(false, forKey: CookieBanners.key)
        defer { UserDefaults.standard.removeObject(forKey: CookieBanners.key); Web.reinstall() }
        #expect(CookieBanners.script == nil)
    }

    @Test func readsAloud() async throws {
        let reading = ReadAloud.shared
        reading.volume = 0
        Reader.library = try String(contentsOf: URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Resources/readability.js"), encoding: .utf8) // no app bundle here
        defer { reading.stop(); reading.volume = 1 }
        let long = String(repeating: "The harbour was quiet that morning and the boats had not gone out. ", count: 6)
        let t = try await load("<title>Harbour</title><nav>Menu Shop Login</nav><article><h1>Harbour</h1><p>One.[12]</p><p>\(long)</p><ul><li>Two.</li></ul></article>")
        ReadAloud.toggle(t, b)
        #expect(try await until { reading.tab === t })
        #expect(reading.parts.contains("One.") && reading.parts.last == "Two." && !reading.parts.contains { $0.contains("Menu") }, "\(reading.parts)")
        reading.skip(100)
        #expect(reading.tab == nil) // past the end is the end
        ReadAloud.toggle(t, b)
        #expect(try await until { reading.tab === t })
        reading.skip(reading.parts.count - 1)
        #expect(try await until(12) { reading.tab == nil }) // the last one said, it stops by itself
        reading.start(["One.", "Two."], t)
        b.shut(t, remove: true)
        #expect(reading.tab == nil)
        #expect(ReadAloud.voice(for: "Сегодня утром в гавани было тихо, и лодки ещё не вышли в море.")?.language.hasPrefix("ru") == true)
    }

    /// In a split the site's name is what a half is held by: the pointer finds it, macOS doesn't move the window by it, and a click still opens the address.
    @Test func halvesAreHeldByTheirName() async throws {
        let one = Samesame.Tab(url: URL(string: "https://one.example")!, lazy: true), two = Samesame.Tab(url: URL(string: "https://two.example")!, lazy: true)
        b.add(one, select: true)
        b.add(two, select: false)
        let w = NSWindow(contentRect: CGRect(x: -4000, y: 0, width: 600, height: 36), styleMask: .borderless, backing: .buffered, defer: false), host = NSHostingView(rootView: AddressBar(tab: two, split: true).environment(b))
        w.isReleasedWhenClosed = false
        w.contentView = host
        defer { w.close(); b.commandBar = nil }
        #expect(try await until { host.hitTest(NSPoint(x: 300, y: 18)) is HalfHandle.Handle })
        let handle = try #require(host.hitTest(NSPoint(x: 300, y: 18)) as? HalfHandle.Handle)
        #expect(!handle.mouseDownCanMoveWindow && handle.half?.id == two.id)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let e = try #require(NSEvent.mouseEvent(with: type, location: NSPoint(x: 300, y: 18), modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            if type == .leftMouseDown { handle.mouseDown(with: e) } else { handle.mouseUp(with: e) }
        }
        #expect(b.selectedID == two.id && b.commandBar == .edit)
    }

    @Test func tabDroppedOnThePageOpensBeside() {
        let one = Samesame.Tab(url: nil, lazy: true), two = Samesame.Tab(url: nil, lazy: true)
        b.add(two, select: false)
        b.add(one, select: true)
        let page = one.webView, drag = SidebarDrag(two.id.uuidString)
        page.setFrameSize(NSSize(width: 800, height: 600)) // held over the left half
        #expect(page.draggingEntered(drag) == .copy && b.dropBeside == .init(tab: one.id, left: true))
        page.draggingExited(drag)
        #expect(b.dropBeside == nil)
        _ = page.draggingEntered(drag)
        #expect(page.prepareForDragOperation(drag) && page.performDragOperation(drag))
        #expect(b.dropBeside == nil && b.partner(of: one) === two && b.panes(one).first === two)
        // The other half changes places with this one, and stays there over a restart.
        _ = page.draggingEntered(drag)
        #expect(b.dropBeside == .init(tab: one.id, left: nil) && page.performDragOperation(drag))
        #expect(b.panes(one).first === one && b.panes(two).first === one)
        (one.url, two.url) = (URL(string: "https://one.example"), URL(string: "https://two.example"))
        #expect(b.makeSession().tabs.filter { $0.group != nil }.sorted { $0.pane! < $1.pane! }.map(\.title) == [one.title, two.title])
        b.unsplit(two)
        #expect(b.splits.isEmpty && b.panes(one).count == 1)
        // Itself does nothing; a text that is no tab is the page's business.
        #expect(page.draggingEntered(SidebarDrag(one.id.uuidString)) == [])
        _ = page.draggingEntered(SidebarDrag(UUID().uuidString))
        #expect(b.dropBeside == nil)
    }
}
