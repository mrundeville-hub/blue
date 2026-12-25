import Foundation

/// Agent Client Protocol client: runs the ACP agent (`commandcode acp`, `cursor-agent acp` or `grok agent stdio`, AgentChoice.mayRun)
/// with Blue's browser tools as its MCP server. JSON-RPC 2.0, one message per line on stdio.
/// Command Code signs in with its own account and Blue never sees it; Cursor and Grok have a sign-in made for Blue (AgentAccount).
/// Pi speaks a protocol of its own: PiAgent.
@MainActor
class ACPAgent {
    let command: String
    weak var chat: ChatSession?
    private let process = Process()
    private let stdin = Pipe()
    private let writing = DispatchQueue(label: "agent.stdin")
    private var nextID = 0
    private var pending: [Int: CheckedContinuation<Data, Error>] = [:] // result as JSON: [String: Any] isn't Sendable
    var session: String?
    private(set) var alive = true
    var started: Bool { session != nil }
    private var starting: Task<Void, Error>?

    struct Model: Codable, Identifiable {
        let id: String, name: String
        /// It takes no pictures, as far as the agent says.
        var blind: Bool?
    }

    // The agent's models and the user's pick, remembered per command.
    static func models(_ command: String) -> [Model] {
        (UserDefaults.standard.dictionary(forKey: "acpModels")?[command] as? Data).flatMap { try? JSONDecoder().decode([Model].self, from: $0) } ?? []
    }
    static func model(_ command: String) -> String? {
        UserDefaults.standard.dictionary(forKey: "acpModel")?[command] as? String
    }
    /// The one the agent takes when nobody chooses.
    static func standardModel(_ command: String) -> String? { UserDefaults.standard.dictionary(forKey: "acpDefaultModel")?[command] as? String }
    static func choose(_ model: String, for command: String) { remember(model, command, "acpModel") }
    private static func remember(_ value: Any, _ command: String, _ key: String) {
        UserDefaults.standard.set((UserDefaults.standard.dictionary(forKey: key) ?? [:]).merging([command: value]) { $1 }, forKey: key)
    }

    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    static func of(_ command: String, chat: ChatSession) -> ACPAgent {
        switch Sandbox.program(command) {
        case "pi": PiAgent(command: command, chat: chat)
        case Cursor.program: CursorAgent(command: command, chat: chat)
        case Grok.program: GrokAgent(command: command, chat: chat)
        default: ACPAgent(command: command, chat: chat)
        }
    }

    /// `line`: how the program is started, when the command alone doesn't say it all.
    init(command: String, chat: ChatSession, line: String? = nil, environment: [String: String] = [:]) {
        self.command = command
        self.chat = chat
        process.executableURL = URL(filePath: "/bin/zsh")
        process.arguments = Sandbox.arguments(line ?? command)
        process.environment = ProcessInfo.processInfo.environment.merging(environment) { $1 }
        process.currentDirectoryURL = ChatSession.workDir
        process.standardInput = stdin
        let stdout = Pipe()
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        let lines = LineReader()
        stdout.fileHandleForReading.readabilityHandler = { [weak self] h in
            let data = h.availableData
            let messages = lines.feed(data).compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
            let eof = data.isEmpty
            // The main queue keeps messages in order (a Task per batch wouldn't promise that).
            nonisolated(unsafe) let batch = messages
            DispatchQueue.main.async { MainActor.assumeIsolated {
                batch.forEach { self?.handle($0) }
                if eof { self?.ended() }
            } }
            if eof { h.readabilityHandler = nil }
        }
        do { try process.run() } catch { alive = false }
    }

    /// Starts the agent's session once, however many callers ask.
    func start() async throws {
        if starting == nil { starting = Task { try await connect() } }
        do { try await starting!.value } catch { starting = nil; throw error }
    }

