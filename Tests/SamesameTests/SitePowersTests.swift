import AppKit
import Testing
import WebKit
@testable import Samesame

@MainActor extension AgentReachTests {
    /// Serves `pages` ("/path": body, or [headers…, body] with headers as "Name: value"; "PORT" becomes the port), and says what was asked for.
    /// 127.0.0.1 and localhost are two sites to a browser.
    func serve(_ pages: [String: [String]]) async throws -> (stop: Process, seen: Lines, port: String) {
        let code = """
        import http.server, json, sys
        pages = json.loads(sys.argv[1])
        class H(http.server.BaseHTTPRequestHandler):
            def do_GET(s):
                print(s.path, flush=True)
                *head, body = pages.get(s.path.split('?')[0], ['<title>None</title>'])
                body = body.replace('PORT', str(s.server.server_port)).encode()
                head = dict([('Content-Type', 'text/html; charset=utf-8')] + [h.split(': ', 1) for h in head])
                s.send_response(int(head.pop('Status', 200)))
                for k, v in head.items(): s.send_header(k, v)
                s.send_header('Content-Length', str(len(body))); s.end_headers(); s.wfile.write(body)
            do_POST = do_GET
            def log_message(s, *a): pass
        h = http.server.ThreadingHTTPServer(('127.0.0.1', 0), H)
        print(h.server_port, flush=True)
        h.serve_forever()
        """
        let p = Process(), out = Pipe()
        p.executableURL = URL(filePath: "/usr/bin/python3")
        (p.arguments, p.standardOutput) = (["-I", "-c", code, String(decoding: try JSONEncoder().encode(pages), as: UTF8.self)], out)
        try p.run()
        let seen = Lines(out.fileHandleForReading)
        #expect(try await until(10) { !seen.all.isEmpty })
        return (p, seen, try #require(seen.all.first))
    }

    /// The user's own click, in a window off the screen.
    func press(_ t: Samesame.Tab, _ x: Double = 20, _ y: Double = 20) {
        guard let w = t.webView.window else { Issue.record("no window"); return }
        let at = t.webView.convert(NSPoint(x: x, y: y), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let e = NSEvent.mouseEvent(with: type, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber,
                                       context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0)!
            if type == .leftMouseDown { t.webView.mouseDown(with: e) } else { t.webView.mouseUp(with: e) }
        }
    }

    /// The page side of a tab, without the click that `evaluateJavaScript` counts as.
    func quietly(_ t: Samesame.Tab, _ js: String) { t.webView.perform(NSSelectorFromString("_evaluateJavaScriptWithoutUserGesture:completionHandler:"), with: js, with: nil) }
    func js(_ t: Samesame.Tab, _ s: String) async -> String { (try? await t.webView.evaluateJavaScript("String(\(s))", contentWorld: .page) as? String) ?? "?" }
    func show(_ t: Samesame.Tab, _ title: String) async throws { #expect(try await until(10) { t.title == title && !t.webView.isLoading }, "\(t.title) at \(t.url?.absoluteString ?? ""), loading \(t.webView.isLoading) \(t.webView.estimatedProgress), started \(t.starts), came \(t.commits), \(t.loadError?.detail ?? "no error")") }

    // MARK: What a site learns

    @Test func answersStayWithTheirSite() async throws {
        let before = SitePermissions.all
        defer { UserDefaults.standard.set(before, forKey: Prefs.sitePermissions); Web.install(boosts: [:]) }
        SitePermissions.set("clinic.example|notifications", true)
        SitePermissions.set("dating.example|notifications", false)
        SitePermissions.set("localhost|notifications", true)
        // 127.0.0.1 passes for a subdomain of 0.0.1.
        Web.install(boosts: ["secret.example": Boost(css: "a{}", js: "1"), "0.0.1": Boost(css: "p { color: rgb(1, 2, 3) }", js: "document.title += ' boosted'"), "localhost": Boost(css: "p { color: rgb(3, 2, 1) }")])
        // The page gets at its own frame and window before anything runs in them.
        let hooks = """
            const see = w => { w.Object.defineProperty(w.Object.prototype, location.host, { configurable: true, get() { found.push(JSON.stringify(this)) } });
              for (const f of ['endsWith', 'includes']) { const old = w.String.prototype[f]; w.String.prototype[f] = function (s) { found.push(String(this), String(s)); return old.call(this, s) } } };
            """
        let (p, _, port) = try await serve([
            "/a": ["<title>A</title><p>x</p><script>window.found = []; \(hooks) const f = document.createElement('iframe'); f.src = '/inner'; document.documentElement.append(f); see(f.contentWindow)</script>"],
            "/inner": ["<title>Inner</title><p>x</p>"],
        ])
        defer { p.terminate() }
        let t = Samesame.Tab(url: URL(string: "http://127.0.0.1:\(port)/a")!)
        b.add(t, select: true)
        try await show(t, "A boosted")
        _ = try await t.webView.evaluateJavaScript("see(window.open('/inner', 'x')); 1")
        #expect(try await until { b.tabs.count == 2 && b.tabs.contains { $0.title == "Inner boosted" } })
        let found = await js(t, "found")
        #expect(!found.contains("example") && !found.contains("localhost"), "\(found)")
        #expect(await js(t, "Notification.permission") == "default")
        #expect(await js(t, "getComputedStyle(document.querySelector('p')).color") == "rgb(1, 2, 3)")
        #expect(await js(t, "typeof __ssNotificationClicked") == "undefined")
        t.load(URL(string: "http://localhost:\(port)/inner")!)
        try await show(t, "Inner")
        #expect(await js(t, "Notification.permission") == "granted")
        #expect(await js(t, "getComputedStyle(document.querySelector('p')).color") == "rgb(3, 2, 1)")
    }

    @Test func notificationsComeInTheirOwnName() async throws {
        let before = SitePermissions.all, (deliver, withdraw) = (Notify.deliver, Notify.withdraw)
        var came: [(name: String, from: String, id: String)] = [], gone: [String] = [], asked: [String] = []
        defer { UserDefaults.standard.set(before, forKey: Prefs.sitePermissions); Web.reinstall(); NSAlert.answer = nil; (Notify.deliver, Notify.withdraw) = (deliver, withdraw) }
        (Notify.deliver, Notify.withdraw) = ({ came.append(($0.content.title, $0.content.subtitle, $0.content.userInfo["id"] as? String ?? "")) }, { gone.append($0) })
        NSAlert.answer = { asked.append($0.messageText); return .alertSecondButtonReturn }
        SitePermissions.set("localhost|notifications", true)
        SitePermissions.set("127.0.0.1|notifications", nil)
        Agent.browser = b
        Web.reinstall()
        let (p, _, port) = try await serve([
            "/a": ["<title>A</title><iframe src='http://127.0.0.1:PORT/ad'></iframe>"], "/ad": ["<p>ad</p>"], "/b": ["<title>B</title><iframe src='http://localhost:PORT/ad'></iframe>"],
            "/sw": ["<title>waiting</title><script>navigator.serviceWorker.register('/sw.js').then(() => navigator.serviceWorker.ready).then(async r => { await r.showNotification('From the worker', { tag: 'chat' }); document.title = 'shown ' + (await r.getNotifications({ tag: 'chat' })).length; (await r.getNotifications())[0].close(); }).catch(e => document.title = 'refused ' + e)</script>"],
            "/sw.js": ["Content-Type: text/javascript", "self.addEventListener('activate', e => e.waitUntil(clients.claim()))"],
        ])
        defer { p.terminate() }
        let t = Samesame.Tab(url: URL(string: "http://localhost:\(port)/a")!, isPrivate: true)
        b.add(t, select: true)
        try await show(t, "A")
        func ad(_ host: String) async throws -> WKFrameInfo {
            #expect(try await until { await t.frameInfos().contains { $0.securityOrigin.host == host } })
            return try #require(await t.frameInfos().first)
        }
        // A frame inside an allowed page has no part in that: it isn't even asked about.
        let answer = try await t.webView.callAsyncJavaScript("await Notification.requestPermission(); new Notification('Ad'); webkit.messageHandlers.ssNotify.postMessage({ type: 'show', id: 'x', title: 'Ad' }).catch(() => {}); return await Notification.requestPermission()",
                                                            in: try await ad("127.0.0.1"), contentWorld: .page) as? String
        #expect(answer == "denied" && asked.isEmpty && came.isEmpty)
        // The page itself, and the click that comes back to it.
        _ = try await t.webView.evaluateJavaScript("new Notification('Mail').onclick = () => document.title = 'clicked'; 1", contentWorld: .page)
        #expect(try await until { came.map(\.name) == ["Mail"] && came[0].from == "localhost" })
        Notify.clicked(came[0].id)
        #expect(try await until { t.title == "clicked" })
        // Through a worker's registration.
        t.load(URL(string: "http://localhost:\(port)/sw")!)
        try await show(t, "shown 1")
        #expect(came.map(\.name) == ["Mail", "From the worker"])
        #expect(try await until { gone == ["localhost|chat"] })
        // A frame the user did allow on its own site says its own name; the page around it asks for itself.
        t.load(URL(string: "http://127.0.0.1:\(port)/b")!)
        try await show(t, "B")
        _ = try await t.webView.callAsyncJavaScript("new Notification('Chat')", in: try await ad("localhost"), contentWorld: .page)
        #expect(try await until { came.count == 3 && came[2].from == "localhost" })
        #expect(try await t.webView.callAsyncJavaScript("return await Notification.requestPermission()", contentWorld: .page) as? String == "denied")
        #expect(asked == ["127.0.0.1 wants to show notifications"])
    }

    @Test func clearsOneSite() async throws {
        #expect(registrable("192.168.1.5") == "192.168.1.5" && registrable("::1") == "::1" && registrable("www.x.com") == "x.com")
        Web.resetPrivate()
        let t = Samesame.Tab(url: nil, lazy: true, isPrivate: true)
        b.add(t, select: true)
        let jar = t.webView.configuration.websiteDataStore.httpCookieStore
        for h in ["x.com", "api.x.com", "netflix.com", "x.com.example"] { await jar.setCookie(HTTPCookie(properties: [.domain: h, .path: "/", .name: "s", .value: "1", .expires: Date.now + 9999])!) }
        t.url = URL(string: "https://www.x.com/home")
        b.clearSiteDataAndReload()
        #expect(try await until { await jar.allCookies().count < 4 })
        #expect(Set(await jar.allCookies().map(\.domain)) == ["netflix.com", "x.com.example"])
    }

    // MARK: What a site does by itself

    private static let sound = """
        <script>const wav = () => { const n = 8000, b = new DataView(new ArrayBuffer(44 + n)), w = (o, s) => [...s].forEach((c, i) => b.setUint8(o + i, c.charCodeAt()));
        w(0, 'RIFF'); b.setUint32(4, 36 + n, true); w(8, 'WAVEfmt '); b.setUint32(16, 16, true); b.setUint16(20, 1, true); b.setUint16(22, 1, true); b.setUint32(24, 8000, true); b.setUint32(28, 8000, true); b.setUint16(32, 1, true); b.setUint16(34, 8, true); w(36, 'data'); b.setUint32(40, n, true);
        for (let i = 0; i < n; i++) b.setUint8(44 + i, 128); return URL.createObjectURL(new Blob([b], { type: 'audio/wav' })) };
        window.said = []; const play = (name, muted) => { const a = window[name] = new Audio(wav()); a.muted = !!muted; document.body.append(a); a.play().then(() => said.push(name), e => said.push('no ' + name)); };</script>
        """

    @Test func soundWaitsForTheUser() async throws {
        let (p, _, port) = try await serve(["/a": ["<title>A</title><body><p>story</p>\(Self.sound)<script>play('loud'); play('silent', true)</script>"], "/b": ["<title>B</title><body>\(Self.sound)<script>play('next')</script>"]])
        defer { p.terminate() }
        Agent.browser = b
        let site = "http://127.0.0.1:\(port)"
        let t = Samesame.Tab(url: URL(string: site + "/a")!)
        b.add(t, select: true)
        let w = FrontWindow(t.webView)
        defer { w.close() }
        #expect(try await until(10) { await js(t, "said.toSorted()") == "no loud,silent" })
        // Blue's own play button works all the same.
        _ = try await t.webView.evaluateJavaScript("silent.remove(); loud.currentTime = 0.1; 1")
        t.playPause()
        #expect(try await until { await js(t, "loud.paused") == "false" })
        // An agent's click isn't the user's.
        Input.mouse(.click(), t.webView, x: 200, y: 150, width: t.webView.bounds.width)
        #expect(t.clicked == nil && t.touched == nil)
        // The user's lets later sounds in (a chat's ping), and the next page of the same site start.
        press(t, 200, 150)
        try await Task.sleep(for: .milliseconds(100))
        quietly(t, "play('ping')")
        #expect(try await until { await js(t, "said").contains("ping") })
        #expect(await !js(t, "said").contains("no ping"))
        quietly(t, "location.href = '/b'")
        try await show(t, "B")
        #expect(try await until { await js(t, "said") == "next" })
        // Another site starts silent again; opened from here by a click, a page of this one doesn't.
        t.load(URL(string: "http://localhost:\(port)/b")!)
        #expect(try await until { await js(t, "location.hostname + said") == "localhostno next" })
        let new = t.sibling(URL(string: site + "/b")!)
        b.add(new, select: true)
        let other = FrontWindow(new.webView)
        defer { other.close() }
        #expect(try await until { await js(new, "said") == "next" })
    }

    @Test func popupsNeedAClick() async throws {
        let (p, _, port) = try await serve(["/a": ["<title>A</title><body style='margin:0'><button style='width:300px;height:100px' onclick=\"fetch('/x').then(() => { w = window.open('/in'); w.name = 'mine' })\">Sign in</button><script>setTimeout(() => { window.w = window.open('/ad'); document.title = 'A ' + (w === null) }, 100)</script>"],
                                            "/in": ["<title>In</title><script>opener.said = 'hello'</script>"]])
        defer { p.terminate() }
        let t = Samesame.Tab(url: URL(string: "http://127.0.0.1:\(port)/a")!)
        b.add(t, select: true)
        let w = FrontWindow(t.webView)
        defer { w.close() }
        try await show(t, "A true")
        #expect(b.tabs.count == 1)
        press(t)
        #expect(try await until { b.tabs.count == 2 && b.tabs.contains { $0.title == "In" } })
        #expect(await js(t, "said") == "hello") // the page and its window still know each other
    }

    // MARK: Other apps

    @Test func linksToAppsAreAsked() async throws {
        let before = SitePermissions.all, (app, launch) = (AppLinks.app, AppLinks.launch)
        var opened: [String] = [], asked: [String] = [], always = false
        defer { UserDefaults.standard.set(before, forKey: Prefs.sitePermissions); NSAlert.answer = nil; (AppLinks.app, AppLinks.launch) = (app, launch) }
        AppLinks.app = { $0.scheme == "nobody" ? nil : URL(filePath: $0.scheme == "odd" ? "/System/Applications/Utilities/Terminal.app" : "/System/Applications/Calculator.app") }
        AppLinks.launch = { opened.append($0.absoluteString) }
        NSAlert.answer = { asked.append($0.messageText); if always { $0.suppressionButton?.state = .on }; return .alertFirstButtonReturn }
        let link = { (href: String, more: String) in "<a \(more) href='\(href)' style='display:block;height:20px'>x</a>" }
        let (p, _, port) = try await serve([
            "/a": ["<title>A</title><body style='margin:0'>" + link("mailto:a@b.example?subject=Hi", "") + link("meet:1", "target=_blank") + link("nobody:1", "") + link("ssh:x", "") + link("odd:x", "")
                   + link("/meeting", "") + "<iframe style='border:0;height:20px;display:block' src='http://localhost:PORT/frame'></iframe>" + link("/away", "target=_blank")
                   + "<script>setTimeout(() => { location.href = 'meet:by-itself'; window.open('meet:window') }, 50)</script>"],
            "/meeting": ["<title>Meeting</title><script>setTimeout(() => { location.href = 'meet:2' }, 100); setTimeout(() => { location.href = 'meet:3' }, 600)</script>"],
            "/frame": ["<body style='margin:0'>" + link("meet:framed", "") + "<script>onmessage = () => { location.href = 'meet:frame-alone' }</script>"],
            "/away": ["Status: 302", "Location: meet:redirected", ""],
        ])
        defer { p.terminate() }
        let site = URL(string: "http://127.0.0.1:\(port)/a")!
        Agent.browser = b
        let t = Samesame.Tab(url: site)
        t.clicked = nil // not opened by anyone
        b.add(t, select: true)
        let w = FrontWindow(t.webView)
        defer { w.close() }
        try await show(t, "A")
        try await Task.sleep(for: .milliseconds(400))
        #expect(asked.isEmpty && opened.isEmpty && b.tabs.count == 1)

        press(t, 10, 10)
        #expect(try await until { opened == ["mailto:a@b.example?subject=Hi"] })
        #expect(asked == ["127.0.0.1 wants to open Calculator"])
        #expect(t.loadError == nil && t.title == "A" && t.url == site && t.clicked == nil) // the page stays
        always = true
        press(t, 10, 30)
        #expect(try await until { opened.last == "meet:1" })
        #expect(b.tabs.count == 1 && asked.count == 2)
        press(t, 10, 30) // "always": no question any more
        #expect(try await until { opened.count == 3 })
        #expect(asked.count == 2 && SitePermissions.all["127.0.0.1|open:meet"] == true)

        // Nobody opens it, or it would run something: said, not done.
        for (y, word) in [(50.0, "nobody"), (70, "ssh"), (90, "odd")] {
            press(t, 10, y)
            #expect(try await until { b.toast?.contains(word) == true }, "\(word)")
        }
        #expect(opened.count == 3 && asked.count == 2)

        // A frame: when the click was in it, not after one elsewhere.
        always = false
        press(t, 10, 130)
        #expect(try await until { opened.last == "meet:framed" })
        #expect(asked.last == "localhost wants to open Calculator")
        press(t, 200, 190)
        quietly(t, "document.querySelector('iframe').contentWindow.postMessage(1, '*')")
        try await Task.sleep(for: .milliseconds(400))
        #expect(opened.count == 4)

        // A new tab that only led there closes again.
        press(t, 10, 150)
        #expect(try await until { opened.last == "meet:redirected" && b.tabs.count == 1 })
        // The page a click opened may go there, once.
        press(t, 10, 110)
        try await show(t, "Meeting")
        #expect(try await until { opened.last == "meet:2" })
        try await Task.sleep(for: .milliseconds(800))
        #expect(opened.count == 6)

        // An agent's tab never.
        t.load(site)
        try await show(t, "A")
        t.agent = true
        press(t, 10, 10)
        #expect(try await until { t.notes.contains { $0.contains("mailto") } })
        // Nor an agent's click in the user's own tab.
        t.agent = false
        Input.mouse(.click(), t.webView, x: 10, y: 10, width: t.webView.bounds.width)
        try await Task.sleep(for: .milliseconds(400))
        #expect(opened.count == 6)
    }

    // MARK: Pages and files

    @Test func attachmentsAreDownloaded() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let (path, asks) = (UserDefaults.standard.object(forKey: Prefs.downloadsPath), UserDefaults.standard.object(forKey: Prefs.askWhereToSave))
        UserDefaults.standard.set(dir.path, forKey: Prefs.downloadsPath)
        UserDefaults.standard.set(false, forKey: Prefs.askWhereToSave)
        defer { UserDefaults.standard.set(path, forKey: Prefs.downloadsPath); UserDefaults.standard.set(asks, forKey: Prefs.askWhereToSave); try? FileManager.default.removeItem(at: dir) }
        let (p, _, port) = try await serve(["/a": ["<title>A</title><body style='margin:0'><a href=/note target=_blank style='display:block;height:50px'>x</a>"], "/inline": ["Content-Disposition: inline; filename=\"attachment.html\"", "<title>Inline</title>"],
                                            "/bill": ["Content-Disposition: Attachment; filename=\"bill.html\"", "<title>Ran</title>"], "/note": ["Content-Type: text/plain", "Content-Disposition: attachment", "hello"]])
        defer { p.terminate() }
        let t = Samesame.Tab(url: URL(string: "http://127.0.0.1:\(port)/a")!)
        b.add(t, select: true)
        try await show(t, "A")
        for (n, page) in ["bill", "note"].enumerated() {
            t.load(URL(string: "http://127.0.0.1:\(port)/\(page)")!)
            #expect(try await until { b.downloads.count == n + 1 && b.downloads[0].done })
        }
        #expect(try String(contentsOf: dir.appending(path: "bill.html"), encoding: .utf8) == "<title>Ran</title>")
        #expect(t.title == "A" && t.loadError == nil)
        // A tab opened for the file alone closes again, and the file still comes.
        let w = FrontWindow(t.webView)
        defer { w.close() }
        press(t)
        #expect(try await until { b.downloads.count == 3 && b.downloads[0].done && b.tabs.count == 1 })
        t.load(URL(string: "http://127.0.0.1:\(port)/inline")!)
        try await show(t, "Inline")
    }

    @Test func passwordIsOfferedAfterSigningIn() async throws {
        var asked: [String] = []
        let (saved, never) = (Passwords.saved, UserDefaults.standard.object(forKey: Passwords.neverKey))
        defer { NSAlert.answer = nil; Passwords.saved = saved; UserDefaults.standard.set(never, forKey: Passwords.neverKey) }
        Passwords.saved = { _ in nil }
        NSAlert.answer = { asked.append($0.messageText + " " + $0.informativeText); return .alertSecondButtonReturn }
        let form = "<form method=post action='/ACTION'><input id=u type=email name=email value='me@a.example'><input id=p type=password name=p value=secret><button type=button id=eye onclick=\"p.type = 'text'\">Show</button><button id=go>In</button></form>"
        let (p, _, port) = try await serve(["/good": ["<title>Sign in</title>" + form.replacing("ACTION", with: "home")], "/bad": ["<title>Sign in</title>" + form.replacing("ACTION", with: "again")],
                                            "/home": ["<title>Home</title>welcome"], "/again": ["<title>Again</title>" + form]])
        defer { p.terminate() }
        Web.reinstall()
        let t = Samesame.Tab(url: URL(string: "http://localhost:\(port)/good")!)
        b.add(t, select: true)
        try await show(t, "Sign in")
        _ = try await t.webView.evaluateJavaScript("document.getElementById('eye').click()")
        try await Task.sleep(for: .milliseconds(300))
        #expect(t.signIn == nil && asked.isEmpty)
        _ = try await t.webView.evaluateJavaScript("document.getElementById('go').click()")
        try await show(t, "Home")
        #expect(try await until { asked == ["Save password for localhost? me@a.example"] })
        #expect(t.signIn == nil) // nothing is kept after the answer
        // The site asks again: that wasn't the password.
        t.load(URL(string: "http://localhost:\(port)/bad")!)
        try await show(t, "Sign in")
        _ = try await t.webView.evaluateJavaScript("document.getElementById('go').click()")
        #expect(try await until { t.signIn != nil })
        try await show(t, "Again")
        #expect(try await until { t.signIn == nil })
        #expect(asked.count == 1)
    }

    @Test func readerKeepsItsLookUnderCSP() async throws {
        let before = Reader.library
        defer { Reader.library = before }
        Reader.library = try String(contentsOf: URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Resources/readability.js"), encoding: .utf8)
        let story = "<title>Harbour</title><article><h1>Harbour</h1>" + String(repeating: "<p>" + String(repeating: "The harbour was quiet that morning and the boats had not gone out. ", count: 12) + "</p>", count: 3) + "</article>"
        let (p, _, port) = try await serve(["/csp": ["Content-Security-Policy: default-src 'self'; style-src 'self'; script-src 'self'; require-trusted-types-for 'script'", story]])
        defer { p.terminate() }
        let t = Samesame.Tab(url: URL(string: "http://127.0.0.1:\(port)/csp")!)
        b.add(t, select: true)
        try await show(t, "Harbour")
        Reader.toggle(t, b)
        #expect(try await until { t.reader })
        let look = try await t.webView.callAsyncJavaScript("const r = document.getElementById('__ssReader').shadowRoot; return getComputedStyle(r.querySelector('.page')).paddingTop + ' ' + getComputedStyle(r.querySelector('.close')).position", contentWorld: .defaultClient) as? String
        #expect(look == "72px fixed")
    }

    @Test func sourceStaysWhereThePageIs() async throws {
        let left = { (try? FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path))?.filter { $0.hasPrefix("source-") }.count ?? 0 }
        let before = left()
        let (p, _, port) = try await serve(["/a": ["<title>A</title><p>private words</p><script>1</script>"]])
        defer { p.terminate() }
        let t = Samesame.Tab(url: URL(string: "http://127.0.0.1:\(port)/a")!, isPrivate: true)
        b.add(t, select: true)
        try await show(t, "A")
        b.viewSource()
        #expect(try await until { b.tabs.count == 2 })
        let new = try #require(b.selected)
        #expect(new !== t && new.isPrivate && left() == before)
        #expect(try await until { await js(new, "document.body.innerText").contains("<p>private words</p><script>1</script>") })
        #expect(new.displayTitle == "Source of 127.0.0.1")
        new.webView.stopLoading()
        #expect(b.makeSession().tabs.isEmpty)
    }

    @Test func extensionOpensItsOwnPage() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "own-page-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data(#"{"manifest_version":3,"name":"Own","version":"1","description":"x","background":{"service_worker":"b.js"}}"#.utf8).write(to: dir.appending(path: "manifest.json"))
        try Data("(globalThis.browser ?? chrome).tabs.create({ url: 'hello.html', active: true })".utf8).write(to: dir.appending(path: "b.js"))
        try Data("<title>Hello page</title>".utf8).write(to: dir.appending(path: "hello.html"))
        Extensions.shared.start(b)
        await Extensions.shared.add(dir)
        defer { Extensions.shared.remove(Extensions.resolve(dir).path) }
        #expect(try await until(10) { b.tabs.contains { $0.title == "Hello page" && $0.loadError == nil } }, "\(b.tabs.map { [$0.title, $0.url?.absoluteString ?? "", $0.loadError?.detail ?? ""] })")
    }

