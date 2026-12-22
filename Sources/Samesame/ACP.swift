import Foundation

/// Agent Client Protocol client: runs the ACP agent (`commandcode acp`, AgentChoice.mayRun)
/// with Blue's browser tools as its MCP server. JSON-RPC 2.0, one message per line on stdio.
/// The agent signs in with its own account; Blue never sees its credentials.
@MainActor
final class ACPAgent {
    let command: String
    private weak var chat: ChatSession?
    private let process = Process()
    private let stdin = Pipe()
    private var nextID = 0
    private var pending: [Int: CheckedContinuation<Data, Error>] = [:] // result as JSON: [String: Any] isn't Sendable
    private var session: String?
    private(set) var alive = true
    var started: Bool { session != nil }
    private var starting: Task<Void, Error>?

    struct Model: Codable, Identifiable { let id: String, name: String }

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

    init(command: String, chat: ChatSession) {
        self.command = command
        self.chat = chat
        process.executableURL = URL(filePath: "/bin/zsh")
        process.arguments = Sandbox.arguments(command)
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

    private func connect() async throws {
        guard alive else { throw Failure(message: L("Couldn't start `\(command)`.")) }
        _ = try await request("initialize", ["protocolVersion": 1,
                                             "clientCapabilities": ["fs": ["readTextFile": false, "writeTextFile": false], "terminal": false]])
        let exe = Bundle.main.executablePath ?? "blue"
        let result = try await request("session/new", ["cwd": ChatSession.workDir.path,
                                                       "mcpServers": [["name": "blue", "command": exe, "args": ["mcp"],
                                                                        "env": [["name": "SAMESAME_INNER", "value": "1"], ["name": "SAMESAME_AGENT", "value": command],
                                                                                ["name": "SAMESAME_SESSION", "value": chat?.id.uuidString ?? ""]]]]])
        session = result["sessionId"] as? String
        let offer = result["models"] as? [String: Any]
        let models = (offer?["availableModels"] as? [[String: Any]] ?? []).compactMap { m in
            (m["modelId"] as? String).map { Model(id: $0, name: m["name"] as? String ?? $0) }
        }
        guard !models.isEmpty, let current = offer?["currentModelId"] as? String else { return }
        using = current
        Self.remember(try JSONEncoder().encode(models), command, "acpModels")
        Self.remember(current, command, "acpDefaultModel")
    }

    private var using: String?

    /// Switches the session to the model the user picked; "" is the agent's own.
    func use(_ model: String) async throws {
        try await start()
        guard let session, let want = model.isEmpty ? Self.standardModel(command) : model, want != using, Self.models(command).contains(where: { $0.id == want }) else { return }
        try await request("session/set_model", ["sessionId": session, "modelId": want])
        using = want
    }

    /// Sends the message and waits for the turn to end.
    func prompt(_ text: String) async throws {
        try await start()
        let result = try await request("session/prompt", ["sessionId": session ?? "", "prompt": [["type": "text", "text": ChatSession.acpPreamble + text]]])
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
        nextID += 1
        let id = nextID
        let data = try await withCheckedThrowingContinuation { c in
            pending[id] = c
            send(["jsonrpc": "2.0", "id": id, "method": method, "params": params])
        }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }

    private func send(_ message: [String: Any]) {
        guard alive, var data = try? JSONSerialization.data(withJSONObject: message) else { return }
        data.append(10)
        try? stdin.fileHandleForWriting.write(contentsOf: data)
    }

    private func handle(_ m: [String: Any]) {
        let method = m["method"] as? String
        if method == nil, let id = m["id"] as? Int, let c = pending.removeValue(forKey: id) {
            if let error = m["error"] as? [String: Any] {
                c.resume(throwing: Failure(message: error["message"] as? String ?? "agent error"))
            } else {
                c.resume(returning: (try? JSONSerialization.data(withJSONObject: m["result"] as? [String: Any] ?? [:])) ?? Data("{}".utf8))
            }
            return
        }
        let params = m["params"] as? [String: Any] ?? [:]
        switch method {
        case "session/update":
            let u = params["update"] as? [String: Any] ?? [:]
            switch u["sessionUpdate"] as? String {
            case "agent_message_chunk":
                if let t = (u["content"] as? [String: Any])?["text"] as? String { chat?.acpText(t) }
            case "tool_call":
                chat?.acpTool(u["title"] as? String ?? "tool", u["rawInput"] as? [String: Any] ?? [:])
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

    /// Blue's tools go through (they ask the user themselves); the agent's own tools (shell, files)
    /// are refused — page text must not reach the user's Mac.
    private func answerPermission(_ id: Any, _ params: [String: Any]) async {
        let call = params["toolCall"] as? [String: Any] ?? [:]
        let title = call["title"] as? String ?? ""
        let options = params["options"] as? [[String: Any]] ?? []
        func option(_ kind: String) -> String? { options.first { $0["kind"] as? String == kind }?["optionId"] as? String }
        // Browser tools ask the user themselves when they need to (Agent.approvalNeeded).
        // The whole name: some agents title a shell command with its own words.
        let allowed = title.hasPrefix("mcp__blue__") && CLI.innerTools.contains { $0.name == title.dropFirst("mcp__blue__".count) }
        let choice = allowed ? option("allow_once") : option("reject_once")
        let outcome: [String: Any] = choice.map { ["outcome": "selected", "optionId": $0] } ?? ["outcome": "cancelled"]
        send(["jsonrpc": "2.0", "id": id, "result": ["outcome": outcome]])
    }

    private func ended() {
        alive = false
        for c in pending.values { c.resume(throwing: Failure(message: L("`\(command)` stopped. Is it installed and signed in?"))) }
        pending = [:]
    }
}
