import Foundation

/// Pi in the chat: its RPC mode, made for other programs' interfaces. One JSON object per line on stdio.
/// Models and keys are the ones the user set up in Pi. It starts with Blue's tools and no others: no shell, files, extensions or skills.
final class PiAgent: ACPAgent {
    /// Adds Blue's tools for this run; the user's own list of servers isn't touched.
    private static let plugin = #"export default pi => pi.registerMcpServer("blue", JSON.parse(process.env.PI_BLUE_SERVER))"#

    init(command: String, chat: ChatSession) {
        let file = ChatSession.workDir.appending(path: "pi-blue.js")
        try? Data(Self.plugin.utf8).write(to: file, options: .atomic)
        let blue = Self.server(command, chat)
        // direct: the model sees the tools at once. A handoff waits for the user, longer than Pi's usual minute.
        let server: [String: Any] = ["command": blue.program, "args": blue.args, "env": blue.environment, "exposure": "direct", "timeout": 3600]
        super.init(command: command, chat: chat,
                   line: command + " --mode rpc --no-session --no-approve --no-extensions --extension builtin:mcp --extension '\(file.path)' --no-skills --no-prompt-templates --no-context-files --tools 'mcp__blue__*'",
                   environment: ["PI_BLUE_SERVER": String(decoding: (try? JSONSerialization.data(withJSONObject: server)) ?? Data(), as: UTF8.self)])
    }

    private func request(_ type: String, _ fields: [String: Any] = [:]) async throws -> [String: Any] {
        try await ask { fields.merging(["id": "\($0)", "type": type]) { $1 } }
    }

    override func connect() async throws {
        guard alive else { throw Failure(message: L("Couldn't start `\(command)`.")) }
        let state = try await request("get_state")
        let models = try await request("get_available_models")["models"] as? [[String: Any]] ?? []
        let several = Set(models.compactMap { $0["provider"] as? String }).count > 1
        try offers(models.compactMap { m in
            Self.id(m).map { Model(id: $0, name: (m["name"] as? String ?? $0) + (several ? " · \(m["provider"] as? String ?? "")" : ""),
                                          blind: (m["input"] as? [String]).map { !$0.contains("image") }) }
        }, now: (state["model"] as? [String: Any]).flatMap(Self.id))
        session = state["sessionId"] as? String ?? ""
    }

    /// "openrouter/openai/gpt-5": the provider, then the model's own id.
    private static func id(_ m: [String: Any]) -> String? {
        guard let provider = m["provider"] as? String, let id = m["id"] as? String else { return nil }
        return provider + "/" + id
    }

    override func select(_ model: String) async throws {
        let parts = model.split(separator: "/", maxSplits: 1).map(String.init)
        guard parts.count == 2 else { return }
        _ = try await request("set_model", ["provider": parts[0], "modelId": parts[1]])
    }

    /// Pi would leave them out without a word.
    override var takesPictures: Bool { Self.models(command).first { $0.id == using }?.blind != true }

    /// The turn under way, and what went wrong in its last answer: Pi may still try again by itself.
    private var turn: CheckedContinuation<Void, Error>?
    private var trouble: String?

    override func prompt(_ text: String, _ pictures: [Data] = []) async throws {
        try await start()
        guard alive else { throw stopped }
        trouble = nil
        try await withCheckedThrowingContinuation { c in
            turn = c
            send(["id": "prompt", "type": "prompt", "message": ChatSession.acpPreamble + text, "images": pictures.map(Self.image)])
        }
    }

    private func finish(_ error: Error?) {
        if let error { turn?.resume(throwing: error) } else { turn?.resume() }
        turn = nil
    }

    override func cancel() { send(["type": "abort"]) }

    override func ended() {
        super.ended()
        finish(stopped)
    }

    override func handle(_ m: [String: Any]) {
        switch m["type"] as? String {
        case "response":
            let error = m["success"] as? Bool == true ? nil : m["error"] as? String ?? "agent error"
            if let id = (m["id"] as? String).flatMap(Int.init) { answered(id, m["data"] as? [String: Any], error: error) }
            else if m["id"] as? String == "prompt", let error { finish(Failure(message: error)) }
        case "message_update":
            let e = m["assistantMessageEvent"] as? [String: Any] ?? [:]
            if e["type"] as? String == "text_delta", let t = e["delta"] as? String { chat?.acpText(t) }
        case "tool_execution_start":
            chat?.acpTool(m["toolName"] as? String ?? "tool", m["args"] as? [String: Any] ?? [:])
        case "message_end":
            guard let message = m["message"] as? [String: Any], message["role"] as? String == "assistant" else { return }
            trouble = switch message["stopReason"] as? String {
            case "error": message["errorMessage"] as? String ?? "agent error"
            case "length": L("The reply was cut off.")
            default: nil
            }
        case "agent_settled":
            finish(trouble.map { Failure(message: $0) })
        default: break
        }
    }
}
