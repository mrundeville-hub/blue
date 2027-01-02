import SwiftUI
import Testing
import WebKit
@testable import Samesame

/// What agents must reach on real sites: shadow DOM, frames of other sites, things that need a real click,
/// overlays, questions a page asks, popups, and pages that don't load.
@MainActor @Suite(.serialized) struct AgentReachTests {
    let b = Browser(persist: false)
    init() { Agent.carried = [:] } // what one test read would have the next one asked

    /// An agent tab showing `html`, and a caller of its tools.
    func open(_ html: String) async throws -> (Samesame.Tab, @MainActor (String, [String: Any]) async throws -> String) {
        Agent.browser = b
        let t = Samesame.Tab(url: nil, lazy: true)
        t.agent = true
        b.add(t, select: false)
        Stage.hold(t)
        let before = Agent.mark(t)
        t.webView.loadHTMLString(html, baseURL: nil)
        await Agent.settle(t, since: before)
        return (t, { tool, a in try await Agent.gated(tool, a.merging(["tab": t.num]) { x, _ in x }).0 })
    }

    @Test func shadowDOM() async throws {
        let (_, call) = try await open("""
            <my-card></my-card><script>const s = document.querySelector('my-card').attachShadow({mode:'open'});
            s.innerHTML = '<button>Deep</button><input placeholder=Note><p>inner text</p>'; const [k, i] = [s.querySelector('button'), s.querySelector('p')];
            k.onclick = e => { i.textContent = 'pressed ' + e.isTrusted }</script>
            """)
        #expect(try await call("snapshot", [:]).contains(#"button "Deep""#))
        #expect(try await call("click", ["ref": "Deep"]).contains("pressed true")) // a real, trusted click
        #expect(try await call("type", ["ref": "Note", "text": "hi"]).contains(#"value="hi""#))
        #expect(try await call("text", [:]).contains("pressed true"))
        // Components listen outside the shadow root; Enter must be a real one too.
        let (_, form) = try await open("""
            <x-search></x-search><p id=r></p><script>const h = document.querySelector('x-search'); h.attachShadow({mode:'open'}).innerHTML = '<div role=combobox aria-label=Find><input></div>';
            h.addEventListener('input', e => r.textContent = 'heard ' + e.composedPath()[0].value); h.addEventListener('keydown', e => { if (e.key === 'Enter' && e.isTrusted) r.textContent += ' sent' })</script>
            """)
        #expect(try await form("type", ["ref": "Find", "text": "cats"]).contains("heard cats"))
        #expect(try await Agent.run("type", ["ref": "Find", "text": "dogs", "submit": true, "tab": b.tabs[0].num]).0.contains("heard dogs sent"))
    }

    @Test func framesOfOtherSites() async throws {
        // data: frames have an origin of their own, so the page can't look inside — like a payment form.
        let deepest = "<button onclick=\"this.textContent='Paid '+event.isTrusted\">Pay</button>"
        let inner = "<body style='margin:0'><p style='height:300px'>x</p><input placeholder='Card number'><iframe style='border:7px solid;width:200px;height:80px' src=\"data:text/html,\(deepest.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!)\"></iframe>"
        let (t, call) = try await open("""
            <p style="height:1200px">top</p><button>Pay later</button>
            <iframe style="margin:30px;border:3px solid;padding:5px;width:400px;height:200px" src="data:text/html,\(inner.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!)"></iframe>
            <iframe width=1 height=1 src="data:text/html,<button>tracker</button>"></iframe>
            """)
        try await Task.sleep(for: .milliseconds(400)) // the nested frame
        let page = try await call("snapshot", [:])
        let ref = try #require(page.firstMatch(of: /\[(f\d+e\d+)\] button "Pay"/)).1
        #expect(page.contains("Card number") && !page.contains("tracker"))
        let card = try #require(page.firstMatch(of: /\[(f\d+e\d+)\] textbox "Card number"/)).1
        await #expect(throws: AgentError.self) { try await call("type", ["ref": "Card number", "text": "4242"]) }
        await #expect(throws: AgentError.self) { try await call("click", ["ref": String(ref)]) } // paying is refused, in a frame too
        // Past the refusal, only to see that frames are reached: covered like any card number, and scrolled two frames deep.
        #expect(try await Agent.run("type", ["ref": String(card), "text": "4242", "tab": t.num]).0.contains(#"value="••""#))
        let paid = try await Agent.run("click", ["ref": String(ref), "tab": t.num]).0
        #expect(paid.contains("Paid true"))
    }

