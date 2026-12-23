import AppKit
import Foundation
@testable import Samesame
import Testing
import WebKit

@MainActor private func some(_ names: String...) -> (Browser, [Samesame.Tab]) {
    let b = Browser(persist: false)
    let tabs = names.map { Samesame.Tab(url: URL(string: "https://\($0).example/"), title: $0, lazy: true) }
    for t in tabs.reversed() { b.add(t, select: false) }
    b.opened = nil
    return (b, tabs)
}

@MainActor @Test func newTabsGoWhereAsked() {
    let (b, t) = some("a", "b", "c")
    b.selectedID = t[1].id
    let new = Samesame.Tab(url: URL(string: "https://new.example/"), lazy: true)
    #expect(b.place(for: new, "top") == 0 && b.place(for: new, nil) == 0 && b.place(for: new, "bottom") == 3)
    #expect(b.place(for: new, "after") == 2)
    b.opened = (t[1].id, t[2].id) // the second link from the same page goes below the first
    #expect(b.place(for: new, "after") == 3)
    b.opened = nil
    b.setKind(t[1], .pinned) // from a pinned tab: there is no "after" among today's
    #expect(b.place(for: new, "after") == 0)
}

@MainActor @Test func severalTabsAtOnce() {
    let (b, t) = some("a", "b", "c", "d", "e")
    b.selectedID = t[1].id
    b.click(t[3], .shift)
    #expect(b.markedTabs.map(\.title) == ["b", "c", "d"] && b.selectedID == t[1].id)
    b.click(t[2], .command)
    #expect(b.markedTabs.map(\.title) == ["b", "d"])
    #expect(b.dropped(t[3].id.uuidString) == [t[1].id, t[3].id] && b.dropped(t[4].id.uuidString) == [t[4].id])
    b.click(t[4], [])
    #expect(b.marked.isEmpty && b.selectedID == t[4].id)
    b.click(t[0], .command) // the one on screen is among them from the start
    #expect(b.markedTabs.map(\.title) == ["a", "e"])
    b.closeMarked()
    #expect(b.tabs.map(\.title) == ["b", "c", "d"] && b.marked.isEmpty)
    // A closed folder's tabs are out of sight: ⇧ doesn't take them.
    let f = b.newFolder(with: t[1])
    b.setKind(t[2], .pinned)
    b.updateFolder(f) { $0.open = false }
    #expect(b.ordered.map(\.title) == ["b", "c", "d"])
    b.selectedID = t[2].id
    b.click(t[3], .shift)
    #expect(b.markedTabs.map(\.title) == ["c", "d"])
    #expect(b.dropped("not a link") == nil && b.dropped("javascript:alert(1)") == nil && b.dropped("file:///etc/hosts") == nil)
}

@MainActor @Test func duplicateOfPrivateStaysPrivate() {
    let b = Browser(persist: false)
    let t = Samesame.Tab(url: URL(string: "about:blank"), lazy: true, isPrivate: true)
    b.add(t, select: false)
    b.duplicate(t)
    #expect(b.tabs.count == 2 && b.tabs.allSatisfy(\.isPrivate))
}

/// AppKit makes no middle clicks for a window that isn't under the pointer.
private final class MiddleClick: NSEvent {
    private var kind = NSEvent.EventType.otherMouseDown, place = CGPoint.zero, host: NSWindow?
    convenience init(_ kind: NSEvent.EventType, in host: NSWindow, at place: CGPoint) {
        self.init()
        (self.kind, self.host, self.place) = (kind, host, place)
    }
    override var type: NSEvent.EventType { kind }
    override var buttonNumber: Int { 2 }
    override var locationInWindow: NSPoint { place }
    override var window: NSWindow? { host }
    override var windowNumber: Int { host?.windowNumber ?? 0 }
    override var modifierFlags: NSEvent.ModifierFlags { [] }
    override var timestamp: TimeInterval { ProcessInfo.processInfo.systemUptime }
    override var clickCount: Int { 1 }
    override var pressure: Float { 1 }
    override var deltaX: CGFloat { 0 }
    override var deltaY: CGFloat { 0 }
    override var deltaZ: CGFloat { 0 }
    override var eventNumber: Int { 0 }
    override var subtype: NSEvent.EventSubtype { .mouseEvent }
    override var cgEvent: CGEvent? { nil }
}

