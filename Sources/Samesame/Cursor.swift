import Foundation

/// Cursor's agent in the chat (`cursor-agent acp`, which its documentation offers to custom clients), on the user's Cursor plan.
/// It gets a home folder of its own: in the user's, their settings let commands run without a question and add other programs' tools.
/// Its sign-in stays out of reach with the rest of the Keychain, so it works with a key the user makes on cursor.com.
@MainActor
enum Cursor {
    nonisolated static let program = "cursor-agent"
    static let key = APIKey(service: "app.samesame.cursor"), variable = "CURSOR_API_KEY"
    static let keyPage = URL(string: "https://cursor.com/dashboard/api")!
    static var home: URL { ChatSession.workDir.appending(path: "cursor") }

    /// Its shell, files and page loading are closed; Blue's tools ask before each call (ACPAgent.answerPermission).
    static let settings = #"{"version":1,"editor":{"vimMode":false},"approvalMode":"allowlist","permissions":{"allow":[],"deny":["Shell(*)","Read(**)","Write(**)","WebFetch(*)"]}}"#

    /// Written anew at every start.
    static func environment() -> [String: String] {
        let dir = home.appending(path: ".cursor")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? Data(settings.utf8).write(to: dir.appending(path: "cli-config.json"), options: .atomic)
        return key.value.map { [variable: $0] } ?? [:]
    }

    /// How it names one of Blue's tools when it asks whether it may be used.
    static func title(_ tool: String) -> String { "blue-\(tool): \(tool)" }

    /// A tool call begins under this name; which tool it is comes with an update.
    static let unnamed = "MCP: tool"
    static func call(_ update: [String: Any]) -> (String, [String: Any])? {
        guard let input = update["rawInput"] as? [String: Any], input["providerIdentifier"] as? String == "blue", let tool = input["toolName"] as? String else { return nil }
        return ("mcp__blue__" + tool, input["args"] as? [String: Any] ?? [:])
    }
}
