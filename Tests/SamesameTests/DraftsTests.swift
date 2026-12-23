import AppKit
import Testing
import WebKit
@testable import Samesame

/// Text that was typed and lost with its page (Drafts.swift).
@MainActor extension AgentReachTests {
    private static let words = "Five miles of open road\nand a second line"
    private static let site = "https://forum.example/new"

    private func type(_ t: Samesame.Tab, _ field: String, _ text: String = words, in frame: WKFrameInfo? = nil) async throws {
        _ = try await t.webView.callAsyncJavaScript("const f = document.querySelector(field); f.focus(); return document.execCommand('insertText', false, text)", arguments: ["field": field, "text": text], in: frame, contentWorld: .page)
    }
    private func value(_ t: Samesame.Tab, _ field: String) async -> String { await js(t, "(f => f.value ?? f.innerText)(document.querySelector('\(field)'))") }

    @Test func lostTextComesBackOnTheUsersWord() async throws {
        let html = """
            <title>New</title><form action="/send"><input name=subject placeholder=Subject><textarea name=body></textarea><button>Send</button></form><div contenteditable aria-label=Reply></div>
            <script>heard = []; for (const e of ['focusin', 'input', 'change', 'submit', 'selectionchange']) document.addEventListener(e, () => heard.push(e), true)</script>
            """
        let t = try await load(html, Self.site)
        #expect(t.docs.isEmpty) // nobody typed
        try await type(t, "input", "Road trip")
        try await type(t, "textarea")
        try await type(t, "div", "A reply that was never sent")
        #expect(try await until { b.store.drafts.first?.fields.count == 3 })
        // The page is open still: another tab with it has nothing to offer.
        let twin = try await load(html, Self.site)
        try await Task.sleep(for: .seconds(2))
        #expect(twin.drafts.isEmpty)
        b.shut(twin); b.shut(t) // by mistake
        #expect(b.store.drafts.count == 1)

        let other = try await load(html, "https://forum.example/other"), back = try await load(html, Self.site)
        #expect(try await until { !back.drafts.isEmpty })
        #expect(other.drafts.isEmpty)
        #expect(await js(back, "heard.length") == "0") // the page heard nothing
        #expect(await value(back, "textarea").isEmpty)
        #expect(await back.putBack())
        #expect(await value(back, "input") == "Road trip")
        #expect(await value(back, "textarea") == Self.words)
        #expect(await value(back, "div") == "A reply that was never sent")
        #expect(await js(back, "heard.includes('input') + ' ' + heard.includes('submit')") == "true false")
        #expect(back.drafts.isEmpty)
        // It isn't sent yet, so it is kept anew, once.
        #expect(try await until { b.store.drafts.count == 1 && b.store.drafts[0].fields.count == 3 })
        // Sent: gone.
        _ = try await back.webView.evaluateJavaScript("addEventListener('submit', e => e.preventDefault()); document.querySelector('div').textContent = ''; document.querySelector('button').click()")
        #expect(try await until { b.store.drafts.isEmpty })
    }

    @Test func draftsNeverGoOverOtherText() async throws {
        let t = try await load("<textarea name=body></textarea>", Self.site)
        try await type(t, "textarea")
        #expect(try await until { !b.store.drafts.isEmpty })
        b.shut(t)
        let taken = try await load("<textarea name=body>Something else</textarea>", Self.site)
        #expect(try await until { !taken.drafts.isEmpty })
        #expect(await !taken.putBack())
        #expect(await value(taken, "textarea") == "Something else")
        #expect(taken.drafts.count == 1 && b.store.drafts.count == 1) // still there to copy
        _ = try await taken.webView.evaluateJavaScript("document.querySelector('textarea').value = ''")
        #expect(await taken.putBack())
        b.shut(taken)
        // A page that kept it by itself needs no help, and what it shows is looked after again.
        let same = try await load("<textarea name=body>\(Self.words)</textarea>", Self.site)
        #expect(try await until { !same.docs.isEmpty })
        #expect(same.drafts.isEmpty && b.store.drafts.count == 1)
        b.shut(same)
        // No, thanks.
        let no = try await load("<p>The field is gone</p>", Self.site)
        #expect(try await until { !no.drafts.isEmpty })
        no.dropDrafts()
        #expect(no.drafts.isEmpty && b.store.drafts.isEmpty)
    }

