import Foundation

/// Cursor in the chat (`cursor-agent acp`, which its documentation offers to custom clients), on the user's Cursor plan:
/// signed in for Blue (AgentAccount), or with a key made on cursor.com.
@MainActor
enum Cursor {
    nonisolated static let program = "cursor-agent"
    static let key = APIKey(service: "app.samesame.cursor"), variable = "CURSOR_API_KEY"
    static let keyPage = URL(string: "https://cursor.com/dashboard/api")!
    /// Its own way for a sandbox without the Keychain: the sign-in is in a file, for this user only.
    static let account = AgentAccount(program: program, name: "Cursor", site: "cursor.com",
                                      environment: ["AGENT_CLI_CREDENTIAL_STORE": "file", "NO_OPEN_BROWSER": "1"], files: [".cursor/cli-config.json": settings])

    /// Its shell, files and page loading are closed; Blue's tools ask before each call (ACPAgent.answerPermission).
    static let settings = #"{"version":1,"editor":{"vimMode":false},"approvalMode":"allowlist","permissions":{"allow":[],"deny":["Shell(*)","Read(**)","Write(**)","WebFetch(*)"]}}"#
}

final class CursorAgent: ACPAgent {
    init(command: String, chat: ChatSession) {
        let account = Cursor.account
        account.prepare()
        super.init(command: command, chat: chat, environment: account.environment.merging(account.signedIn ? [:] : Cursor.key.value.map { [Cursor.variable: $0] } ?? [:]) { $1 })
    }

    /// How it names one of Blue's tools when it asks whether it may be used.
    override func names(_ call: [String: Any], _ tool: String) -> Bool { call["title"] as? String == "blue-\(tool): \(tool)" }

    /// A call begins without a name; which tool it is comes with an update.
    override func called(_ update: [String: Any]) -> (String, [String: Any])? {
        if let begun = super.called(update) { return begun.0 == "MCP: tool" ? nil : begun }
        guard let input = update["rawInput"] as? [String: Any], input["providerIdentifier"] as? String == "blue", let tool = input["toolName"] as? String else { return nil }
        return (tool, input["args"] as? [String: Any] ?? [:])
    }
}