    /// Blue's own tools, as an MCP server the agent starts.
    static func server(_ command: String, _ chat: ChatSession?) -> (program: String, args: [String], environment: [String: String]) {
        (Bundle.main.executablePath ?? "blue", ["mcp"],
         ["SAMESAME_INNER": "1", "SAMESAME_AGENT": command, "SAMESAME_SESSION": chat?.id.uuidString ?? "", "HOME": NSHomeDirectory()]) // that of Cursor and Grok is another
    }

    func connect() async throws {
        guard alive else { throw Failure(message: L("Couldn't start `\(command)`.")) }
        let account = AgentAccount.of(command)
        if let account, !account.signedIn, process.environment?[Cursor.variable] == nil { throw signedOut(account) }
        let agent = try await request("initialize", ["protocolVersion": 1,
                                             "clientCapabilities": ["fs": ["readTextFile": false, "writeTextFile": false], "terminal": false]])
        seesPictures = ((agent["agentCapabilities"] as? [String: Any])?["promptCapabilities"] as? [String: Any])?["image"] as? Bool == true
        let blue = Self.server(command, chat)
        let result: [String: Any]
        do {
            result = try await request("session/new", ["cwd": ChatSession.workDir.path,
                                                       "mcpServers": [["name": "blue", "command": blue.program, "args": blue.args,
                                                                        "env": blue.environment.map { ["name": $0, "value": $1] }]]])
        } catch let e as Failure where account != nil && e.message.hasPrefix("Authentication required") {
            account!.expired()
            throw signedOut(account!)
        }
        session = result["sessionId"] as? String
        let offer = result["models"] as? [String: Any]
        let models = (offer?["availableModels"] as? [[String: Any]] ?? []).compactMap { m in
            (m["modelId"] as? String).map { Model(id: $0, name: m["name"] as? String ?? $0) }
        }
        try offers(models, now: offer?["currentModelId"] as? String)
    }

    /// It learns of a sign-in only as it starts, so this one is of no more use.
    private func signedOut(_ account: AgentAccount) -> Failure {
        close()
        return Failure(message: L("Sign in to \(account.name) in Settings → Models."))
    }

    func offers(_ models: [Model], now current: String?) throws {
        guard !models.isEmpty, let current else { return }
        using = current
        Self.remember(try JSONEncoder().encode(models), command, "acpModels")
        Self.remember(current, command, "acpDefaultModel")
    }

    private(set) var using: String?
    private var seesPictures = false
    /// Known once it has started.
    var takesPictures: Bool { seesPictures }

    static func image(_ jpeg: Data) -> [String: Any] { ["type": "image", "mimeType": "image/jpeg", "data": jpeg.base64EncodedString()] }
    static var blind: Failure { Failure(message: L("This agent can't see pictures. Choose another one, or ask without the picture.")) }

    /// Switches the session to the model the user picked; "" is the agent's own.
    func use(_ model: String) async throws {
        try await start()
        guard let want = model.isEmpty ? Self.standardModel(command) : model, want != using, Self.models(command).contains(where: { $0.id == want }) else { return }
        try await select(want)
        using = want
    }

    func select(_ model: String) async throws {
        try await request("session/set_model", ["sessionId": session ?? "", "modelId": model])
    }

    /// Sends the message and waits for the turn to end.
    func prompt(_ text: String, _ pictures: [Data] = []) async throws {
        try await start()
        let result = try await request("session/prompt", ["sessionId": session ?? "", "prompt": [["type": "text", "text": ChatSession.acpPreamble + text]] + pictures.map(Self.image)])
        switch result["stopReason"] as? String {
        case "refusal": throw Failure(message: L("The agent declined this request."))
        case "max_tokens": throw Failure(message: L("The reply was cut off."))
        default: break
        }
    }

    func cancel() {
        guard let session else { return }
        send(["jsonrpc": "2.0", "method": "session/cancel", "params": ["sessionId": session]])
    }

    func close() {
        alive = false
        if process.isRunning { process.terminate() }
    }

    // MARK: JSON-RPC