    /// Pages that send by script say nothing: the field is empty a moment later, or the page leaves right after the button.
    @Test func sentTextIsForgotten() async throws {
        let html = "<textarea></textarea><button type=button onclick=\"document.querySelector('textarea').value = ''\">Send</button><button type=button id=go onclick=\"location.hash = 'x'\">Go</button><a href=#>Link</a>"
        let t = try await load(html, Self.site)
        try await type(t, "textarea")
        #expect(try await until { !b.store.drafts.isEmpty })
        _ = try await t.webView.evaluateJavaScript("document.querySelector('button').click()")
        #expect(try await until { b.store.drafts.isEmpty })
        try await type(t, "textarea")
        #expect(try await until { !b.store.drafts.isEmpty })
        _ = try await t.webView.evaluateJavaScript("document.querySelector('#go').click(); 1")
        t.webView.loadHTMLString("<p>Thanks", baseURL: URL(string: "https://forum.example/thanks"))
        #expect(try await until { b.store.drafts.isEmpty })
        // Left without a button: kept, with the last words.
        let left = try await load(html, Self.site)
        try await type(left, "textarea")
        left.webView.loadHTMLString("<p>Elsewhere", baseURL: URL(string: "https://forum.example/else"))
        #expect(try await until { b.store.drafts.first?.page == Self.site })
    }