    @Test func coveredControlsAndLists() async throws {
        let (_, call) = try await open("""
            <button onclick="done.textContent='ok'">Next</button><p id=done></p><select aria-label=City><option>Oslo<option>Rome</select>
            <div id=c role=dialog style="position:fixed;inset:0;background:#fff">We use cookies <button onclick="c.remove()">Accept all</button></div>
            """)
        await #expect { try await call("click", ["ref": "Next"]) } throws: { "\($0)".contains("covered by") && "\($0)".contains("cookies") }
        #expect(try await call("click", ["ref": "Accept all"]).contains("gone:"))
        #expect(try await call("click", ["ref": "Next"]).contains(#"text "ok""#))
        await #expect { try await call("click", ["ref": "City"]) } throws: { "\($0)".contains("Rome") } // would open a macOS menu
        #expect(try await call("type", ["ref": "City", "text": "Rome"]).contains(#"value="Rome""#))
    }

    @Test func hoverOpensMenus() async throws {
        let (t, call) = try await open("""
            <style>.m .s{display:none}.m:hover .s{display:block}</style><div class=m tabindex=0>Products<div class=s><button onclick="r.textContent='went'">Inner</button></div></div>
            <button onmouseover="r.textContent='over '+event.isTrusted">Point</button><p id=r></p>
            """)
        #expect(try await call("hover", ["ref": "Products"]).contains(#"button "Inner""#))
        #expect(try await call("click", ["ref": "Inner"]).contains("went"))
        #expect(try await call("hover", ["ref": "Point"]).contains("over true"))
        #expect(t.webView.window?.isKeyWindow == false) // only for the moment WebKit asked
    }

    @Test func otherClicks() async throws {
        let (t, call) = try await open("""
            <body style="margin:0"><canvas id=c width=300 height=100 style="display:block" onclick="r.textContent='drawn '+event.offsetX+','+event.offsetY"></canvas>
            <button ondblclick="r.textContent='double'">Twice</button><button oncontextmenu="event.preventDefault();r.textContent='menu '+event.buttons">Context</button><p>Plain words</p>
            <button onclick="r.textContent='shift '+event.shiftKey+' alt '+event.altKey">Keys</button><input type=file style="position:absolute;left:400px;top:0;width:200px;height:40px">
            <button style="position:absolute;left:700px;top:0;width:100px;height:40px" onclick="r.textContent='by its place'">Placed</button><button style="position:absolute;left:900px;top:0;width:100px;height:40px">Buy now</button>
            <iframe style="position:absolute;left:400px;top:100px;border:5px solid;padding:3px" srcdoc="<body style='margin:0'><button style='width:100px;height:40px' onclick='this.textContent=&quot;inner pressed&quot;'>In</button>"></iframe><p id=r></p>
            """)
        try await Task.sleep(for: .milliseconds(200))
        #expect(try await call("click", ["ref": "Twice", "how": "double"]).contains("double"))
        #expect(try await call("click", ["ref": "Context", "how": "right"]).contains("menu"))
        #expect(try await call("click", ["ref": "Keys", "how": "shift+alt"]).contains("shift true alt true"))
        await #expect(throws: AgentError.self) { try await call("click", ["ref": "Keys", "how": "gently"]) }
        await #expect(throws: AgentError.self) { try await call("click", [:]) }
        // A picture's pixels are the numbers `at` takes.
        let jpeg = try #require(try await Agent.gated("screenshot", ["tab": t.num]).1), shot = try #require(NSBitmapImageRep(data: jpeg))
        #expect(shot.pixelsWide == Int(Agent.shotWidth(t)))
        #expect(try await call("click", ["at": "750,20"]).contains("by its place"))
        #expect(try await call("click", ["at": "428,128"]).contains("inner pressed"))
        await #expect(throws: AgentError.self) { try await call("click", ["at": "500,20"]) } // a file chooser
        await #expect(throws: AgentError.self) { try await call("click", ["at": "950,20"]) } // paying, by its place too
        await #expect(throws: AgentError.self) { try await call("click", ["at": "here"]) }
        // Nobody can tell what a drawing's buttons do: asked, and judged by where the page is.
        #expect(try await asks(t, "click", ["at": "120,60", "ref": Agent.under(t, "120,60").ref])?.kind == "drawing")
        #expect(try await Agent.run("click", ["at": "120,60", "ref": Agent.under(t, "120,60").ref, "tab": t.num]).0.contains("drawn 120,60"))
    }

