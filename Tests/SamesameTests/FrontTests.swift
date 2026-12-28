import AppKit
import SwiftUI
import Testing
import WebKit
@testable import Samesame

@MainActor extension AgentReachTests {
    private func plain() -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: -4000, y: 0, width: 300, height: 200), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.orderFrontRegardless()
        return w
    }

    /// The menu's commands go to the window in front: a little one's page, nothing behind Settings.
    @Test func commandsGoToTheWindowInFront() async throws {
        let main = plain(), settings = plain()
        defer { main.close(); settings.close(); Little.all.forEach { $0.window.close() } }
        b.window = main
        let t = Samesame.Tab(url: nil)
        b.add(t, select: true)
        let first = Little(nil, b), second = Little(nil, b)
        #expect(Little.all.count == 2) // the second leaves the first one alone
        #expect(b.target(nil) === b && b.target(main) === b && b.target(settings) == nil)

        let little = try #require(b.target(first.window))
        little.zoom(0.5)
        little.findAgain(1)
        #expect(first.tab.webView.pageZoom == 1.5 && t.webView.pageZoom == 1 && second.tab.webView.pageZoom == 1)
        #expect(little.findOpen && !b.findOpen && little.toast != nil && b.toast == nil)

        b.closeFront(settings)
        #expect(!settings.isVisible && b.tabs.contains { $0 === t })
        b.closeFront(first.window)
        #expect(try await until { Little.all.map(\.tab.id) == [second.tab.id] })
        #expect(b.tabs.contains { $0 === t })
        b.closeFront(main)
        #expect(try await until { b.tabs.isEmpty })
    }

    /// The browser is darker behind a little window for as long as that one has the keys.
    @Test func littleWindowsDimTheBrowser() async throws {
        defer { Little.all.forEach { $0.window.close() } }
        let first = Little(nil, b), second = Little(nil, b), told = Notification(name: NSWindow.didBecomeKeyNotification)
        first.windowDidBecomeKey(told)
        #expect(b.store.littleInFront)
        first.windowDidResignKey(told) // back in the browser, with the little one still open
        #expect(!b.store.littleInFront)
        second.windowDidBecomeKey(told)
        second.window.close()
        first.window.close()
        #expect(!b.store.littleInFront && Little.all.isEmpty)
    }

    /// The bar of a little window has the colour at the top of its page, also when the site names none.
    @Test func littleBarTakesThePagesColour() async throws {
        let little = Little(nil, b), w = FrontWindow(little.tab.webView)
        defer { w.close(); little.window.close() }
        little.tab.webView.loadHTMLString("<body style='margin:0;background:#fff'><div style='height:200px;background:#087f5b'>", baseURL: URL(string: "https://green-little.example/"))
        #expect(try await until { (little.tab.themeColor?.greenComponent ?? 0) > 0.4 && little.tab.themeColor!.redComponent < 0.2 })
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["SNAP"] != nil)) func littleLook() async throws {
        let (t, _) = try await open("<body style='font:16px sans-serif'><h1>A page</h1><p>Words of a page under the card.</p>"), other = Samesame.Tab(url: nil)
        t.agent = false
        b.selectedID = t.id
        other.url = URL(string: "https://en.example.org/wiki/Blue")
        for dark in [false, true] {
            b.peek = other
            try await snap("peek-\(dark ? "dark" : "light")", CGSize(width: 1000, height: 600), dark: dark, BrowserView())
            b.peek = nil
            b.store.littleInFront = true
            try await snap("behind-\(dark ? "dark" : "light")", CGSize(width: 1000, height: 600), dark: dark, BrowserView())
            b.store.littleInFront = false
            try await snap("little-\(dark ? "dark" : "light")", CGSize(width: 760, height: 300), dark: dark, LittleView(tab: other, move: { _ in }) {})
        }
    }

    /// A little window with unsaved text asks before it closes, and stays if told so.
    @Test func littleWindowsAskAboutText() async throws {
        defer { NSAlert.answer = nil }
        let (p, site) = try await asking()
        defer { p.terminate() }
        let t = Samesame.Tab(url: nil)
        b.add(t, select: true)
        let little = Little(URL(string: "http://\(site)/text"), b)
        defer { little.window.close() }
        let w = FrontWindow(little.tab.webView)
        defer { w.close() }
        #expect(try await until(10) { little.tab.title == "Text" })
        _ = try await little.tab.webView.evaluateJavaScript("i.focus()")
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber,
                                     context: nil, characters: "a", charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0)!
            if type == .keyDown { w.makeFirstResponder(little.tab.webView); little.tab.webView.keyDown(with: e) } else { little.tab.webView.keyUp(with: e) }
        }
        #expect(try await until { try await little.tab.webView.evaluateJavaScript("i.value") as? String == "a" })
        var asked = 0
        NSAlert.answer = { _ in asked += 1; return .alertSecondButtonReturn }
        b.closeFront(little.window)
        #expect(try await until { asked == 1 && little.tab.leaving == nil })
        #expect(Little.all.contains { $0 === little } && b.selectedID == t.id)
        NSAlert.answer = { _ in .alertFirstButtonReturn }
        b.closeFront(little.window)
        #expect(try await until { !Little.all.contains { $0 === little } })
    }

    /// ⇧ over a link shows where it goes and asks the site for nothing until Space.
    @Test func linksArentFetchedInAdvance() throws {
        defer { LinkPreviews.flags([], b) }
        func key(_ code: UInt16) -> NSEvent { NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .shift, timestamp: 0, windowNumber: 0, context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: code)! }
        #expect(!LinkPreviews.press(key(49), b)) // the page's own Space
        LinkPreviews.show(URL(string: "http://127.0.0.1:1/once")!, b)
        #expect(b.linkPreview?.work == nil && !LinkPreviews.press(key(0), b))
        #expect(LinkPreviews.press(key(49), b) && b.linkPreview?.work != nil)
    }

    /// VoiceOver hears a tab's name and can open and close it, though its buttons come only under the pointer.
    @Test func sidebarSpeaks() async throws {
        let one = Samesame.Tab(url: URL(string: "https://a.example"), title: "First", lazy: true), two = Samesame.Tab(url: URL(string: "https://b.example"), title: "Second", lazy: true)
        b.add(one, select: false)
        b.add(two, select: false)
        b.newFolder()
        b.updateFolder(b.folders[0].id) { ($0.name, $0.open) = ("Work", false) }
        let w = plain()
        defer { w.close() }
        w.setContentSize(NSSize(width: 260, height: 500))
        w.contentView = NSHostingView(rootView: Sidebar().environment(b))
        // SwiftUI builds the tree only for someone who asks for it. Its nodes answer to the protocol without naming it.
        let asks = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        NSApplication.shared.accessibilitySetValue(true, forAttribute: asks)
        defer { NSApplication.shared.accessibilitySetValue(false, forAttribute: asks) }
        func all(_ e: AnyObject) -> [AnyObject] { [e] + ((e.accessibilityChildren?() ?? []) ?? []).flatMap { all($0 as AnyObject) } }
        func row(_ name: String) -> AnyObject? { all(w.contentView!).first { $0.accessibilityLabel?() == name && $0.accessibilityRole?() == .button } }
        #expect(try await until { row("First") != nil && row("Second") != nil && row("Work") != nil })
        #expect(row("Work")?.accessibilityPerformPress?() == true && b.folders[0].open)
        let close = try #require((row("First")?.accessibilityCustomActions?() ?? [])?.first { $0.name == "Close tab" })
        _ = close.handler?() ?? close.target?.perform(close.selector, with: close)
        #expect(try await until { !b.tabs.contains { $0 === one } })
        #expect(row("Second")?.accessibilityPerformPress?() == true)
        #expect(try await until { b.selectedID == two.id })
    }
}

/// An app that stays open for days looks at its block lists again.
@MainActor @Test func blockListsGetOld() {
    #expect(!AdBlock.isDue() && AdBlock.isDue(.now + 7 * 3600))
}