extension AgentReachTests {
    /// A tab that slept still has its Back; the middle button opens a link beside; Find counts.
    @Test func sleepKeepsBack() async throws {
        let p = Process(), out = Pipe()
        p.executableURL = URL(filePath: "/usr/bin/env")
        p.arguments = ["python3", "-I", URL(filePath: #filePath).deletingLastPathComponent().appending(path: "slow-page.py").path]
        p.standardOutput = out
        try p.run()
        defer { p.terminate() }
        let port = String(decoding: out.fileHandleForReading.availableData, as: UTF8.self).split(separator: "\n")[0]
        func until(_ what: @MainActor () -> Bool) async throws -> Bool { for _ in 0..<250 { if what() { return true }; try await Task.sleep(for: .milliseconds(20)) }; return false }
        let t = Samesame.Tab(url: URL(string: "http://127.0.0.1:\(port)/one"))
        b.add(t, select: true)
        #expect(try await until { !t.isLoading && t.title == "Site" })
        t.load(URL(string: "http://127.0.0.1:\(port)/two")!)
        #expect(try await until { t.canGoBack && !t.isLoading })
        #expect(await FindBar.count("LO", in: t.webView) == 2) // Hello, Load

        let w = NSWindow(contentRect: CGRect(x: -4000, y: 0, width: 500, height: 400), styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.contentView = t.webView
        w.orderFrontRegardless()
        let at = try #require(try await t.webView.evaluateJavaScript("(() => { const r = document.querySelector('a').getBoundingClientRect(); return [r.x + 5, r.y + 5] })()") as? [Double])
        for type in [NSEvent.EventType.otherMouseDown, .otherMouseUp] {
            let e = MiddleClick(type, in: w, at: CGPoint(x: at[0], y: 400 - at[1]))
            if type == .otherMouseDown { t.webView.otherMouseDown(with: e) } else { t.webView.otherMouseUp(with: e) }
        }
        #expect(try await until { b.tabs.count == 2 })
        #expect(t.url?.path == "/two" && b.selectedID == t.id)
        w.contentView = nil
        w.orderOut(nil)

        t.unload()
        #expect(!t.isLoaded && !t.canGoBack)
        t.loadIfNeeded()
        #expect(try await until { t.canGoBack && t.url?.path == "/two" })
        t.webView.goBack()
        #expect(try await until { t.url?.path == "/one" })
        t.unload()
        t.load(URL(string: "http://127.0.0.1:\(port)/three")!) // a new address: not the old page
        #expect(try await until { t.url?.path == "/three" && !t.isLoading && !t.canGoBack })
    }
}

/// ⇧⌘T and the archive open a page signed in as it was.
@MainActor @Test func closedTabsKeepTheirProfile() throws {
    let b = Browser(persist: false)
    b.addProfile()
    let work = b.profiles[0].id, url = URL(string: "https://mail.example/")!
    func open(_ profile: Profile.ID?) -> Samesame.Tab { let t = Samesame.Tab(url: url, lazy: true, profile: profile); b.add(t, select: false); return t }
    b.shut(open(work))
    b.reopenClosed()
    #expect(b.tabs.map(\.profile) == [work])
    b.archiveTabs(b.tabs + [open(nil)])
    #expect(b.archive.count == 2) // the same page in two profiles
    b.archiveTabs([open(work)])
    #expect(b.archive.count == 2)
    b.unarchive(try #require(b.archive.first { $0.profile == work }))
    #expect(b.tabs.map(\.profile) == [work] && b.archive.map(\.profile) == [nil])
    b.archiveTabs(b.tabs)
    b.newWindow()
    let w = b.store.windows[1], t = Samesame.Tab(url: url, lazy: true, profile: work)
    w.add(t, select: false)
    w.windowClosed()
    #expect(b.store.closed.last?.profile == work)
    b.deleteProfile(work) // gone: the personal one
    b.unarchive(try #require(b.archive.first { $0.profile == work }))
    b.reopenClosed()
    #expect(b.tabs.map(\.profile) == [nil, nil])
    // Saved before there was a profile in it.
    let old = [Archived].read(Data(#"[{"url":"https://a.example/","title":"A","date":0}]"#.utf8))
    #expect(old?.whole == true && old?.0.first?.title == "A" && old?.0.first?.profile == nil)
}