    @Test func aLinkInATabOfItsOwn() async throws {
        let (t, call) = try await open("<a href='data:text/plain,there'>Local</a> <a href='http://127.0.0.1:9/x'>Away</a>")
        let before = b.tabs.count, front = b.selectedID
        #expect(try await call("click", ["ref": "Away", "how": "cmd+shift"]).contains("It opened tab"))
        #expect(b.tabs.count == before + 1 && b.selectedID == front && b.agentTabs.contains { $0.openedBy == t.num })
        #expect(try await call("click", ["ref": "Local", "how": "right"]).contains("no menu of its own"))
    }

    @Test func ticksAreFoundAtOnce() async throws {
        let (_, call) = try await open("<label><input type=radio name=p>Small</label><label><input type=radio name=p>Large</label><label><input type=checkbox>Terms</label>")
        let start = Date.now
        #expect(try await call("fill", ["fields": ["Large": true, "Terms": true]]).contains(#"radio "Large" checked"#))
        #expect(Date.now.timeIntervalSince(start) < 1.5)
    }

    @Test func questionsThePageAsks() async throws {
        let (t, call) = try await open("""
            <button onclick="r.textContent='answer '+confirm('Leave without saving?')">Leave</button>
            <button onclick="alert('Saved!');r.textContent='after'">Save</button><button onclick="r.textContent='name '+prompt('Your name?')">Name</button><p id=r></p>
            """)
        let start = Date.now
        #expect(try await call("click", ["ref": "Leave"]).contains("Leave without saving?"))
        #expect(Date.now.timeIntervalSince(start) < 2) // the page is frozen, the agent isn't
        #expect(try await call("dialog", ["accept": true]).contains("answer true"))
        #expect(try await call("click", ["ref": "Save"]).contains("Saved!"))
        _ = try await call("click", ["ref": "Name"])
        #expect(try await call("dialog", ["accept": true, "text": "Ana"]).contains("name Ana"))
        #expect(t.dialog == nil)
        t.dialog = PageDialog("Delete everything?", isPrompt: false)
        #expect(try await Agent.approvalNeeded("dialog", ["accept": true, "tab": t.num]) != nil)
        #expect(try await Agent.approvalNeeded("dialog", ["accept": false, "tab": t.num]) == nil)
    }

    @Test func keysAndSearch() async throws {
        let (t, call) = try await open("""
            <input name=q placeholder="Search docs"><textarea placeholder="Message"></textarea><p id=r></p>
            <script>addEventListener('keydown', e => { r.textContent += ' ' + e.key + (e.metaKey ? '+cmd' : '') + (e.isTrusted ? '' : ' fake') })</script>
            """)
        #expect(try await call("press", ["key": "Enter", "ref": "Search docs"]).contains("Enter"))
        #expect(try await call("press", ["key": "ArrowDown"]).contains("ArrowDown"))
        #expect(try await !call("press", ["key": "Escape"]).contains("fake"))
        _ = try await t.webView.evaluateJavaScript("document.body.insertAdjacentHTML('beforeend', '<button>Search docs</button>')") // same name: a field and its button
        #expect(try await call("type", ["ref": "Search docs", "text": "abc"]).contains(#"value="abc""#))
        // Searching is free; the same key in a message box may send it.
        #expect(try await Agent.approvalNeeded("type", ["ref": "Search docs", "text": "x", "submit": true, "tab": t.num]) == nil)
        #expect(try await Agent.approvalNeeded("press", ["ref": "Message", "key": "Enter", "tab": t.num]) != nil)
        _ = try await t.webView.evaluateJavaScript("document.body.insertAdjacentHTML('beforeend', '<textarea name=q aria-label=Google></textarea>')") // Google's search box is a textarea
        #expect(try await Agent.approvalNeeded("type", ["ref": "Google", "text": "x", "submit": true, "tab": t.num]) == nil)
        #expect(throws: (any Error).self) { try Input.parse("Hyper+x") }
    }

    @Test func lateControlsAreWaitedFor() async throws {
        let (_, call) = try await open("""
            <button>Search</button><p id=r></p><script>setTimeout(() => document.body.insertAdjacentHTML('beforeend', '<input placeholder=Search>'), 600);
            setTimeout(() => document.body.insertAdjacentHTML('beforeend', '<button onclick="r.textContent=1">Go</button>'), 900)</script>
            """)
        #expect(try await call("type", ["ref": "Search", "text": "x"]).contains(#"value="x""#)) // the field, not the button that was there first
        #expect(try await call("click", ["ref": "Go"]).contains(#"text "1""#))
    }

