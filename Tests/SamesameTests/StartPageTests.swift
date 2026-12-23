import AppKit
import Testing
@testable import Samesame

@MainActor extension AgentReachTests {
    /// A page that changes its icon while it is open shows the new one in its tab; asleep, the tab has the first one again.
    @Test func iconsThatChange() async throws {
        func png(_ color: NSColor, _ side: Int) -> String {
            let c = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            c.setFillColor(color.cgColor)
            c.fill(CGRect(x: 0, y: 0, width: side, height: side))
            let rep = NSBitmapImageRep(cgImage: c.makeImage()!)
            return "data:image/png;base64," + rep.representation(using: .png, properties: [:])!.base64EncodedString()
        }
        #expect(Favicons.SiteIcon(try Data(contentsOf: URL(string: png(.red, 48))!))?.pixels == 48)
        Web.install(boosts: [:])
        Agent.browser = b
        let t = Samesame.Tab(url: nil)
        b.add(t, select: true)
        t.webView.loadHTMLString("<head><title>A</title><link rel='shortcut icon' href='\(png(.blue, 64))'></head>", baseURL: URL(string: "https://icons.example/"))
        #expect(try await until(10) { t.shownIcon?.pixels == 64 && t.icon?.changed == false })
        _ = try await t.webView.evaluateJavaScript("document.querySelector('link').href = '\(png(.red, 16))'; 1")
        #expect(try await until(10) { t.shownIcon?.pixels == 16 && t.icon?.changed == true }) // small, but it says something
        _ = try await t.webView.evaluateJavaScript("document.querySelector('link').remove(); 1")
        #expect(try await until(10) { t.shownIcon == nil })
        _ = try await t.webView.evaluateJavaScript("document.head.insertAdjacentHTML('beforeend', `<link rel=icon href='\(png(.blue, 16))'>`); 1")
        try await Task.sleep(for: .seconds(1.6))
        #expect(t.shownIcon == nil) // the first one a page has, too small: the site's own is better
        #expect(t.url?.host() == "icons.example")
        await t.iconNamed(png(.blue, 64), first: true)
        await t.iconNamed(png(.red, 48), first: false)
        #expect(t.shownIcon?.pixels == 48)
        t.unload()
        #expect(t.shownIcon?.pixels == 64)
        t.url = URL(string: "https://other.example/")
        #expect(t.shownIcon == nil)
    }

    /// Google Sheets works out the zoom from the window's width, and drew blurred tables when that was 0.
    @Test func pagesKnowTheirWindow() async throws {
        let t = Samesame.Tab(url: nil)
        b.add(t, select: false)
        t.webView.frame = NSRect(x: 0, y: 0, width: 1000, height: 700)
        t.webView.loadHTMLString("<p>A", baseURL: nil)
        #expect(try await until(10) { t.commits > 0 && !t.webView.isLoading })
        #expect(try await t.webView.evaluateJavaScript("[outerWidth, outerHeight].join()") as? String == "1000,700")
        t.webView.pageZoom = 1.25
        #expect(try await until(5) { try await t.webView.evaluateJavaScript("outerWidth / innerWidth") as? Double == 1.25 })
    }

    @Test func startPageOpensAndLeaves() {
        UserDefaults.standard.set(true, forKey: Prefs.startPage)
        defer { UserDefaults.standard.removeObject(forKey: Prefs.startPage) }
        let b = Browser(persist: false)
        let t = Samesame.Tab(url: URL(string: "https://a.example/"), title: "A", lazy: true), u = Samesame.Tab(url: URL(string: "https://b.example/"), title: "B", lazy: true)
        b.tabs = [t, u]
        b.selectedID = u.id
        b.newTab(isPrivate: true)
        #expect(b.selectedID == nil && b.newTabPrivate)
        #expect(b.recentTabs().first?.tab === u)
        b.closeTabOrWindow()
        #expect(b.selectedID == u.id && b.tabs.count == 2) // ⌘W leaves the page, and closes nothing
        b.openStartPage()
        #expect(!b.newTabPrivate) // what was asked for before is over
        b.selectedID = t.id
        #expect(!b.leaveStartPage() && b.selectedID == t.id)
        UserDefaults.standard.set(false, forKey: Prefs.startPage)
        b.newTab()
        #expect(b.selectedID == t.id && b.commandBar == .newTab)
    }
}

@Test func unreadInTitles() {
    #expect(Tab.unread(in: "(3) Home / X") == 3 && Tab.unread(in: "[12] Chat") == 12 && Tab.unread(in: "(99+) Feed") == 99)
    #expect(Tab.unread(in: "(0) Home") == nil && Tab.unread(in: "Film (1999)") == nil && Tab.unread(in: "(500) Days of Summer") == 500) // a film: it says so itself
}

/// It looks around while an agent works, and only then.
@MainActor @Test func agentFaceMoves() async throws {
    let w = NSWindow(contentRect: CGRect(x: -4000, y: 0, width: 40, height: 40), styleMask: .borderless, backing: .buffered, defer: false)
    w.isReleasedWhenClosed = false
    let face = AgentFace.Face()
    face.draw(16, dark: false)
    face.mood = .working
    w.contentView?.addSubview(face)
    #expect(face.gaze.animation(forKey: "transform.translation.x") != nil)
    #expect(face.eyes.allSatisfy { $0.animation(forKey: "transform.scale.y") != nil })
    face.mood = .asleep
    #expect(face.gaze.animationKeys() == nil)
    #expect(face.hitTest(.zero) == nil)
}
