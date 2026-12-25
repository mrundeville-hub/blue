import Foundation

/// Grok in the chat (`grok agent stdio`, which its documentation offers to custom applications), on the user's Grok plan.
@MainActor
enum Grok {
    nonisolated static let program = "grok"
    static let account = AgentAccount(program: program, name: "Grok", site: "x.ai", files: [".grok/config.toml": settings, ".grok/blue.md": profile])

    /// What it reads on pages isn't sent along as telemetry, and it doesn't fetch itself anew into this home.
    static let settings = """
    [cli]
    auto_update = false
    [features]
    telemetry = false
    [permission]
    deny = ["Bash", "Edit", "WebFetch"]
    """

    /// Nothing but the way to Blue's tools: its shell, files, pictures and helpers aren't there.
    static let profile = """
    ---
    name: blue
    description: Works in the Blue browser
    tools: search_tool, use_tool
    ---
    You are the assistant in Blue, a web browser. Work with the tools of the server "blue".
    """
}

final class GrokAgent: ACPAgent {
    init(command: String, chat: ChatSession) {
        let account = Grok.account
        account.prepare()
        super.init(command: command, chat: chat, line: command.replacing(/\bagent\b/, with: "agent --no-leader --agent-profile '\(account.home.path)/.grok/blue.md'"), environment: account.environment)
    }

    override func names(_ call: [String: Any], _ tool: String) -> Bool { (call["rawInput"] as? [String: Any]).flatMap(Self.tool)?.0 == tool }

    /// Every call of another program's tool is a `use_tool`; an update says of which.
    override func called(_ update: [String: Any]) -> (String, [String: Any])? {
        if let begun = super.called(update) { return ["use_tool", "search_tool"].contains(begun.0) ? nil : begun }
        return (update["rawInput"] as? [String: Any]).flatMap(Self.tool)
    }

    private static func tool(_ input: [String: Any]) -> (String, [String: Any])? {
        guard input["variant"] as? String == "UseTool", let name = input["tool_name"] as? String, name.hasPrefix("blue__") else { return nil }
        return (String(name.dropFirst(6)), input["tool_input"] as? [String: Any] ?? [:])
    }

    /// Blue's tools reach it a moment after the session begins; a question before that would go without them.
    private var ready = false

    override func connect() async throws {
        try await super.connect()
        for _ in 0..<100 where !ready && alive { try await Task.sleep(for: .milliseconds(50)) }
    }

    override func handle(_ m: [String: Any]) {
        if m["method"] as? String == "_x.ai/mcp_initialized" { ready = true }
        super.handle(m)
    }
}