    @Test func namesThatFitSeveralThings() async throws {
        let (t, call) = try await open("""
            <a role=button tabindex=0>No address</a><div tabindex=0>Homemade</div><div tabindex=0 id=box>Box <button>Inner</button></div><svg width=20 height=20><a href="/s"><rect width=20 height=20 /></a></svg><label><input type=radio> Search</label><button>Search</button><input placeholder="Search privately"><span id=l>I am human</span><div role=checkbox aria-labelledby=l tabindex=0>&nbsp;&nbsp;&nbsp;</div>
            """)
        #expect(try await call("type", ["ref": "Search", "text": "x"]).contains(#"textbox "Search privately" value="x""#))
        #expect(try await call("snapshot", [:]).contains(#"button "No address""#)) // used to fail the whole snapshot
        #expect(try await call("snapshot", ["query": "homemade"]).contains(#"button "Homemade""#))
        #expect(try await !call("snapshot", ["query": "box inner"]).contains("[")) // a focusable box isn't a button
        #expect(try await call("snapshot", ["query": "human"]).contains(#"checkbox "I am human""#))
        #expect(try await Agent.approvalNeeded("type", ["ref": "Search", "text": "x", "submit": true, "tab": t.num]) == nil)
    }

    @Test func popupsStayWithTheAgent() async throws {
        let (_, call) = try await open("<button onclick=\"window.open('about:blank')\">Open report</button>")
        let shown = b.selectedID
        #expect(try await call("click", ["ref": "Open report"]).contains("It opened tab"))
        #expect(b.selectedID == shown && b.tabs.filter(\.agent).count == 2)
    }

    /// Without Apple's entitlement no page may think passkeys work, or Google offers one that can't be used.
    @Test func passkeysAreNotPromised() async throws {
        #expect(!Passkeys.allowed)
        Web.install(boosts: [:])
        let (t, _) = try await open("<iframe srcdoc='<p>x</p>'></iframe>")
        t.webView.loadHTMLString("<iframe srcdoc='<p>x</p>'></iframe>", baseURL: URL(string: "https://example.com"))
        try await Task.sleep(for: .milliseconds(500))
        let r = try await t.webView.callAsyncJavaScript("""
            const inner = document.querySelector('iframe').contentWindow;
            const why = await navigator.credentials.get({publicKey: {challenge: new Uint8Array(8)}}).catch(e => e.name);
            return [typeof PublicKeyCredential, 'PublicKeyCredential' in window, typeof inner.PublicKeyCredential, why].join()
            """, contentWorld: .page) as? String
        #expect(r == "undefined,false,undefined,NotSupportedError")
    }

