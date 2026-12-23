import Foundation
import Testing
import WebKit
@testable import Samesame

@Test func bodiesAreRead() throws {
    func said(_ s: String) -> [String]? { Receipt.values(Data(s.utf8))?.map { "\($0.name)=\($0.value)" }.sorted() }
    #expect(said("name=Ana+B&text=%D0%94%D0%B0&empty=") == ["name=Ana B", "text=Да"])
    #expect(said("--b1\r\nContent-Disposition: form-data; name=\"m\"\r\n\r\ntwo\r\nlines\r\n--b1\r\nContent-Disposition: form-data; name=\"f\"; filename=\"a.txt\"\r\n\r\nabc\r\n--b1--\r\n") == ["f=a.txt", "m=two\r\nlines"])
    #expect(said(#"{"op":"send","vars":{"text":"Hi","to":[1,2]},"inner":"[\"deep\"]"}"#) == ["inner=deep", "op=send", "text=Hi", "to=1", "to=2"])
    #expect(said("\u{1}\u{2} binary") == nil && said("plain words") == ["=plain words"])
    #expect(Receipt.veiled("my 4242 4242-42424242.") == "my ••••." && ["4242 4242 4242 4243", "+7 701 000 00 00"].allSatisfy { Receipt.veiled($0) == $0 })
    #expect(Receipt.place(URL(string: "https://www.a.example/reset/\(String(repeating: "k", count: 40))/a?token=1#x")!) == "a.example/reset/…/a")
    // A short value without its name could be anything.
    let held = Receipt.Held(fields: [.init(label: "Count", value: "1", shown: "1"), .init(label: "Note", value: "a longer note", shown: "a longer note")])
    let s = Receipt.sent(URL(string: "https://a.example/x")!, form: false, body: Data(#"{"n":1,"html":"<p>a longer note</p>"}"#.utf8), size: 9, held)
    #expect(s.fields == [.init(label: "Note", value: "a longer note")] && s.more == 1)
}

extension AgentReachTests {
    /// Says yes to the next question.
    private func allowing(_ work: @escaping @MainActor () async throws -> Void) async throws {
        let r = Task { try await work() }
        #expect(try await until { !b.agentApprovals.isEmpty })
        b.agentApproval?.answer(.once)
        try await r.value
    }

    @Test func receiptOfAForm() async throws {
        let (p, seen, site) = try await serve()
        defer { p.terminate(); Agent.carried = [:]; b.historyStore.clearSteps() }
        Agent.browser = b
        _ = try await Agent.gated("open", ["url": site + "/contact"])
        let t = try #require(b.tabs.first)
        let form = """
            document.body.innerHTML = `<form method=post action="/send?key=k3y" onsubmit="this.said.value = 'other words'"><input type=hidden name=csrf value=t0ken><label>Name <input name=who></label><textarea name=text aria-label=Message></textarea>
            <input name=said aria-label=Note value="as typed"><select name=city aria-label=City><option value=1>Oslo<option value=2>Rome</select><label>Terms <input type=checkbox name=ok></label><label>Password <input type=password name=pw value=hunter22></label>
            <label>Account <input name=acc value="4242 4242 4242 4242"></label><input name=quiet value=unseen style="opacity:0"><button>Send</button></form>`; 0
            """
        _ = try await t.webView.evaluateJavaScript(form)
        try await allowing { _ = try await Agent.gated("fill", ["fields": ["Name": "Ana", "Message": "Hello\nthere", "City": "Rome", "Terms": "true"], "tab": t.num]); _ = try await Agent.gated("click", ["ref": "Send", "tab": t.num]) }
        #expect(seen.all.contains("/send?key=k3y"))
        let step = try #require(b.historyStore.steps().first { $0.tool == "click" }), s = try #require(step.sent.first)
        #expect(s.to == "127.0.0.1/send" && s.form && s.by == "Send" && step.sent.count == 1)
        #expect(s.fields.map { "\($0.label)=\($0.value)" } == ["Name=Ana", "Message=Hello\nthere", "Note=other words", "City=Rome", "Terms=✓", "Password=", "Account=••••"])
        #expect(s.more == 2) // the hidden one and the unseen one, counted only
        for never in ["t0ken", "hunter22", "4242", "k3y", "unseen"] { #expect(!b.historyStore.steps().contains { ($0.sentText + $0.detail).contains(never) }, "\(never)") }

        // The user's own sending isn't an agent's, right after it neither.
        _ = try await t.webView.evaluateJavaScript(form)
        _ = try await Agent.gated("click", ["ref": "Name", "tab": t.num])
        t.used()
        _ = try? await t.webView.evaluateJavaScript("document.querySelector('button').click()")
        #expect(try await until { seen.all.filter { $0.hasPrefix("/send") }.count == 2 })
        #expect(b.historyStore.steps().filter { !$0.sent.isEmpty }.count == 1)
        // It goes with the journal, by address or altogether.
        b.historyStore.clearSteps()
        b.historyStore.add(AgentStep(tool: "click"))
        #expect(b.historyStore.steps().map(\.sentText) == [""])
    }

    @Test func receiptOfAScript() async throws {
        let (p, _, site) = try await serve()
        defer { p.terminate(); Agent.carried = [:]; b.historyStore.clearSteps() }
        Agent.browser = b
        _ = try await Agent.gated("open", ["url": site + "/chat"])
        let t = try #require(b.tabs.first)
        _ = try await t.webView.evaluateJavaScript("""
            document.body.innerHTML = `<div><textarea aria-label=Message></textarea><button id=s>Send</button><button id=n>Send nothing</button></div><button id=l>Later</button>`;
            const post = (to, o) => fetch(to, { method: 'POST', body: JSON.stringify(o) }), box = document.querySelector('textarea');
            document.querySelector('#s').onclick = () => { const text = box.value; box.value = ''; post('/api/send', { text, token: 's3cret-token' }); post('/api/count', { n: 1 }) };
            document.querySelector('#l').onclick = () => setTimeout(() => post('/api/late', { id: 7 }), 900); 0
            """)
        func steps(_ s: String) -> [Sent] { b.historyStore.steps().first { $0.what == s }?.sent ?? [] }
        try await allowing { _ = try await Agent.gated("type", ["ref": "Message", "text": "See you at five", "tab": t.num]); _ = try await Agent.gated("click", ["ref": "Send", "tab": t.num]) }
        #expect(try await until { steps("Send").first?.fields == [.init(label: "Message", value: "See you at five")] && steps("Send").count == 2 })
        #expect(steps("Send").first?.to == "127.0.0.1/api/send" && steps("Send").first?.more == 1 && steps("Send").first?.form == false && steps("Send").first?.size ?? 0 > 40)
        #expect(!b.historyStore.steps().contains { $0.sentText.contains("s3cret") })
        // It asked to send, and nothing was seen: the receipt says so instead of nothing.
        try await allowing { _ = try await Agent.gated("click", ["ref": "Send nothing", "tab": t.num]) }
        #expect(steps("Send nothing").map(\.to) == [""])
        // What goes out only after the step is over still belongs to it.
        _ = try await Agent.gated("click", ["ref": "Later", "tab": t.num])
        #expect(steps("Later").isEmpty)
        #expect(try await until { steps("Later").first?.to == "127.0.0.1/api/late" })
    }
}