    @Test func secretsAreNotKept() async throws {
        let letters = "some text of twenty letters", number = "1234 5678 9012 3456 789"
        let pages: [(html: String, field: String, text: String)] = [
            ("<textarea></textarea>", "textarea", Self.words), // the only one kept
            ("<input type=password><textarea></textarea>", "textarea", Self.words), ("<input autocomplete=cc-number><textarea></textarea>", "textarea", Self.words),
            ("<textarea autocomplete=off></textarea>", "textarea", Self.words), ("<form autocomplete=off><textarea></textarea></form>", "textarea", Self.words),
            ("<textarea placeholder='Your recovery phrase'></textarea>", "textarea", Self.words), ("<textarea style='-webkit-text-security: disc'></textarea>", "textarea", Self.words),
            ("<input name=cardNumber>", "input", letters), ("<input id=otp-code>", "input", letters), ("<label>Код из СМС <input></label>", "input", letters),
            ("<input autocomplete=one-time-code>", "input", letters), ("<input name=apiToken>", "input", letters), ("<input name=x>", "input", number),
            ("<textarea></textarea>", "textarea", "Please charge 4242 4242 4242 4242, thank you"), ("<textarea></textarea>", "textarea", "Hi there"),
            // A password shown as text was a password.
            ("<input type=password id=p><script>p.oninput = () => p.type = 'text'</script>", "input", letters),
        ]
        func open(_ i: Int, _ base: String, agent: Bool = false) async throws -> Samesame.Tab {
            let t = try await load(pages[i].html, base)
            t.agent = agent
            try await type(t, pages[i].field, pages[i].text)
            if i < 15 { #expect(try await until { !t.typed.isEmpty }, "\(pages[i].html)") }
            return t
        }
        for i in pages.indices { _ = try await open(i, "https://forum.example/\(i)") }
        _ = try await open(0, "https://www.paypal.com/")
        _ = try await open(0, "https://forum.example/agent", agent: true)
        try await Task.sleep(for: .seconds(2.5))
        #expect(b.store.drafts.map(\.page) == ["https://forum.example/0"])
        let was = UserDefaults.standard.object(forKey: Drafts.key)
        defer { UserDefaults.standard.set(was, forKey: Drafts.key) }
        UserDefaults.standard.set(false, forKey: Drafts.key)
        b.forgetDrafts()
        _ = try await open(0, "https://forum.example/off")
        try await Task.sleep(for: .seconds(2.5))
        #expect(b.store.drafts.isEmpty)
    }

    @Test func privateTabsAndAgentsLeaveNoDrafts() async throws {
        Agent.browser = b
        let html = "<div contenteditable role=textbox aria-label=Note></div>"
        let hidden = Samesame.Tab(url: nil, lazy: true, isPrivate: true)
        b.add(hidden, select: false)
        Stage.hold(hidden)
        hidden.webView.loadHTMLString(html, baseURL: URL(string: Self.site))
        #expect(try await until { hidden.commits > 0 && !hidden.webView.isLoading })
        try await type(hidden, "div")
        // An agent let into the user's own tab.
        let t = try await load(html, Self.site)
        let work = Task { @MainActor in try? await Agent.gated("type", ["tab": t.num, "ref": "Note", "text": "Written by an agent, not by the user"]) }
        #expect(try await until { !b.agentApprovals.isEmpty })
        b.agentApproval?.answer(.once)
        _ = await work.value
        #expect(await value(t, "div") == "Written by an agent, not by the user")
        try await Task.sleep(for: .seconds(2.5))
        #expect(!hidden.typed.isEmpty && !t.typed.isEmpty)
        #expect(b.store.drafts.isEmpty)
        t.webView.loadHTMLString("<p>Elsewhere", baseURL: URL(string: "https://forum.example/else")) // nor with the page's last word
        try await Task.sleep(for: .seconds(1))
        #expect(b.store.drafts.isEmpty)
    }

    /// In a frame of another site, as many comment forms are.
    @Test func framesKeepTheirDrafts() async throws {
        let (p, _, port) = try await serve(["/a": ["<title>A</title><iframe src='http://localhost:PORT/form'></iframe>"], "/form": ["<title>F</title><textarea name=comment></textarea>"]])
        defer { p.terminate() }
        Agent.browser = b
        Web.reinstall()
        func open() async throws -> (Samesame.Tab, WKFrameInfo) {
            let t = Samesame.Tab(url: URL(string: "http://127.0.0.1:\(port)/a")!)
            b.add(t, select: true)
            try await show(t, "A")
            #expect(try await until { await !t.frameInfos().isEmpty })
            return (t, try #require(await t.frameInfos().first))
        }
        let (t, frame) = try await open()
        try await type(t, "textarea", in: frame)
        #expect(try await until { b.store.drafts.first?.top == false })
        b.shut(t)
        let (back, there) = try await open()
        #expect(try await until { !back.drafts.isEmpty })
        #expect(await back.putBack())
        #expect(try await back.webView.evaluateJavaScript("document.querySelector('textarea').value", in: there, contentWorld: .page) as? String == Self.words)
    }

    @Test func draftsGoWithTheHistory() async throws {
        func draft(_ page: String, _ doc: String, _ profile: UUID? = nil, _ date: Date = .now, letters: Int = 20) -> Draft {
            Draft(doc: doc, at: page, page: page, top: true, profile: profile, date: date, fields: [.init(key: "0|textarea|||", text: String(repeating: "a", count: letters))])
        }
        let dir = FileManager.default.temporaryDirectory.appending(path: "drafts-\(UUID())"), work = UUID()
        defer { try? FileManager.default.removeItem(at: dir) }
        let b = Browser(persist: false, dir: dir), a = draft("https://a.example/", "a"), c = draft("https://c.example/", "c", work)
        func fill() { b.store.drafts = [a, c, draft("https://old.example/", "old", nil, .now.addingTimeInterval(-15 * 86400))]; b.saveDrafts() }
        fill()
        #expect(Set(b.store.drafts.map(\.doc)) == ["a", "c"]) // two weeks
        DiskWriter.shared.flushNow()
        let file = dir.appending(path: Drafts.file)
        #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o600)
        #expect(Set(Browser(persist: false, dir: dir).store.drafts) == [a, c])
        b.deleteHistory([URL(string: "https://a.example/")!])
        #expect(b.store.drafts == [c])
        b.deleteProfile(work)
        #expect(b.store.drafts.isEmpty)
        fill()
        b.clearHistory(since: .now.addingTimeInterval(60))
        #expect(b.store.drafts.count == 2)
        b.clearHistory()
        #expect(b.store.drafts.isEmpty)
        DiskWriter.shared.flushNow()
        #expect(try String(contentsOf: file, encoding: .utf8) == "[]")
        // The newest within the limits.
        let many = (0..<60).map { draft("https://a.example/\($0)", "\($0)", nil, .now.addingTimeInterval(Double(-$0)), letters: $0 < 3 ? 400_000 : 20) }
        #expect(Drafts.tidy(many).count <= Drafts.count && Drafts.tidy(many).map(\.doc).prefix(2) == ["0", "1"])
        #expect(Drafts.tidy(many).reduce(0) { $0 + $1.fields[0].text.count } <= Drafts.letters)
    }
}