    @discardableResult
    private func request(_ method: String, _ params: [String: Any]) async throws -> [String: Any] {
        try await ask { ["jsonrpc": "2.0", "id": $0, "method": method, "params": params] }
    }

    /// Sends what `message` makes of a new id, and waits for the answer to it.
    @discardableResult
    func ask(_ message: (Int) -> [String: Any]) async throws -> [String: Any] {
        nextID += 1
        let id = nextID
        let data = try await withCheckedThrowingContinuation { c in
            pending[id] = c
            send(message(id))
        }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }

    /// The answer to `id` came: its result, or what went wrong.
    func answered(_ id: Int, _ result: [String: Any]?, error: String?) {
        guard let c = pending.removeValue(forKey: id) else { return }
        if let error { c.resume(throwing: Failure(message: error)) } else {
            c.resume(returning: (try? JSONSerialization.data(withJSONObject: result ?? [:])) ?? Data("{}".utf8))
        }
    }

    func send(_ message: [String: Any]) {
        guard alive, var data = try? JSONSerialization.data(withJSONObject: message) else { return }
        data.append(10)
        // Pictures are megabytes: the window doesn't wait until the agent has read them.
        writing.async { [data, to = stdin.fileHandleForWriting] in try? to.write(contentsOf: data) }
    }

    func handle(_ m: [String: Any]) {
        let method = m["method"] as? String
        if method == nil, let id = m["id"] as? Int {
            return answered(id, m["result"] as? [String: Any], error: (m["error"] as? [String: Any]).map { $0["message"] as? String ?? "agent error" })
        }
        let params = m["params"] as? [String: Any] ?? [:]
        switch method {
        case "session/update":
            let u = params["update"] as? [String: Any] ?? [:]
            switch u["sessionUpdate"] as? String {
            case "agent_message_chunk":
                if let t = (u["content"] as? [String: Any])?["text"] as? String { chat?.acpText(t) }
            case "tool_call", "tool_call_update":
                if let (tool, args) = called(u) { chat?.acpTool(tool, args) }
            default: break
            }
        case "session/request_permission":
            guard let id = m["id"] else { return }
            Task { await answerPermission(id, params) }
        case .some:
            if let id = m["id"] { send(["jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": "not supported"]]) }
        case nil:
            break
        }
    }

    /// The tool a call is of, once it is known.
    func called(_ update: [String: Any]) -> (String, [String: Any])? {
        update["sessionUpdate"] as? String == "tool_call" ? (update["title"] as? String ?? "tool", update["rawInput"] as? [String: Any] ?? [:]) : nil
    }

    /// Whether the call it asks about is of this tool of Blue's. The whole name: some agents title a shell command with its own words.
    func names(_ call: [String: Any], _ tool: String) -> Bool { call["title"] as? String == "mcp__blue__" + tool }

    /// Blue's tools go through (they ask the user themselves); the agent's own tools (shell, files)
    /// are refused — page text must not reach the user's Mac.
    private func answerPermission(_ id: Any, _ params: [String: Any]) async {
        let call = params["toolCall"] as? [String: Any] ?? [:]
        let options = params["options"] as? [[String: Any]] ?? []
        func option(_ kind: String) -> String? { options.first { $0["kind"] as? String == kind }?["optionId"] as? String }
        // Browser tools ask the user themselves when they need to (Agent.approvalNeeded).
        let allowed = CLI.innerTools.contains { names(call, $0.name) }
        let choice = allowed ? option("allow_once") : option("reject_once")
        let outcome: [String: Any] = choice.map { ["outcome": "selected", "optionId": $0] } ?? ["outcome": "cancelled"]
        send(["jsonrpc": "2.0", "id": id, "result": ["outcome": outcome]])
    }

    var stopped: Failure { Failure(message: L("`\(command)` stopped. Is it installed and signed in?")) }

    func ended() {
        alive = false
        for c in pending.values { c.resume(throwing: stopped) }
        pending = [:]
    }
}
