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
}