    @Test func pagesThatNeedTheUser() async throws {
        let (t, call) = try await open("<form><input name=user><input type=password></form>")
        #expect(try await call("snapshot", [:]).contains("The page asks for a password"))
        let mine = Samesame.Tab(url: nil, lazy: true)
        b.add(mine, select: true)

        // The user signs in: the page moves on and so does the agent, without a click on Done.
        async let answer = Agent.handoff(t, "Sign in")
        while b.handoffs.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        let h = try #require(b.handoffs.first)
        #expect(h.reason == "Sign in" && t.agentDoing == "Waiting for you")
        b.take(h)
        #expect(b.selectedID == t.id)
        try await Task.sleep(for: .milliseconds(1300))
        t.webView.loadHTMLString("<button>Inbox</button>", baseURL: nil)
        let done = try await answer
        #expect(done.contains("the user is done") && done.contains("Inbox"))
        #expect(b.handoffs.isEmpty && b.selectedID == mine.id) // back where the user was

        // Not yet, then no.
        #expect(try await Agent.handoff(t, "Pick a seat", wait: 0.05).contains("hasn't finished"))
        #expect(b.handoffs.count == 1)
        b.finish(b.handoffs[0], .done) // between two calls
        #expect(try await Agent.handoff(t, "Pick a seat").contains("the user is done"))
        async let refused = Agent.handoff(t, "Pick a seat")
        try await Task.sleep(for: .milliseconds(100))
        b.dropQuestions(from: "some other chat")
        #expect(b.handoffs.count == 1)
        b.dropQuestions(from: nil)
        do { _ = try await refused; Issue.record("a refused handoff must fail") } catch { #expect(error is AgentError) }

        for (html, need) in [("<input autocomplete=one-time-code>", "a code"), ("<input name=sms_code>", "a code"), ("<input name=promo_code>", ""), ("<input type=password hidden>", ""),
                             ("<iframe width=304 height=78 src='https://www.google.com/recaptcha/api2/anchor?size=normal'></iframe>", "a captcha")] {
            t.webView.loadHTMLString(html, baseURL: nil)
            try await Task.sleep(for: .milliseconds(150))
            #expect(await Agent.needs(t) == need, "\(html)")
        }
        for (u, yes) in [("https://accounts.google.com/v3/signin", true), ("https://github.com/login", true), ("https://github.com/sessions/two-factor/app", true), ("https://mail.google.com/mail", false), ("https://a.com/authors", false)] {
            #expect(Agent.isSignIn(URL(string: u)) == yes, "\(u)")
        }
    }

    @Test func questionsWaitInLine() async throws {
        async let one = b.askAgent("first", host: "a.com")
        async let two = Agent.$session.withValue("chat") { await b.askAgent("second", host: "b.com", always: false) }
        while b.agentApprovals.count < 2 { try await Task.sleep(for: .milliseconds(10)) }
        b.dropQuestions(from: "chat") // only that chat's
        let second = await two
        #expect(!second && b.agentApprovals.map(\.text) == ["first"])
        b.agentApproval?.answer(.always)
        let first = await one
        #expect(first)
        #expect(await b.askAgent("again", host: "a.com"))
    }

    /// The sidebar's player: names, cover and track buttons come from the page's Media Session.
    @Test func playerKnowsTheTrack() async throws {
        Web.reinstall()
        let (t, _) = try await open("""
            <p id=log></p><script>
            navigator.mediaSession.metadata = new MediaMetadata({ title: 'Blue', artist: 'Yves', artwork: [{ src: 'https://a.example/s.png', sizes: '96x96' }, { src: 'https://a.example/l.png', sizes: '512x512' }] });
            navigator.mediaSession.setActionHandler('nexttrack', e => log.textContent = 'went ' + e.action);
            </script>
            """)
        #expect(await t.track() == Track(title: "Blue", artist: "Yves", art: "https://a.example/l.png", previous: false, next: true, seekable: false))
        t.skip(1)
        try await Task.sleep(for: .milliseconds(100))
        #expect(try await t.webView.evaluateJavaScript("log.textContent") as? String == "went nexttrack")
        #expect(Track(art: "file:///etc/passwd").cover == nil)

        let other = Samesame.Tab(url: nil, lazy: true)
        b.add(other, select: true)
        t.isPlaying = true
        #expect(b.playingAway.map(\.id) == [t.id])
        b.selectedID = t.id
        #expect(b.playingAway.isEmpty)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["SNAP"] != nil)) func playerCard() async throws {
        let t = Samesame.Tab(url: URL(string: "https://music.youtube.com/watch"), title: "Blue Monochrome", lazy: true)
        t.isPlaying = true
        let track = Track(title: "Blue Monochrome in three parts", artist: "Yves K", previous: true, next: true, seekable: true)
        for dark in [false, true] {
            try await snap("player-\(dark ? "dark" : "light")", CGSize(width: 230, height: 120), dark: dark,
                           VStack { PlayerCard(tab: t, others: [], track: track); PlayerCard(tab: t, others: [], track: track, hover: true) }.padding(8))
        }
    }

    /// The sidebar's pill: who works on which page, and what stays listed after a tab closes.
    @Test func sidebarKnowsWhatAgentsDo() async throws {
        Agent.browser = b
        _ = await Agent.handle(#"{"tool":"open","args":{"url":"http://localhost:49151/one"},"client":"codex-mcp-client"}"#)
        let t = try #require(b.agentTabs.first)
        #expect(t.agentName == "Codex" && t.agentDoing == nil && b.agentsWorking && b.agentEarlier.isEmpty)
        #expect(Agent.doing("click", ["ref": "Next"]) == "Clicking “Next”" && Agent.doing("click", ["ref": "f1e3"]) == "Clicking")
        let during = await Agent.showing("Reading", on: t) { t.agentDoing }
        #expect(during == "Reading" && t.agentDoing == nil)
        b.tidyAgents(now: .now + 3000)
        #expect(b.agentTabs.count == 1)
        b.tidyAgents(now: .now + 3700) // left an hour ago: closed, still listed
        #expect(b.agentTabs.isEmpty)
        #expect(b.agentEarlier.map(\.url.path) == ["/one"])
        b.tidyAgents(now: .now + 7300)
        #expect(b.agentEarlier.isEmpty)
    }

    /// SNAP=1: draws a view as it looks in a window, to /tmp/snap-NAME.png.
    func snap(_ name: String, _ size: CGSize, dark: Bool, _ view: some View) async throws {
        let w = NSWindow(contentRect: CGRect(origin: CGPoint(x: -4000, y: 0), size: size), styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        w.contentView = NSHostingView(rootView: view.environment(b).frame(width: size.width, height: size.height).background(.background))
        w.orderFrontRegardless()
        try await Task.sleep(for: .milliseconds(400))
        let v = try #require(w.contentView), rep = try #require(v.bitmapImageRepForCachingDisplay(in: v.bounds))
        v.cacheDisplay(in: v.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])!.write(to: URL(filePath: "/tmp/snap-\(name).png"))
        w.orderOut(nil)
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["SNAP"] != nil)) func chatPanel() async throws {
        let t = Samesame.Tab(url: URL(string: "https://github.com/a/b"), title: "a/b: a small library", lazy: true)
        b.add(t, select: false)
        b.chat.items = [.init(role: .user, text: "Какие задачи тут самые простые?"), .init(role: .tool, text: "Reading the page"), .init(role: .tool, text: "Clicking “Issues”"),
                        .init(role: .tool, text: "Reading the page"),
                        .init(role: .assistant, text: "Вот **три простые** задачи:\n\n1. [Опечатка в README](https://github.com/a/b/issues/1): одна строка\n2. Тест для `parse()`, пример уже есть\n   - нужен только вход с пустой строкой\n\n## С чего начать\nЗапусти тесты:\n```\nswift test --filter Parse\n```"),
                        .init(role: .user, text: "Открой первую"), .init(role: .error, text: "The agent declined this request.")]
        try await snap("chat-light", CGSize(width: 340, height: 640), dark: false, ChatView())
        try await snap("chat-dark", CGSize(width: 340, height: 640), dark: true, ChatView())
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["SNAP"] != nil)) func agentList() async throws {
        func chat(_ title: String, _ last: ChatSession.Item, running: Bool = false) -> ChatSession {
            let c = ChatSession()
            c.items = [.init(role: .user, text: title), last]
            c.running = running
            return c
        }
        let mail = chat("Which mail needs a reply?", .init(role: .assistant, text: "**Two**: from the bank and from Anna"))
        mail.unseen = true
        b.tasks = [chat("Compare prices for a desk lamp", .init(role: .tool, text: "Reading the page"), running: true), mail,
                   chat("Book a table for tonight", .init(role: .error, text: "The agent declined this request."))]
        let t = Samesame.Tab(url: URL(string: "https://example.com"), title: "Desk lamps", lazy: true)
        (t.agent, t.agentName) = (true, "Codex")
        b.add(t, select: false)
        for dark in [false, true] {
            try await snap("tasks-\(dark ? "dark" : "light")", CGSize(width: 230, height: 300), dark: dark, VStack { Spacer(); AgentList(tasks: b.tasks, tabs: [t], earlier: [], pin: {}, close: {}); AgentPill() }.padding(8))
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["SNAP"] != nil)) func appearance() async throws {
        let look = Look()
        defer { for k in Look.keys { UserDefaults.standard.removeObject(forKey: k) } }
        for (i, name) in ["Trees — Wikipedia", "Inbox", "A fairly long title that has to be cut"].enumerated() {
            let t = Samesame.Tab(url: URL(string: "https://site\(i).example/"), title: name, lazy: true)
            t.kind = i == 0 ? .favorite : .today
            b.add(t, select: false)
        }
        b.handoffs = [Handoff(tab: b.tabs[1], agent: "Codex", reason: "Sign in to example.com", session: "")]
        b.agentVisits = [AgentVisit(url: URL(string: "https://a.example")!, title: "A", agent: "Codex", date: .now)]
        Material.folder = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Resources/themes")
        look.apply(Paint.presets[1].paint)
        try await snap("look-settings", CGSize(width: 700, height: 1000), dark: false, AppearanceSettings())
        try await snap("look-low", CGSize(width: 700, height: 420), dark: true, AppearanceSettings())
        for (n, dark) in [("Blue", false), ("Paper", true), ("Dusk", false), ("Night", false), ("Tokyo Night", false), ("Catppuccin", false), ("Latte", true), ("Dracula", false), ("Mist", true)] {
            look.apply(try #require(Paint.presets.first { $0.name == n }).paint)
            try await snap("look-\(n)", CGSize(width: 560, height: 360), dark: dark, BrowserView())
        }
    }

    /// SNAP=1 draws the failure screen to /tmp for a look.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SNAP"] != nil)) func failureScreen() throws {
        for (name, code) in [("offline", NSURLErrorNotConnectedToInternet), ("cert", NSURLErrorServerCertificateUntrusted)] {
            let e = try #require(LoadError(NSError(domain: NSURLErrorDomain, code: code), tried: URL(string: "https://example.com")))
            let r = ImageRenderer(content: LoadErrorView(error: e) {}.frame(width: 640, height: 420).environment(\.colorScheme, .dark))
            r.scale = 2
            let image = try #require(r.cgImage)
            try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(to: URL(filePath: "/tmp/fail-\(name).png"))
        }
    }

