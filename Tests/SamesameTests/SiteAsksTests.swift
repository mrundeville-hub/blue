import AppKit
import Testing
import WebKit
@testable import Samesame

/// On screen and in front for the page, off to the side for the person at the Mac.
final class FrontWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var occlusionState: NSWindow.OcclusionState { .visible }
    convenience init(_ view: NSView) {
        self.init(contentRect: NSRect(x: -4000, y: 0, width: 300, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        contentView = view
        orderFront(nil)
        makeFirstResponder(view)
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: self)
    }
}

@MainActor extension AgentReachTests {
    /// "Check for Updates…" answers in a dialog; without an update waiting its button restarts nothing.
    @Test func updateCheckAnswers() async {
        var seen: [String] = []
        NSAlert.answer = { seen = [$0.messageText] + $0.buttons.map(\.title); return .alertFirstButtonReturn }
        defer { NSAlert.answer = nil }
        await Updates.shared.tell("This is the newest Blue")
        #expect(seen == ["This is the newest Blue", "OK"])
    }

    func asking(_ arguments: [String] = []) async throws -> (Process, String) {
        let p = Process(), out = Pipe()
        p.executableURL = URL(filePath: "/usr/bin/python3")
        p.arguments = ["-I", URL(filePath: #filePath).deletingLastPathComponent().appending(path: "asking-page.py").path] + arguments
        p.standardOutput = out
        try p.run()
        let seen = Lines(out.fileHandleForReading)
        _ = try await until(10) { !seen.all.isEmpty }
        return (p, "127.0.0.1:\(try #require(seen.all.first))")
    }

    @Test func asksForPassword() async throws {
        let (p, site) = try await asking()
        defer { p.terminate(); NSAlert.answer = nil }
        var asked: [String] = []
        NSAlert.answer = { alert in
            asked.append(alert.informativeText)
            let fields = alert.accessoryView!.subviews.compactMap { $0 as? NSTextField }
            fields[0].stringValue = "blue"
            fields[1].stringValue = asked.count == 1 ? "wrong" : "1504"
            return .alertFirstButtonReturn
        }
        let t = Samesame.Tab(url: URL(string: "http://\(site)/"), isPrivate: true)
        b.add(t, select: true)
        t.loadIfNeeded()
        #expect(try await until(10) { t.title == "In" })
        #expect(asked.count == 2 && !asked[0].contains("didn't work") && asked[1].contains("didn't work") && asked[0].contains("isn't encrypted"))

        // An agent's tab never asks: it gets the site's refusal and a note.
        Agent.browser = b
        NSAlert.answer = { _ in Issue.record("asked on the stage"); return .alertSecondButtonReturn }
        Web.resetPrivate()
        let other = Samesame.Tab(url: nil, lazy: true, isPrivate: true)
        other.agent = true
        b.add(other, select: false)
        Stage.hold(other)
        other.load(URL(string: "http://\(site)/")!)
        #expect(try await until(10) { other.title == "Out" })
        #expect(other.notes.contains { $0.contains("name and a password") })
    }

    @Test func trustsOneCertificate() async throws {
        let dir = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let (p, site) = try await asking([dir.path])
        defer { p.terminate(); NSAlert.answer = nil; Certificates.set(site, nil); try? FileManager.default.removeItem(at: dir) }
        let t = Samesame.Tab(url: URL(string: "https://\(site)/"), isPrivate: true)
        b.add(t, select: true)
        t.loadIfNeeded()
        #expect(try await until(10) { t.loadError?.certificate != nil })
        let error = try #require(t.loadError)
        NSAlert.answer = { _ in .alertFirstButtonReturn }
        #expect(await !Certificates.ask(error, isPrivate: true, in: nil))
        // Another certificate at the same address isn't covered.
        Certificates.set(site, "0", isPrivate: true)
        t.reload()
        _ = try await until(1) { t.loadError == nil }
        #expect(try await until(10) { t.loadError != nil })
        NSAlert.answer = { _ in .alertSecondButtonReturn }
        #expect(await Certificates.ask(error, isPrivate: true, in: nil))
        t.reload()
        #expect(try await until(10) { t.title == "In" && t.loadError == nil })
        #expect(Certificates.all[site] == nil) // a private tab leaves nothing behind
    }

    @Test func unsavedTextIsAskedAbout() async throws {
        let (p, site) = try await asking()
        defer { p.terminate(); NSAlert.answer = nil }
        let t = Samesame.Tab(url: URL(string: "http://\(site)/text"), isPrivate: true)
        b.add(t, select: true)
        t.loadIfNeeded()
        let w = FrontWindow(t.webView)
        defer { w.close() }
        #expect(try await until(10) { t.title == "Text" })
        _ = try await t.webView.evaluateJavaScript("i.focus()")
        // The page counts as used only after a real key.
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber,
                                     context: nil, characters: "a", charactersIgnoringModifiers: "a", isARepeat: false, keyCode: 0)!
            if type == .keyDown { w.makeFirstResponder(t.webView); t.webView.keyDown(with: e) } else { t.webView.keyUp(with: e) }
        }
        #expect(try await until { try await t.webView.evaluateJavaScript("i.value") as? String == "a" })
        var asked = 0
        NSAlert.answer = { _ in asked += 1; return .alertSecondButtonReturn }
        b.close(t)
        #expect(try await until { asked == 1 && t.leaving == nil })
        #expect(b.tabs.contains { $0 === t })
        #expect(await !withCheckedContinuation { c in t.leave { c.resume(returning: $0) } }) // quitting asks the same way
        NSAlert.answer = { _ in asked += 1; return .alertFirstButtonReturn }
        // Quitting: the page may go, but its tab stays for the next start.
        #expect(await withCheckedContinuation { c in t.leave { c.resume(returning: $0) } })
        try await Task.sleep(for: .milliseconds(400))
        #expect(b.tabs.contains { $0 === t })
        b.close(t)
        #expect(try await until { b.tabs.isEmpty })
        #expect(asked == 4)

        // Nothing typed: closes without a word. A page that hangs: closes too.
        for js in ["1", "onbeforeunload = () => { const until = Date.now() + 4000; while (Date.now() < until); }; 1"] {
            let t = Samesame.Tab(url: URL(string: "http://\(site)/text"), isPrivate: true)
            b.add(t, select: true)
            t.loadIfNeeded()
            #expect(try await until(10) { t.title == "Text" })
            _ = try await t.webView.evaluateJavaScript(js)
            b.close(t)
            #expect(try await until(3) { b.tabs.isEmpty })
        }
        #expect(asked == 4)
    }

