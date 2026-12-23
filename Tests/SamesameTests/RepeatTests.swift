import Foundation
import Testing
import WebKit
@testable import Samesame

@MainActor @Test func routinesWithSteps() throws {
    defer { Routines.all = [] }
    let steps = [Call(tool: "open", opens: 1, args: ["url": "https://a.example/"]), Call(tool: "click", tab: 1, controls: [.init(name: "Next", role: "button")])]
    Routines.all = [Routine(prompt: "News"), Routine(last: .distantPast, name: "Report", steps: steps)]
    #expect(Routines.all.map(\.title) == ["News", "Report"] && Routines.all[1].steps == steps && Routines.all[1].isDue())
    // As 0.2.41 knows it: both are read, and one with steps has nothing to run.
    struct Old: Codable { var id: UUID, prompt: String, hour: Int, minute: Int, days: Set<Int>, on: Bool, last: Date, every: Int?, watch: Bool?, result: String?, chat: UUID? }
    let old: [Old] = try #require(Kept.value("routines"))
    #expect(old.map(\.prompt) == ["News", ""])
    // And what it wrote is still read.
    Kept.set(old, "routines")
    #expect(Routines.all.map(\.prompt) == ["News", ""] && Routines.all[0].steps == nil)
}

extension AgentReachTests {
    private static let form = """
        <title>Form</title><label>Name <input name=who></label><select aria-label=City><option>Oslo<option>Rome</select><button onclick="more.hidden=false">Next</button>
        <div id=more hidden><textarea aria-label=Message></textarea><button onclick="fetch('/sent', { method: 'POST', body: more.querySelector('textarea').value }); r.textContent = 'It is sent'">Confirm</button></div><p id=r></p>
        """
    private func put(_ html: String, _ site: String) async throws {
        _ = try await URLSession.shared.data(from: URL(string: site + "/set?" + html.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!)!)
    }

    /// Runs steps by themselves, answering each question the same way: what was asked, and how it ended.
    private func again(_ calls: [Call], _ a: ChatSession.Answer = .once) async throws -> (asked: [String], end: String, chat: ChatSession) {
        let chat = b.adopt(ChatSession(.task))
        var asked: [String] = []
        chat.does("Again") { try await Repeat.run(calls, in: $0) }
        _ = try await until(15) {
            if let q = b.agentApproval, q.session == chat.id.uuidString { asked.append(q.text + (q.canAlways ? " always" : "")); q.answer(a); try await Task.sleep(for: .milliseconds(60)) }
            return !chat.running
        }
        return (asked, chat.items.last?.text ?? "", chat)
    }

    /// An agent's run on the page, and the steps that come of it.
    private func firstRun(_ site: String) async throws -> [Call] {
        try await put(Self.form, site)
        let first = b.agentTabs.count
        let r = Task { try await Agent.$session.withValue("first") {
            _ = try await Agent.gated("open", ["url": site + "/kept"])
            let n = b.agentTabs[first].num
            let ref = try #require(try await Agent.gated("snapshot", ["tab": n]).0.firstMatch(of: /\[(e\d+)\] button "Next"/)).1
            _ = try await Agent.gated("fill", ["fields": ["Name": "Ana", "City": "Rome"], "tab": n])
            _ = try await Agent.gated("click", ["ref": String(ref), "tab": n])
            _ = try? await Agent.gated("click", ["ref": "Nowhere", "tab": n])
            _ = try await Agent.gated("type", ["ref": "Message", "text": "Good morning", "tab": n])
            _ = try await Agent.gated("click", ["ref": "Confirm", "tab": n])
            _ = try await Agent.gated("wait", ["text": "It is sent", "tab": n])
            _ = try await Agent.gated("text", ["query": "sent", "tab": n])
        } }
        #expect(try await until { !b.agentApprovals.isEmpty })
        b.agentApproval?.answer(.once)
        try await r.value
        guard case .steps(let calls)? = Repeat.script(b.historyStore.steps().reversed()) else { Issue.record("no steps"); return [] }
        return calls
    }