    @Test func pagesThatDontLoad() async throws {
        Agent.browser = b
        let answer = try await Agent.gated("open", ["url": "http://localhost:49151/x"]).0 // nothing listens there
        #expect(answer.contains("Can't connect to localhost"))
        let t = try #require(b.tabs.first)
        #expect(t.loadError?.offline == false && t.url?.absoluteString == "http://localhost:49151/x")
        func error(_ code: Int, _ domain: String = NSURLErrorDomain) -> LoadError? { LoadError(NSError(domain: domain, code: code), tried: URL(string: "https://a.com")) }
        #expect(error(NSURLErrorNotConnectedToInternet)?.offline == true)
        #expect(error(NSURLErrorCancelled) == nil && error(102, "WebKitErrorDomain") == nil) // stopped, or became a download
        t.webView.loadHTMLString("fine", baseURL: nil)
        try await Task.sleep(for: .milliseconds(300))
        #expect(t.loadError == nil)
    }

    /// Agent tools on a real page in a background tab: what an action answers, refs that never retarget, names, forms.
    @Test func agentActionsAnswerWithChanges() async throws {
        let b = Browser(persist: false)
        Agent.browser = b
        let t = Samesame.Tab(url: nil, lazy: true)
        t.agent = true
        b.add(t, select: false)
        Stage.hold(t)
        let before = Agent.mark(t)
        t.webView.loadHTMLString("""
            <title>T</title><button onclick="n.textContent=+n.textContent+1">Add one</button><p>Count <b id=n>0</b></p>
            <button onclick="setTimeout(()=>l.innerHTML='<button>Item A</button>',100)">Load items</button><div id=l></div>
            <button onclick="this.remove()">Vanish</button><button>Row</button><button>Row</button>
            <form onsubmit="event.preventDefault();done.textContent='Sent '+[...new FormData(this).values()].join('/')">
            <label>Name <input name=a></label><label>City <select name=c><option>Oslo<option>Rome</select></label><label><input type=checkbox name=ok value=yes> Agree</label></form><p id=done></p>
            """, baseURL: nil)
        await Agent.settle(t, since: before)
        func call(_ tool: String, _ a: [String: Any]) async throws -> String { try await Agent.gated(tool, a.merging(["tab": t.num]) { x, _ in x }).0 }

        let page = try await call("snapshot", [:])
        let add = try #require(page.firstMatch(of: /\[(e\d+)\] button "Add one"/)).1
        #expect(try await call("snapshot", ["query": "agree"]).contains("checkbox") && !page.contains("Item A"))
        let start = Date.now
        #expect(try await call("click", ["ref": String(add)]).contains("text \"Count 1\""))
        #expect(Date.now.timeIntervalSince(start) < 0.25) // no fixed pause
        let late = try await call("click", ["ref": "Load items"]) // by name; the list comes 100 ms later
        #expect(late.contains(#"button "Item A""#) && late.contains("+ [e"))
        let vanish = try #require(page.firstMatch(of: /\[(e\d+)\] button "Vanish"/)).1
        #expect(try await call("click", ["ref": String(vanish)]).contains("gone: [\(vanish)]"))
        await #expect(throws: (any Error).self) { try await call("click", ["ref": String(vanish)]) } // never another element
        await #expect(throws: (any Error).self) { try await call("click", ["ref": "Row"]) } // two fit: refuses to guess
        #expect(try await call("snapshot", [:]).contains("[\(add)] button \"Add one\"")) // refs are for good
        let filled = try await call("fill", ["fields": ["Name": "Ana", "City": "Rome", "Agree": "true"]])
        #expect(filled.contains(#"value="Ana""#) && filled.contains(#"value="Rome""#) && filled.contains("checked"))
        #expect(try await Agent.approvalNeeded("fill", ["fields": ["Name": "x"], "submit": true, "tab": t.num]) != nil) // sending is asked
        let ran = try await call("run", ["code": "await click({ref: 'Add one', tab: \(t.num)}); await type({ref: 'Name', text: 'Bo', tab: \(t.num)})"])
        #expect(ran.contains("Count 2") && ran.contains(#"value="Bo""#)) // every step's changes, though nothing was returned
        // 200 links can't push the button out of a short listing.
        let many = try await Agent.page(t, """
            document.body.innerHTML = [...Array(200)].map((_, i) => `<a href="/${i}">Link ${i}</a> `).join('') + '<button>Pay</button>'; return listing('', 60)
            """) as? String ?? ""
        #expect(many.contains(#"button "Pay""#) && many.contains("141 more links"))
        #expect(try await Agent.page(t, "return document.visibilityState") as? String == "visible") // not throttled
    }
}