    @Test func aPageThatKeepsCrashingStops() async throws {
        let (p, seen, port) = try await serve(["/a": ["<title>A</title>"]])
        defer { p.terminate() }
        let t = Samesame.Tab(url: URL(string: "http://127.0.0.1:\(port)/a")!)
        b.add(t, select: true)
        try await show(t, "A")
        for n in 1...3 {
            t.webViewWebContentProcessDidTerminate(t.webView)
            if n < 3 { #expect(try await until { seen.all.filter { $0 == "/a" }.count == n + 1 }); try await show(t, "A") }
        }
        #expect(try await until { t.loadError != nil })
        #expect(t.loadError?.title == "This page keeps crashing")
        #expect(seen.all.filter { $0 == "/a" }.count == 3)
        t.reload() // the button
        #expect(try await until { t.loadError == nil && seen.all.filter { $0 == "/a" }.count == 4 })
    }

    @Test func httpsIsTriedAndPrivacyAsked() async throws {
        for (address, tried) in [("http://example.com/", true), ("http://localhost:3000/", false), ("http://192.168.1.1/", false), ("http://8.8.8.8/", false), ("http://nas.local/", false), ("http://router/", false), ("http://[::1]/", false)] {
            #expect(Samesame.Tab.triesHTTPS(URL(string: address)) == tried, "\(address)")
        }
        guard #available(macOS 27, *) else { return }
        let (p, _, port) = try await serve(["/a": ["<title>A</title>"]])
        defer { p.terminate() }
        let t = Samesame.Tab(url: URL(string: "http://localhost:\(port)/a")!)
        b.add(t, select: true)
        try await show(t, "A")
        #expect(t.url?.scheme == "http" && t.preferences?.preferredHTTPSNavigationPolicy == .keepAsRequested)
        #expect(await js(t, "navigator.globalPrivacyControl") == "true")
    }
}