    @Test func repeatedRunsAskAgain() async throws {
        let (p, seen, site) = try await serve()
        defer { p.terminate(); Agent.carried = [:]; b.historyStore.clearSteps(); b.agentAllowedHosts = [] }
        Agent.browser = b
        b.historyStore.clearSteps()
        let calls = try await firstRun(site)
        #expect(calls.map(\.words) == ["Open \(site.dropFirst(7))/kept", "Fill in: City: Rome, Name: Ana", "Press “Next”", "Type “Good morning” into “Message”", "Press “Confirm”", "Wait for “It is sent”", "Read the lines with “sent”"])
        #expect(!calls.contains { c in c.controls.contains { $0.name.contains(/^e\d/) } })

        // By itself: the same question as the agent had, though it was answered then, and though the user has said Always to an agent since.
        for kind in ["send", "submit"] { b.agentAllowedHosts.insert("127.0.0.1|" + kind) }
        let steps = b.historyStore.steps().count
        for n in 2...3 {
            let r = try await again(calls)
            #expect(r.asked == ["click “Confirm” in tab \(b.agentTabs.map(\.num).max()!)"] && r.end.contains("It is sent") && r.chat.left == nil, "\(r)")
            #expect(try await until { seen.all.filter { $0 == "/sent" }.count == n })
        }
        // It is in the journal, with its receipt, and isn't offered to be repeated once more.
        let log = b.historyStore.steps(limit: b.historyStore.steps().count - steps)
        #expect(log.contains { $0.agent == "Blue" && $0.sent.first?.fields.first?.value == "Good morning" } && log.allSatisfy { $0.calls.isEmpty })
        // A no, as when nobody answers, ends it there; the rest is offered to the agent, and nothing calls one.
        let no = try await again(calls, .deny)
        #expect(no.end == "Stopped at step 5 of 7: Press “Confirm”. You didn't allow it." && no.chat.items.count(where: { $0.role == .user }) == 1)
        #expect(no.chat.left?.contains("4. Type “Good morning” into “Message” ✓\n5. Press “Confirm”\n") == true)
        #expect(seen.all.filter { $0 == "/sent" }.count == 3)
    }

    @Test func repeatedRunsStopOnChangedPages() async throws {
        let (p, seen, site) = try await serve()
        defer { p.terminate(); Agent.carried = [:]; b.historyStore.clearSteps(); Repeat.patience = 4 }
        Agent.browser = b
        b.historyStore.clearSteps()
        Repeat.patience = 0.5
        let calls = try await firstRun(site)
        for (html, why) in [
            (Self.form.replacing("Next", with: "Go on"), "Stopped at step 3 of 7: Press “Next”. “Next” isn't on the page any more."),
            (Self.form.replacing("<p id=r>", with: "<button>Next</button><p id=r>"), "Stopped at step 3 of 7: Press “Next”. There is more than one “Next” now."),
            ("<label>Login <input></label><input type=password>", "Stopped at step 2 of 7: Fill in: City: Rome, Name: Ana. The page asks you to sign in, or for a code. Do that in Blue, then run it again."),
            (Self.form.replacing(">Next<", with: " aria-label=Next>Next: pay now<"), "“Next” isn't on the page any more."), // what a person reads is its name
            // The same words, and now it is a payment.
            (Self.form.replacing("<div id=more", with: "<input autocomplete=cc-number aria-label='Card number'><div id=more"), "Paying, ordering and subscribing are never done for you."),
            ("<script>location.href = '\(site.replacing("127.0.0.1", with: "localhost"))/other'</script>", "It is on another site now: localhost."),
        ] {
            try await put(html, site)
            let r = try await again(calls)
            #expect(r.end.hasSuffix(why) && r.asked.isEmpty && r.chat.left != nil, "\(r.end)")
        }
        #expect(seen.all.filter { $0 == "/sent" }.count == 1) // the agent's own
        // Paying is refused by what a button says too, whatever the steps are.
        try await put("<button>Buy now</button>", site)
        let buy = try await again([calls[0], Call(tool: "click", tab: calls[0].opens!, at: site + "/kept", controls: [.init(name: "Buy now", role: "button")])], .once)
        #expect(buy.end.hasSuffix("never done for you.") && buy.asked.isEmpty)
    }

    @Test func whatCantBeRepeated() async throws {
        let (t, call) = try await open("""
            <label>Name <input name=n></label><label>Password <input type=password></label><button>Edit</button><button>Edit</button><button onclick="window.open('about:blank')">Report</button>
            """)
        defer { b.historyStore.clearSteps() }
        func script(_ work: () async throws -> Void) async throws -> Repeat.Script? {
            b.historyStore.clearSteps()
            Journal.lastRead = [:]
            try await work()
            return Repeat.script(b.historyStore.steps().reversed())
        }
        #expect(try await script { _ = try await call("type", ["ref": "Password", "text": "hunter22"]) } == .no(.secret))
        #expect(!b.historyStore.steps().contains { $0.callsText.contains("hunter22") })
        #expect(try await script { _ = try await call("type", ["ref": "Name", "text": "4242 4242 4242 4242"]) } == .no(.secret))
        #expect(!b.historyStore.steps().contains { $0.callsText.contains("4242") })
        let ref = try #require(try await call("snapshot", [:]).firstMatch(of: /\[(e\d+)\] button "Edit"/)).1
        #expect(try await script { _ = try await call("click", ["ref": String(ref)]) } == .no(.unclear))
        #expect(try await script { _ = try await call("text", [:]) } == nil) // nothing was done
        #expect(try await script { _ = try await call("click", ["ref": "Report"]); _ = try? await call("click", ["ref": "Nowhere"]) } == nil) // it didn't go well
        // A page that opened another one, whose number is another every time.
        guard case .steps(let calls)? = try await script({ _ = try await call("click", ["ref": "Report"]) }) else { return #expect(Bool(false)) }
        #expect(calls.count == 2 && calls[0].tool == "open" && calls[1].opens == b.agentTabs.map(\.num).max() && calls[1].tab == t.num)
    }
}
