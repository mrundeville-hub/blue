import SwiftUI
import Testing
import WebKit
@testable import Samesame

@Test func oldChatsGo() {
    let old = UserDefaults.standard.object(forKey: ChatHistory.daysKey)
    defer { UserDefaults.standard.set(old, forKey: ChatHistory.daysKey) }
    let chats = [0.5, 3, 20].map { ChatHistory.Chat(id: UUID(), date: .now.addingTimeInterval(-$0 * 86_400), items: []) }
    for (days, left) in [0: 3, 1: 1, 7: 2, 30: 3] {
        UserDefaults.standard.set(days, forKey: ChatHistory.daysKey)
        #expect(ChatHistory.fresh(chats).count == left)
    }
}

extension AgentReachTests {
    @Test func aiOffIsOff() async throws {
        Agent.browser = b
        UserDefaults.standard.set("off", forKey: AI.levelKey)
        defer { UserDefaults.standard.removeObject(forKey: AI.levelKey) }
        #expect(await Agent.handle(#"{"tool":"tabs","args":{}}"#).contains("AI is off"))
        let chat = ChatSession()
        chat.send("hello", tab: nil)
        #expect(!chat.running && chat.items.map(\.role) == [.error])
        b.askAgentKey()
        #expect(!b.chatShown && b.toast == AI.offText)
    }

    @Test func theLineComesFirst() {
        UserDefaults.standard.set(true, forKey: AI.lineKey)
        defer { UserDefaults.standard.removeObject(forKey: AI.lineKey) }
        b.askAgentKey()
        #expect(b.askLine && !b.chatOpen)
        b.askAgentKey()
        #expect(!b.askLine && b.chatOpen)
        b.askAgentKey()
        #expect(!b.askLine && !b.chatOpen)
    }

    /// Tasks and commands follow the chat until they get a choice of their own; a conversation can differ from both.
    @Test func whoAnswersWhat() {
        let before = AgentChoice.chat
        defer { AgentChoice.chat = before; for p in Purpose.allCases { AgentChoice.set(nil, for: p) } }
        let sonnet = AgentChoice(backend: "claude-api", model: "claude-sonnet-5-6", effort: "low"), codex = AgentChoice(command: "commandcode x", model: "m1")
        AgentChoice.chat = sonnet
        #expect(AgentChoice.chat == sonnet && ChatSession(.task).choice == sonnet)
        AgentChoice.set(codex, for: .task)
        let task = ChatSession(.task)
        #expect(task.choice == codex && ChatSession().choice == sonnet && ChatSession(.command).choice == sonnet)
        task.choose(sonnet)
        #expect(task.choice == sonnet && ChatSession(.task).choice == codex) // that task only
        ChatSession().choose(codex)
        #expect(AgentChoice.chat == codex && ChatSession(.command).choice == codex)
        let haiku = "claude-haiku-5-5", api = AgentChoice(backend: "claude-api")
        AgentModels.hide([haiku], for: api)
        #expect(!AgentModels.listed(api).contains { $0.id == haiku } && AgentModels.listed(AgentChoice(backend: "claude-api", model: haiku)).first?.id == haiku)
        AgentModels.hide([], for: api)
    }