    @Test func sitesAskForScreenAndPlace() async throws {
        let (p, site) = try await asking()
        defer { p.terminate(); NSAlert.answer = nil }
        let t = Samesame.Tab(url: URL(string: "http://\(site)/a"), isPrivate: true)
        b.add(t, select: true)
        t.loadIfNeeded()
        let w = FrontWindow(t.webView)
        defer { w.close() }
        #expect(try await until(10) { t.title == "In" || t.title == "Out" })
        var asked: [String] = []
        NSAlert.answer = { asked.append($0.messageText); return $0.buttons.count == 3 ? .alertThirdButtonReturn : .alertSecondButtonReturn }
        let screen = try await t.webView.callAsyncJavaScript("try { await navigator.mediaDevices.getDisplayMedia({video: true}); return 'yes' } catch (e) { return e.name }", contentWorld: .page) as? String
        let place = try await t.webView.callAsyncJavaScript("return await new Promise(r => navigator.geolocation.getCurrentPosition(() => r(0), e => r(e.code)))", contentWorld: .page) as? Int
        #expect(screen == "NotAllowedError" && place == 1)
        #expect(asked == ["127.0.0.1 wants to share your screen", "127.0.0.1 wants to use your location"])
    }

    @Test func signInsOutliveQuitting() async throws {
        let mine = KeptSignIns.file
        KeptSignIns.file = .temporaryDirectory.appending(path: UUID().uuidString)
        defer { KeptSignIns.forget(); KeptSignIns.file = mine }
        let name = "visit" + UUID().uuidString.prefix(6), store = WKWebsiteDataStore.default().httpCookieStore
        func here() async -> HTTPCookie? { await store.allCookies().first { $0.name == name } }
        let made = try #require(Importer.Cookie(domain: "box.example.org", name: name, value: "one two=3", path: "/in", expires: nil, secure: true, httpOnly: true, sameSite: 2).http)
        await store.setCookie(made)
        await KeptSignIns.keep()
        #expect((try FileManager.default.attributesOfItem(atPath: KeptSignIns.file.path)[.posixPermissions] as? Int) == 0o600)
        await store.deleteCookie(try #require(await here())) // what WebKit does at quit
        #expect(await here() == nil)
        KeptSignIns.restore()
        #expect(try await until { await here() != nil })
        let back = try #require(await here())
        #expect(back.isSessionOnly && back.isSecure && back.isHTTPOnly && back.sameSitePolicy == .sameSiteStrict)
        #expect(back.value == "one two=3" && back.domain == "box.example.org" && back.path == "/in")
        await store.deleteCookie(back)
    }
}
