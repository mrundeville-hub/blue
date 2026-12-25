import Foundation
import Testing
@testable import Samesame

/// Pi, Cursor and Grok in the chat, played by scripts under their names. In the serialized suite: `Agent.browser` and the environment are shared.
extension AgentReachTests {
    /// A chat with the script as its agent, in the home folder like the real programs: the sandbox can't read shared temporary files.
    func chat(_ script: String, as program: String, _ work: (ChatSession) async throws -> Void) async throws {
        let dir = URL.cachesDirectory.appending(path: "blue-test-\(UUID())"), file = dir.appending(path: program)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: URL(filePath: #filePath).deletingLastPathComponent().appending(path: script), to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        defer { try? FileManager.default.removeItem(at: dir) }
        let c = ChatSession(.task, choice: AgentChoice(command: "'\(file.path)'"))
        try await work(c)
        c.reset()
    }

    /// The accounts' folder is a new one, so the user's own sign-ins aren't touched.
    private func accounts(_ work: () async throws -> Void) async throws {
        let before = AgentAccount.folder, dir = URL.cachesDirectory.appending(path: "blue-test-\(UUID())")
        AgentAccount.folder = dir
        defer { AgentAccount.all.forEach { $0.signOut() }; AgentAccount.folder = before; try? FileManager.default.removeItem(at: dir) }
        try await work()
    }

    func said(_ c: ChatSession, _ text: String, _ files: [ChatFile] = []) async throws -> ChatSession.Item {
        c.send(text, tab: nil, files: files)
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
        try await accounts { try await chat("fake-acp.py", as: Cursor.program) { c in
            // Only Blue's own tools pass, under the names Cursor gives them; a command that is called like one doesn't.
            #expect(try await said(c, "hello").text == "yes yes no no no")
            #expect(c.items.filter { $0.role == .tool }.map(\.text) == ["Looking at the open tabs", "Clicking", "`blue-tabs: tabs`", "other-tabs: tabs", "Clicking"])
            // The user's own Cursor settings, servers and hooks don't reach it.
            let seen = try #require(JSONSerialization.jsonObject(with: Data(try await said(c, "reach").text.utf8)) as? [String: Any])
            #expect(seen["home"] as? String == Cursor.account.home.path && seen["theirs"] as? String == "PermissionError" && seen["key"] as? String == "k")
            #expect(seen["allow"] as? [String] == [] && (seen["deny"] as? [String])?.contains("Shell(*)") == true)
        } }
    }

    /// The sign-in is made in the agent's own folder, holds without a key, and is asked for when it isn't there or no longer good.
    @Test func signsIn() async throws {
        try await accounts {
            for (program, account, needed) in [(Cursor.program, Cursor.account, "Sign in to Cursor in Settings → Models."), (Grok.program, Grok.account, "Sign in to Grok in Settings → Models.")] where program == Grok.program || Cursor.key.value == nil {
                try await chat("fake-acp.py", as: program) { c in
                    let without = try await said(c, "hello")
                    #expect(without.role == .error && without.text == needed)

                    var opened: [URL] = []
                    let ok = await withCheckedContinuation { done in account.signIn(c.choice.command) { opened.append($0) } done: { done.resume(returning: $0) } }
                    #expect(ok && account.signedIn && !account.signingIn)
                    #expect(opened.map(\.absoluteString) == ["https://auth.\(program == Grok.program ? "x.ai" : "cursor.com")/login?x=1"]) // its maker's page and no other
                    let file = account.home.appending(path: "signed-in")
                    #expect(try String(contentsOf: file, encoding: .utf8) == (program == Grok.program ? "" : "file"))
                    #expect(try FileManager.default.attributesOfItem(atPath: account.home.path)[.posixPermissions] as? Int == 0o700)
                    #expect(try await said(c, "hello").text.hasPrefix("yes")) // the same chat goes on

                    try FileManager.default.removeItem(at: file)
                    c.reset()
                    #expect(try await said(c, "hello").text == needed)
                    #expect(!account.signedIn)
                    account.signIn("/bin/sleep 30;") { _ in } done: { _ in Issue.record("cancelled, not failed") }
                    #expect(account.signingIn)
                    account.signOut()
                    for _ in 0..<100 where account.signingIn { try await Task.sleep(for: .milliseconds(50)) }
                    #expect(!account.signingIn && !account.signedIn)
                    #expect(!FileManager.default.fileExists(atPath: account.home.path))
                }
            }
        }
    }

    @Test func grokInTheChat() async throws {
        try await accounts {
            try await chat("fake-acp.py", as: Grok.program) { c in
                _ = await withCheckedContinuation { done in Grok.account.signIn(c.choice.command) { _ in } done: { done.resume(returning: $0) } }
                // It waits for Blue's tools, and only they pass; a command that is called like one doesn't.
                c.choose(AgentChoice(command: c.choice.command + " agent stdio"))
                let last = try await said(c, "hello")
                #expect(last.text == "yes no no agent --no-leader --agent-profile")
                #expect(c.items.filter { $0.role == .tool }.map(\.text) == ["Looking at the open tabs"])
            }
        }
    }

    /// Without the sign-in or the key its agent leaves the chat; the next one gets the conversation as text.
    @Test func leavesTheAgent() async throws {
        try await chat("fake-acp.py", as: "commandcode") { c in
            _ = try await said(c, "hello")
            c.leaveAgent("grok")
            var last = try await said(c, "report")
            #expect(!last.text.hasSuffix("twice"))
            c.leaveAgent("commandcode")
            last = try await said(c, "report")
            #expect(last.text.hasSuffix("twice"))
        }
    }

    /// One agent's sign-in is closed to the others.
    @Test func signInsAreApart() throws {
        for a in AgentAccount.all {
            for command in ["commandcode acp", "pi", Cursor.program + " acp", Grok.program + " agent stdio"] {
                #expect(Sandbox.profile(command).contains(a.home.path) == (Sandbox.program(command) == a.program), "\(command)")
            }
        }
        #expect(AgentAccount.address("\u{1B}[1mhttps://accounts.x.ai/a?b=c\u{1B}[0m", "x.ai")?.absoluteString == "https://accounts.x.ai/a?b=c")
        #expect(["Matching code: AB12", "  R384-Z6GF", "Confirm this code in your browser:", "Waiting"].map(AgentAccount.code) == ["AB12", "R384-Z6GF", nil, nil])
        #expect(AgentAccount.address("https://evilx.ai/", "x.ai") == nil && AgentAccount.address("http://x.ai/", "x.ai") == nil)
    }
}
