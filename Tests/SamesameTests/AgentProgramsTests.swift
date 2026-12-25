import Foundation
import Testing
@testable import Samesame

/// Pi and Cursor in the chat, played by scripts under their names. In the serialized suite: `Agent.browser` and the environment are shared.
extension AgentReachTests {
    /// A chat with the script as its agent, in the home folder like the real programs: the sandbox can't read shared temporary files.
    private func chat(_ script: String, as program: String, _ work: (ChatSession) async throws -> Void) async throws {
        let dir = URL.cachesDirectory.appending(path: "blue-test-\(UUID())"), file = dir.appending(path: program)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: URL(filePath: #filePath).deletingLastPathComponent().appending(path: script), to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        defer { try? FileManager.default.removeItem(at: dir) }
        let c = ChatSession(.task, choice: AgentChoice(command: "'\(file.path)'"))
        try await work(c)
        c.reset()
    }

    private func said(_ c: ChatSession, _ text: String) async throws -> ChatSession.Item {
        c.send(text, tab: nil)
        for _ in 0..<200 where c.running { try await Task.sleep(for: .milliseconds(50)) }
        #expect(!c.running)
        return try #require(c.items.last)
    }

    @Test func piInTheChat() async throws {
        setenv("OPENROUTER_API_KEY", "k", 1); setenv("PINECONE_API_KEY", "k", 1); setenv("ANTHROPIC_OAUTH_TOKEN", "k", 1)
        defer { for k in ["OPENROUTER_API_KEY", "PINECONE_API_KEY", "ANTHROPIC_OAUTH_TOKEN"] { unsetenv(k) } }
        try await chat("fake-pi.py", as: "pi") { c in
            #expect(try await said(c, "hello").text == "one tab")
            #expect(c.items.map(\.text) == ["hello", "hi ", "Looking at the open tabs", "one tab"])
            #expect(ACPAgent.models(c.choice.command).map(\.name) == ["Small · one", "Big · two"] && ACPAgent.standardModel(c.choice.command) == "one/small")

            c.choose(AgentChoice(command: c.choice.command, model: "two/lab/big"))
            let report = try #require(JSONSerialization.jsonObject(with: Data(try await said(c, "report").text.utf8)) as? [String: Any])
            #expect(report["model"] as? String == "lab/big")
            // Blue's tools and no others, and of the user's keys only those of model providers.
            let args = try #require(report["args"] as? [String])
            #expect(args.suffix(2) == ["--tools", "mcp__blue__*"] && args.contains("--no-extensions"))
            #expect((report["plugin"] as? String)?.contains("registerMcpServer(\"blue\"") == true)
            let server = try #require(report["server"] as? [String: Any]), env = try #require(server["env"] as? [String: String])
            #expect(server["args"] as? [String] == ["mcp"] && env["SAMESAME_SESSION"] == c.id.uuidString && env["SAMESAME_INNER"] == "1")
            let keys = try #require(report["keys"] as? [String])
            #expect(keys.contains("OPENROUTER_API_KEY") && !keys.contains("PINECONE_API_KEY") && !keys.contains("ANTHROPIC_OAUTH_TOKEN"))

            #expect(try await said(c, "again").text == "made it") // it tried again by itself
            for (text, error) in ["fail": "overloaded", "refuse": "no key"] {
                let last = try await said(c, text)
                #expect(last.role == .error && last.text == error)
            }
            c.send("wait", tab: nil)
            for _ in 0..<100 where c.items.last?.text != "waiting" { try await Task.sleep(for: .milliseconds(50)) }
            c.stop()
            for _ in 0..<100 where c.running { try await Task.sleep(for: .milliseconds(50)) }
            #expect(!c.running && c.items.last?.text == "waiting")
            #expect(try await said(c, "hello").text == "one tab") // and goes on after a stop
        }
    }

    @Test func cursorInTheChat() async throws {
        let theirs = URL(filePath: NSHomeDirectory()).appending(path: ".cursor"), had = FileManager.default.fileExists(atPath: theirs.path), probe = theirs.appending(path: "blue-test.json")
        try FileManager.default.createDirectory(at: theirs, withIntermediateDirectories: true)
        try Data("mine".utf8).write(to: probe)
        defer { try? FileManager.default.removeItem(at: had ? probe : theirs) }
        setenv(Cursor.variable, "k", 1)
        defer { unsetenv(Cursor.variable) }
        try await chat("fake-acp.py", as: Cursor.program) { c in
            // Only Blue's own tools pass, under the names Cursor gives them; a command that is called like one doesn't.
            #expect(try await said(c, "hello").text == "yes yes no no no")
            #expect(c.items.filter { $0.role == .tool }.map(\.text) == ["Looking at the open tabs", "Clicking", "`blue-tabs: tabs`", "other-tabs: tabs", "Clicking"])
            // The user's own Cursor settings, servers and hooks don't reach it.
            let seen = try #require(JSONSerialization.jsonObject(with: Data(try await said(c, "reach").text.utf8)) as? [String: Any])
            #expect(seen["home"] as? String == Cursor.home.path && seen["theirs"] as? String == "PermissionError" && seen["key"] as? String == "k")
            #expect(seen["allow"] as? [String] == [] && (seen["deny"] as? [String])?.contains("Shell(*)") == true)
        }
    }

    @Test func cursorWithoutAKey() async throws {
        guard Cursor.key.value == nil else { return }
        try await chat("fake-acp.py", as: Cursor.program) { c in
            let last = try await said(c, "hello")
            #expect(last.role == .error && last.text == "Add a Cursor key in Settings → Models.")
        }
    }
}