/// The video translation is loaded only for its own sites.
@MainActor @Test func videoSites() {
    Extensions.vot = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Resources/vot").standardizedFileURL.path
    func has(_ s: String) -> Bool { Extensions.hasVideos(URL(string: s)!) }
    #expect(has("https://www.youtube.com/watch?v=1") && has("https://youtube.com/") && has("https://player.vimeo.com/video/1"))
    #expect(!has("https://example.com/") && !has("https://notyoutube.com/") && !has("https://youtube.com.evil.example/") && !has("about:blank"))
}

@MainActor extension AgentReachTests {
    /// The translator isn't there until it is asked for, or always when the user wants that; and goes when no page needs it.
    @Test func theTranslatorWaitsToBeAsked() async throws {
        let was = Extensions.vot, always = UserDefaults.standard.object(forKey: Prefs.videosAlways)
        Extensions.vot = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Resources/vot").standardizedFileURL.path
        let vot = Extensions.vot!, all = Extensions.shared
        UserDefaults.standard.set(false, forKey: Prefs.videosAlways)
        Extensions.shared.start(b)
        let t = Samesame.Tab(url: nil), site = URL(string: "https://vimeo.com/1")!
        b.add(t, select: true)
        defer {
            b.close(t)
            all.dropVideos()
            Extensions.vot = was
            UserDefaults.standard.set(always, forKey: Prefs.videosAlways)
        }
        func go(_ html: String, _ url: URL) async throws { let n = t.commits; t.webView.loadHTMLString(html, baseURL: url); #expect(try await until { t.commits > n && !t.isLoading }) }
        try await go("<title>V</title>", site)
        #expect(t.hasVideos && !t.offersTranslation && all.contexts[vot] == nil) // nothing plays yet
        t.hasMedia = true
        #expect(t.offersTranslation && all.contexts[vot] == nil)
        let asked = Task { await all.translateVideo(in: t) }
        #expect(try await until { all.contexts[vot] != nil })
        #expect(t.translatesVideos && !t.offersTranslation)
        all.dropVideos()
        #expect(all.contexts[vot] != nil)
        try await go("<title>O</title>", URL(string: "https://example.com/")!)
        await asked.value
        #expect(!t.hasVideos && !t.translatesVideos)
        all.dropVideos()
        #expect(all.contexts[vot] == nil)
        UserDefaults.standard.set(true, forKey: Prefs.videosAlways)
        await all.video(site, in: t)
        #expect(all.contexts[vot] != nil && !t.offersTranslation)
    }
}

/// VOT=<youtube address>: the built-in video translation end to end: the address bar's button and an answer from the translator.
@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["VOT"] != nil)) func videoTranslation() async throws {
    Extensions.vot = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Resources/vot").standardizedFileURL.path
    let b = Browser(persist: false)
    Extensions.shared.start(b)
    let t = Samesame.Tab(url: URL(string: ProcessInfo.processInfo.environment["VOT"]!), lazy: true)
    b.add(t, select: true)
    t.loadIfNeeded()
    Stage.hold(t)
    func look(_ what: String) async -> Any? {
        try? await t.webView.evaluateJavaScript("""
            (() => { let r = null; const walk = q => { for (const e of q.querySelectorAll('*')) { if (!r && String(e.className).split(' ').includes('vot-\(what)')) r = e; if (e.shadowRoot) walk(e.shadowRoot) } }; walk(document);
            if (!r) return null; const b = r.getBoundingClientRect(); return [b.x + b.width / 2, b.y + b.height / 2, innerWidth, r.dataset.status || r.parentElement.dataset.status || '', r.textContent, document.querySelector('video').volume] })()
            """)
    }
    for _ in 0..<40 where !t.hasMedia { Stage.hold(t); try await Task.sleep(for: .milliseconds(500)) }
    #expect(Extensions.shared.contexts.isEmpty)
    await Extensions.shared.translateVideo(in: t)
    var status = "", last: [Any] = []
    for _ in 0..<30 where status != "success" && status != "error" {
        Stage.hold(t)
        try await Task.sleep(for: .milliseconds(500))
        last = await look("segmented-button") as? [Any] ?? []
        status = last.count > 3 ? last[3] as? String ?? "" : ""
    }
    print("VOT", last.dropFirst(3).map { "\($0)" })
    #expect(status == "success")
}