    /// Blue starts only the agents whose makers offer them to other programs, whatever was saved before.
    @Test func noPlansInTheChat() {
        let d = UserDefaults.standard, keys = [ChatSession.backendKey, ChatSession.acpCommandKey, "agentFor.task"], before = keys.map { d.object(forKey: $0) }
        defer { for (k, v) in zip(keys, before) { d.set(v, forKey: k) } }
        d.set("claude-code", forKey: ChatSession.backendKey)
        for c in ["codex-acp", "claude-code-acp", "npx commandcode acp", "/bin/sh -c 'claude'", "pip", "npx pi", "cursor acp", ""] {
            d.set(c, forKey: ChatSession.acpCommandKey)
            d.set(Data(#"{"backend":"acp","command":"\#(c)","model":"","effort":""}"#.utf8), forKey: "agentFor.task")
            #expect(AgentChoice.chat.command == "commandcode acp" && AgentChoice.of(.task) == AgentChoice(), "\(c)")
        }
        d.set(Data(#"{"backend":"claude-code","command":"","model":"opus","effort":""}"#.utf8), forKey: "agentFor.task")
        #expect(AgentChoice.of(.task) == AgentChoice())
        for c in ["/opt/homebrew/bin/commandcode acp", "cursor-agent acp", "grok agent stdio", "pi"] { #expect(AgentChoice.mayRun(c), "\(c)") }
        #expect(["pi", "/x/bin/pi", "cursor-agent acp", "commandcode acp", "api client"].map(Agent.displayName) == ["Pi", "Pi", "Cursor", "Command Code", "api client"])
    }

    @Test func closedSites() async throws {
        let (t, call) = try await open("<p>secret</p><a href='https://diary.example/'>b</a>")
        t.webView.loadHTMLString("<p>secret</p>", baseURL: URL(string: "https://my.diary.example/"))
        try await Task.sleep(for: .milliseconds(300))
        #expect(try await call("text", [:]).contains("secret"))
        b.agentNever = ["diary.example|all"]
        defer { b.agentNever = [] }
        for (tool, a) in [("text", [:]), ("open", ["url": "diary.example/x"]), ("navigate", ["url": "https://www.diary.example"]), ("screenshot", [:])] as [(String, [String: Any])] {
            await #expect(throws: (any Error).self) { try await call(tool, a) }
        }
        #expect(!Agent.isClosed("notdiary.example") && b.agentApprovals.isEmpty)
        // A page that leads there gives nothing away.
        t.webView.loadHTMLString("<button onclick=\"history.replaceState(0,0,'/');document.body.textContent='secret'\">Go</button>", baseURL: URL(string: "https://free.example/"))
        try await Task.sleep(for: .milliseconds(300))
        #expect(try await call("snapshot", [:]).contains("Go"))
    }
}

@Test func notesOnDisk() throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: "memory-\(UUID())")
    defer { try? FileManager.default.removeItem(at: dir) }
    try Memory.add("Works at a small studio", to: "Work", dir)
    try Memory.add("Works at a small studio", to: "Work", dir)
    try Memory.add("two\nlines", to: "../../../Work/../x", dir)
    let notes = Memory.all(dir)
    #expect(notes.first { $0.subject == "Work" }?.text == "- Works at a small studio")
    #expect(notes.count == 2 && notes.contains { $0.text == "- two lines" }) // stays in the folder, one line a fact
    #expect(throws: AgentError.self) { try Memory.write("..", "x", dir) }
}

@Test func notesAreFoundByTheirWords() {
    let notes = [Memory.Note(subject: "Дом", text: "- Живу в Алматы\n- Кота зовут Барсик, корм берём в зоомагазине"),
                 .init(subject: "People", text: "- Aigerim runs the studio's design\n- Tom is the brother, birthday 4 May"),
                 .init(subject: "Работа", text: "- Делаю браузер по вечерам\n- Созвон с командой по средам")]
    func found(_ query: String) -> [String] { Memory.find(query, in: notes).flatMap { n in n.text.split(separator: "\n").map { "\(n.subject): \($0.dropFirst(2))" } } }
    #expect(found("кот") == ["Дом: Кота зовут Барсик, корм берём в зоомагазине"]) // under a subject that says nothing of it, with another ending
    #expect(found("designer design") == ["People: Aigerim runs the studio's design"])
    #expect(found("работы").count == 2) // the subject's words count for all it has
    #expect(found("созвоны работа").first == "Работа: Созвон с командой по средам") // more of the words first
    #expect(found("the birthday").first == "People: Tom is the brother, birthday 4 May") // a rare word before a common one
    #expect(found("столица") == [] && found("") == [])
    #expect(Memory.read("people", in: notes) == [notes[1]] && Memory.read("браузеры", in: notes).map(\.text) == ["- Делаю браузер по вечерам"] && Memory.read("", in: notes) == notes)
}

extension AgentReachTests {
    private func answer(_ a: ChatSession.Answer, _ work: @escaping @MainActor () async throws -> String) async -> (ChatSession.Approval?, String) {
        let r = Task { @MainActor in do { return try await work() } catch { return "\(error)" } }
        for _ in 0..<150 where b.agentApprovals.isEmpty { try? await Task.sleep(for: .milliseconds(20)) }
        let q = b.agentApproval
        q?.answer(a)
        return (q, await r.value)
    }

    @Test func notesNeedAYes() async throws {
        Agent.browser = b
        let subject = "Test \(UUID())"
        let dir = FileManager.default.temporaryDirectory.appending(path: "memory-\(UUID())")
        defer { try? FileManager.default.removeItem(at: dir) }
        try await Memory.$dir.withValue(dir) { () async throws in
        let no = await answer(.deny) { try await Agent.gated("remember", ["subject": subject, "fact": "likes blue"]).0 }
        #expect(no.0?.detail == "likes blue" && no.0?.canAlways == false && no.1.contains("doesn't want") && !Memory.all().contains { $0.subject == subject })
        #expect(await answer(.once) { try await Agent.gated("remember", ["subject": subject, "fact": "likes blue"]).0 }.1 == "noted")
        #expect(try await Agent.gated("memory", ["subject": subject]).0.contains("- likes blue"))
        #expect(try await Agent.gated("memory", ["query": "what colour does the user like"]).0.contains("- likes blue"))
        #expect(try await Agent.gated("memory", ["subject": "Home", "query": "blue"]).0.contains("- likes blue"))
        #expect(try await Agent.gated("memory", ["query": "birthday"]).0.contains("there are notes on: \(subject)"))
        #expect(Agent.carried[""]?.deep == ["your notes"])
        await #expect(throws: AgentError.self) { try await Agent.$session.withValue("outside X") { try await Agent.gated("memory", [:]) } }
        }
        #expect(CLI.innerTools.contains { $0.name == "remember" } && !CLI.outerTools.contains { $0.name == "memory" })
    }

    @Test func gettingToKnowOnlyReads() async throws {
        let (t, _) = try await open("<button onclick=\"this.textContent='pressed'\">Next</button>")
        b.chat.readOnly = true
        try await Agent.$session.withValue(b.chat.id.uuidString) {
            await #expect(throws: AgentError.self) { try await Agent.gated("click", ["ref": "Next", "tab": t.num]) }
            let text = try await Agent.gated("text", ["tab": t.num]).0
            #expect(text.contains("Next"))
        }
    }

    @Test func sitesAreIntroducedOnce() async throws {
        defer { SiteSkills.own = []; SiteSkills.off = [] }
        #expect(SiteSkills.of(URL(string: "https://mail.google.com/mail/u/0/"))?.host == "mail.google.com" && SiteSkills.of(URL(string: "https://notgithub.com/")) == nil)
        SiteSkills.own = [SiteSkill(host: "github.com", text: "mine"), SiteSkill(host: "shop.example", text: "Search with /find", actions: [.init("Deal?", "Is it?")])]
        #expect(SiteSkills.of(URL(string: "https://github.com/a/b"))?.text == "mine")
        let (t, _) = try await open("<p>x</p>")
        t.webView.loadHTMLString("<p>goods</p>", baseURL: URL(string: "https://www.shop.example/"))
        try await Task.sleep(for: .milliseconds(300))
        try await Agent.$session.withValue("s-\(UUID())") {
            let first = try await Agent.gated("text", ["tab": t.num]).0, second = try await Agent.gated("text", ["tab": t.num]).0
            #expect(first.contains("notes for shop.example: Search with /find") && second.contains("goods") && !second.contains("notes for"))
        }
        SiteSkills.off = ["shop.example"]
        #expect(SiteSkills.of(t.url) == nil)
    }
    @Test func routinesNeedAYes() async throws {
        Agent.browser = b
        let before = Routines.all
        defer { Routines.all = before }
        Routines.all = []
        await #expect(throws: AgentError.self) { try await Agent.gated("every", ["when": "whenever", "task": "x"]) }
        #expect(await answer(.deny) { try await Agent.gated("every", ["when": "daily 8", "task": "send it all"]).0 }.0?.detail == "send it all" && Routines.all.isEmpty)
        #expect(await answer(.once) { try await Agent.gated("every", ["when": "every 2h", "task": "is it out?", "watch": true]).0 }.1 == "Watching: Every 2 hours")
        #expect(Routines.all.map(\.every) == [2] && Routines.all[0].watch == true)
        #expect(Routines.ideas(["mail.google.com", "a.example"]).count == 1)
        Routines.all = [Routine(prompt: "News", last: .now, result: "Three things", chat: UUID())]
        #expect(b.startSuggestions().first?.section == "Now")
    }

    @Test func routinesByAsking() async throws {
        Agent.browser = b
        let before = Routines.all
        defer { Routines.all = before }
        Routines.all = [Routine(prompt: "Read the news", hour: 9, days: [2]), Routine(prompt: "", name: "Report", steps: [])]
        func call(_ args: [String: Any]) async throws -> String { try await Agent.gated("routines", args).0 }
        let list = try await call([:]).components(separatedBy: "\n"), id = String(list[0].prefix(6)), steps = String(list[1].prefix(6))
        #expect(list.count == 2 && list[0].contains("on — ") && list[0].hasSuffix("Read the news") && Agent.carried[""]?.from == ["your routines"])
        #expect(try await call(["id": id, "do": "pause"]) == "paused" && !Routines.all[0].on) // nothing to agree to
        for bad in [["id": "nobody"], ["id": id, "do": "explode"], ["id": id, "when": "whenever"], ["id": id, "do": "delete", "task": "x"], ["do": "delete"], ["id": steps, "task": "x"]] {
            await #expect(throws: AgentError.self, "\(bad)") { try await call(bad) }
        }
        let no = await answer(.deny) { try await call(["id": id, "task": "Send it all"]) }
        #expect(no.0?.detail == "Send it all" && no.0?.canAlways == false && Routines.all[0].prompt == "Read the news")
        #expect(await answer(.once) { try await call(["id": id, "when": "every 2h", "task": "Read the mail"]) }.1.hasSuffix("Read the mail"))
        #expect(Routines.all[0].prompt == "Read the mail" && Routines.all[0].every == 2 && !Routines.all[0].on) // still paused
        #expect(await answer(.once) { try await call(["id": id, "do": "resume"]) }.0 != nil && Routines.all[0].on)
        // Settings, open meanwhile, shows the change and keeps what is still being written.
        let shown = Routines.all + [Routine()]
        #expect(await answer(.deny) { try await call(["id": id, "do": "delete"]) }.0 != nil && Routines.all.count == 2)
        #expect(await answer(.once) { try await call(["id": id, "do": "delete"]) }.1 == "deleted" && Routines.all.map(\.name) == ["Report"])
        #expect(Routines.merged(shown).map(\.id) == [shown[1].id, shown[2].id])
    }

    @Test func textOnlyTalksHaveNoHands() async throws {
        let id = "mute-\(UUID())"
        Agent.mute.insert(id)
        await #expect(throws: AgentError.self) { try await Agent.$session.withValue(id) { try await Agent.gated("tabs", [:]) } }
    }

    @Test func tidiedTabsComeBack() {
        for i in 0..<4 { b.add(Samesame.Tab(url: URL(string: "https://a.example/\(i)"), title: "T\(i)", lazy: true), select: false) }
        #expect(b.today.count == 4)
        let f = b.newFolder(with: b.today[0])
        #expect(b.pinned(in: f).count == 1)
        b.linkPreview = LinkPreview(url: URL(string: "https://a.example")!)
        LinkPreviews.flags([], b)
        #expect(b.linkPreview == nil)
    }
}

/// A summary the API made takes the place of everything before it; the tool call after it keeps its thoughts and its result.
@MainActor @Test func longChatsAreSummedUp() throws {
    var r = ClaudeAPI.Reply()
    for l in [#"{"type":"content_block_start","index":0,"content_block":{"type":"compaction","content":null}}"#,
              #"{"type":"content_block_delta","index":0,"delta":{"type":"compaction_delta","content":"So far: a table"}}"#, #"{"type":"content_block_stop","index":0}"#,
              #"{"type":"content_block_start","index":1,"content_block":{"type":"thinking","thinking":"","signature":"sig"}}"#, #"{"type":"content_block_stop","index":1}"#,
              #"{"type":"content_block_start","index":2,"content_block":{"type":"tool_use","id":"t9","name":"tabs","input":{}}}"#, #"{"type":"content_block_stop","index":2}"#] {
        #expect(try r.take(JSONSerialization.jsonObject(with: Data(l.utf8)) as! [String: Any]) == nil)
    }
    let old: [[String: Any]] = [["role": "user", "content": "long"], ["role": "assistant", "content": "ago"], ["role": "user", "content": "now"]]
    var messages = old
    ClaudeAPI.add(r.content, to: &messages)
    let kept = try #require(messages.first?["content"] as? [[String: Any]])
    #expect(messages.count == 1 && messages[0]["role"] as? String == "assistant")
    #expect(kept.map { $0["type"] as? String } == ["compaction", "thinking", "tool_use"] && kept[0]["content"] as? String == "So far: a table")
    // No summary came of it, or none was needed: nothing is left out.
    for content in [[["type": "compaction", "content": NSNull()], ["type": "text", "text": "Hi"]], [["type": "text", "text": "Hi"]]] as [[[String: Any]]] {
        messages = old
        ClaudeAPI.add(content, to: &messages)
        #expect(messages.count == 4)
    }
}

/// A streamed answer comes together as if it had come whole.
@MainActor @Test func apiStream() throws {
    var r = ClaudeAPI.Reply(), text: [String] = []
    func feed(_ lines: [String]) throws { for l in lines { if let t = try r.take(JSONSerialization.jsonObject(with: Data(l.utf8)) as! [String: Any]) { text.append(t) } } }
    try feed([#"{"type":"message_start","message":{}}"#,
              #"{"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":"","signature":""}}"#,
              #"{"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":"hm"}}"#,
              #"{"type":"content_block_delta","index":0,"delta":{"type":"signature_delta","signature":"sig"}}"#, #"{"type":"content_block_stop","index":0}"#,
              #"{"type":"content_block_start","index":1,"content_block":{"type":"text","text":""}}"#, #"{"type":"ping"}"#,
              #"{"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"При"}}"#,
              #"{"type":"content_block_delta","index":1,"delta":{"type":"text_delta","text":"вет"}}"#, #"{"type":"content_block_stop","index":1}"#,
              #"{"type":"content_block_start","index":2,"content_block":{"type":"tool_use","id":"t1","name":"open","input":{}}}"#,
              #"{"type":"content_block_delta","index":2,"delta":{"type":"input_json_delta","partial_json":"{\"url\":\"a"}}"#,
              #"{"type":"content_block_delta","index":2,"delta":{"type":"input_json_delta","partial_json":".com\"}"}}"#, #"{"type":"content_block_stop","index":2}"#,
              #"{"type":"message_delta","delta":{"stop_reason":"tool_use"}}"#])
    #expect(!r.ended && text == ["", "При", "вет"])
    try feed([#"{"type":"message_stop"}"#])
    #expect(r.ended && r.stopReason == "tool_use" && r.content.count == 3 && r.content[1]["text"] as? String == "Привет" && r.content[0]["signature"] as? String == "sig")
    #expect((r.content[2]["input"] as? [String: String]) == ["url": "a.com"])
    // Another model took over: the first one's thinking and tool call don't go back, its text does.
    try feed([#"{"type":"content_block_start","index":3,"content_block":{"type":"fallback"}}"#, #"{"type":"content_block_stop","index":3}"#])
    #expect(r.content.map { $0["type"] as? String } == ["text", "fallback"])
    #expect(throws: ClaudeAPI.Failure.self) { try feed([#"{"type":"error","error":{"message":"Overloaded"}}"#]) }
}

@Test func newerVersions() {
    #expect(Updates.isNewer("0.10.0", than: "0.9.3") && Updates.isNewer("v1", than: "0.9") && !Updates.isNewer("0.2", than: "0.2.0") && !Updates.isNewer("0.1.0", than: "0.2.0"))
    #expect(!Updates.isNewer("9.0", than: "dev") && !Updates.isNewer("", than: "0.1"))
    #expect(Updates.release(Data(#"{"tag_name":"v0.3.0","html_url":"https://github.com/x/y/releases/tag/v0.3.0"}"#.utf8))?.version == "0.3.0")
    #expect(Updates.release(Data(#"{"tag_name":"v0.3.0","html_url":"javascript:alert(1)"}"#.utf8)) == nil)
    let zip = Updates.release(Data(#"{"tag_name":"v1","html_url":"https://github.com/x/y","assets":[{"browser_download_url":"https://evil.example/a.zip"},{"browser_download_url":"https://github.com/x/y/a.dmg"},{"browser_download_url":"https://github.com/x/y/a.zip"}]}"#.utf8))?.zip
    #expect(Updates.isDue(.distantPast) && Updates.isDue(.now - 1) && !Updates.isDue(.now + 6 * 86400) && Updates.isDue(.now + 30 * 86400))
    #expect(zip?.absoluteString == "https://github.com/x/y/a.zip")
}

/// Only a whole app signed like this one takes its place; a failed swap leaves the old one.
@Test func updatesAreOurs() throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString), fm = FileManager.default
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: dir) }
    func bundle(_ name: String, _ id: String) throws -> URL {
        let app = dir.appending(path: name), p = Process()
        try fm.createDirectory(at: app.appending(path: "Contents/MacOS"), withIntermediateDirectories: true)
        try fm.createDirectory(at: app.appending(path: "Contents/Resources"), withIntermediateDirectories: true)
        try fm.copyItem(at: URL(filePath: "/usr/bin/true"), to: app.appending(path: "Contents/MacOS/x"))
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": id, "CFBundleExecutable": "x", "CFBundlePackageType": "APPL"], format: .xml, options: 0).write(to: app.appending(path: "Contents/Info.plist"))
        p.executableURL = URL(filePath: "/usr/bin/codesign")
        (p.arguments, p.standardError) = (["--force", "--sign", "-", app.path], FileHandle.nullDevice)
        try p.run()
        p.waitUntilExit()
        return app
    }
    let mine = try bundle("Mine.app", "a.b"), copy = try bundle("New.app", "a.b"), other = try bundle("Other.app", "a.c"), app = dir.appending(path: "App.app")
    #expect(Updates.isOurs(copy, as: mine) && !Updates.isOurs(other, as: mine) && !Updates.isOurs(dir.appending(path: "none.app"), as: mine))
    try Data("x".utf8).write(to: copy.appending(path: "Contents/Resources/extra.txt"))
    #expect(!Updates.isOurs(copy, as: mine)) // touched on the way
    try fm.createDirectory(at: app, withIntermediateDirectories: true)
    #expect(!Updates.swap(app, with: dir.appending(path: "missing.app")) && fm.fileExists(atPath: app.path))
    #expect(Updates.swap(app, with: copy) && fm.fileExists(atPath: app.appending(path: "Contents/Info.plist").path) && !fm.fileExists(atPath: copy.path))
}

/// UPDATES=1: the real thing.
@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["UPDATES"] != nil)) func updatesLive() async { print("UPDATES", await Updates.shared.check(), Updates.version) }
