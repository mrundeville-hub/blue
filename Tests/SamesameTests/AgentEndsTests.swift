import Foundation
import Testing
import WebKit
@testable import Samesame

/// What was answered is over: no step, question or late yes of it does anything.
extension AgentReachTests {
    private func counter() async throws -> (Samesame.Tab, () async throws -> Int) {
        let (t, _) = try await open("<title>Mail</title><button onclick=\"n.textContent=+n.textContent+1\">Send message</button><button onclick=\"n.textContent=+n.textContent+1\">Add one</button><b id=n>0</b>")
        return (t, { Int(try await t.webView.evaluateJavaScript("n.textContent") as? String ?? "") ?? -1 })
    }

    @Test func aScriptThatTimedOutIsOver() async throws {
        let (t, count) = try await counter()
        let loop = "for (;;) { try { await click({ref: 'Add one', tab: \(t.num)}) } catch {} }"
        var told = ""
        do { _ = try await Exec.run(loop, timeout: 0.6) } catch { told = "\(error)" }
        #expect(told.contains("timed out") && told.contains("click Add one"))
        try await Task.sleep(for: .milliseconds(100)) // a click already with the page
        let at = try await count()
        try await Task.sleep(for: .milliseconds(700))
        #expect(try await count() == at && at > 0)

        // Stop, from the agent's own chat only.
        let work = Task { @MainActor in try? await Agent.$session.withValue("chat") { try await Exec.run(loop, timeout: 20) } }
        #expect(try await until { try await count() > at })
        b.dropQuestions(from: "another")
        let going = try await count()
        #expect(try await until { try await count() > going })
        b.dropQuestions(from: "chat")
        #expect(await work.value == nil)
        try await Task.sleep(for: .milliseconds(100))
        let stopped = try await count()
        try await Task.sleep(for: .milliseconds(500))
        #expect(try await count() == stopped)
    }

    @Test func thinkingIsNotTheScriptsTime() async throws {
        let (t, count) = try await counter()
        let send = "await click({ref: 'Send message', tab: \(t.num)}); return 'sent'"
        let patient = Task { @MainActor in try? await Exec.run(send, timeout: 0.8) }
        #expect(try await until { !b.agentApprovals.isEmpty })
        try await Task.sleep(for: .seconds(1.2))
        b.agentApproval?.answer(.once)
        #expect(await patient.value?.contains("sent") == true)
        #expect(try await count() == 1)

        // Given up while the question is open: the card goes, and a yes on its way changes nothing.
        let work = Task { @MainActor in try? await Exec.run(send) }
        #expect(try await until { !b.agentApprovals.isEmpty })
        let card = try #require(b.agentApproval)
        work.cancel()
        #expect(try await until { b.agentApprovals.isEmpty })
        card.answer(.once)
        #expect(await work.value == nil)
        try await Task.sleep(for: .milliseconds(300))
        #expect(try await count() == 1)
    }

    @Test func stepsWithoutAwaitCountToo() async throws {
        let (t, count) = try await counter()
        #expect(try await Exec.run("click({ref: 'Add one', tab: \(t.num)}); return 'ok'").contains("ok"))
        #expect(try await count() == 1)
    }

    @Test func whoeverHangsUpAsksNothing() async throws {
        let (t, count) = try await counter()
        signal(SIGPIPE, SIG_IGN) // as `Sock.listen` does
        for tool in [#""tool":"click","args":{"ref":"Send message","tab":\#(t.num)}"#, #""tool":"run","args":{"code":"await click({ref: 'Send message', tab: \#(t.num)})"}"#] {
            var ends: [Int32] = [0, 0]
            #expect(socketpair(AF_UNIX, SOCK_STREAM, 0, &ends) == 0)
            let (ours, theirs) = (ends[0], ends[1])
            Thread.detachNewThread { Sock.talk(theirs, Peer(own: true)) }
            Sock.writeLine(ours, "{\(tool)}")
            #expect(try await until { !b.agentApprovals.isEmpty })
            let card = try #require(b.agentApproval)
            close(ours)
            #expect(try await until { b.agentApprovals.isEmpty })
            card.answer(.once)
        }
        try await Task.sleep(for: .milliseconds(300))
        #expect(try await count() == 0)
    }

    @Test func theSwitchIsForOtherPrograms() async throws {
        Agent.browser = b
        UserDefaults.standard.set(false, forKey: Agent.enabledKey)
        defer { UserDefaults.standard.removeObject(forKey: Agent.enabledKey) }
        let call = #"{"tool":"tabs","args":{}}"#
        #expect(await Agent.handle(call, from: Peer(own: true)).contains(#""ok":true"#))
        #expect(await Agent.handle(call, from: Peer(name: "Other", short: "Other", path: "/x")).contains("turned off"))
    }
}

@Test func codexSettingsThatCantBeRead() throws {
    let path = NSTemporaryDirectory() + "codex-\(UUID()).toml"
    defer { try? FileManager.default.removeItem(atPath: path) }
    #expect(Setup.codexConfig(path)?.contains("[mcp_servers.blue]") == true) // none yet
    try "model = \"x\"\n".write(toFile: path, atomically: true, encoding: .utf8)
    #expect(Setup.codexConfig(path)?.hasPrefix("model = \"x\"\n") == true)
    try Data([0x6D, 0xFF, 0xFE]).write(to: URL(filePath: path))
    #expect(Setup.codexConfig(path) == nil)
}

@Test func cursorKeepsItsOtherServers() throws {
    let path = NSTemporaryDirectory() + "cursor-\(UUID()).json"
    defer { try? FileManager.default.removeItem(atPath: path) }
    func servers(_ text: String?) throws -> [String: [String: Any]] {
        let all = try JSONSerialization.jsonObject(with: Data(#require(text).utf8)) as? [String: Any]
        return try #require(all?["mcpServers"] as? [String: [String: Any]])
    }
    #expect(try servers(Setup.cursorConfig(path)).keys.sorted() == ["blue"]) // none yet
    try #"{"mcpServers":{"other":{"url":"https://x.y/z","headers":{"A":"b"}}}}"#.write(toFile: path, atomically: true, encoding: .utf8)
    let added = try servers(Setup.cursorConfig(path))
    #expect(added["blue"]?["args"] as? [String] == ["mcp"] && added["other"]?["url"] as? String == "https://x.y/z" && added["other"]?["headers"] as? [String: String] == ["A": "b"])
    try #require(Setup.cursorConfig(path)).write(toFile: path, atomically: true, encoding: .utf8)
    #expect(try servers(Setup.cursorConfig(path, remove: true)).keys.sorted() == ["other"])
    try "{ // mine\n".write(toFile: path, atomically: true, encoding: .utf8)
    #expect(Setup.cursorConfig(path) == nil)
}

@Test func clientsKnowWhichToolsOnlyLook() {
    func hints(_ name: String) -> [String: Bool]? { CLI.tools.first { $0.name == name }?.hints }
    #expect(hints("text") == ["readOnlyHint": true, "destructiveHint": false])
    #expect(hints("open") == ["readOnlyHint": false, "destructiveHint": false])
    #expect(["click", "fill", "run", "eval", "routines", "close"].allSatisfy { hints($0) == ["readOnlyHint": false, "destructiveHint": true] })
}
