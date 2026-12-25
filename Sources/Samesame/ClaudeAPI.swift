import Foundation
import Security

/// Claude API over raw HTTP (Swift has no official Anthropic SDK). Billed to the user's own API key,
/// kept in the Keychain. The answer streams; its content blocks are put together here and go back into
/// the conversation as they came (thinking and fallback blocks included), as the API requires.
@MainActor
enum ClaudeAPI {
    static let model = "claude-opus-5-6"
    static let models = [ACPAgent.Model(id: model, name: "Claude Opus 5.6"), .init(id: "claude-sonnet-5-6", name: "Claude Sonnet 5.6"),
                         .init(id: "claude-haiku-5-5", name: "Claude Haiku 5.5"), .init(id: "claude-fable-5-2", name: "Claude Fable 5.2")]

    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// `onText`: "" when a new piece of text begins, then its words as they come. Returns the content and the stop reason.
    static func send(key: String, _ choice: AgentChoice, system: String, messages: [[String: Any]], onText: (String) -> Void) async throws -> [String: Any] {
        var body: [String: Any] = [
            "model": choice.usedModel,
            "max_tokens": 16000,
            "stream": true,
            "system": system,
            "tools": tools,
            "messages": messages,
            "output_config": ["effort": choice.effort.isEmpty ? "medium" : choice.effort],
            // A long conversation is summed up by the API itself. Cutting old turns here would spoil the signed thoughts after them.
            "context_management": ["edits": [["type": "compact_20260112"]]],
            // Caches the conversation prefix, so each agent step only pays full price for what's new.
            "cache_control": ["type": "ephemeral"],
        ]
        // On a safety decline the API reruns the turn on a fallback model inside the same call; Haiku has none.
        if !choice.usedModel.contains("haiku") { body["fallbacks"] = "default" }
        var request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 600
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue(key, forHTTPHeaderField: "x-api-key")
        request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        request.setValue("server-side-fallback-2026-07-01,compact-2026-01-12", forHTTPHeaderField: "anthropic-beta")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            var data = Data()
            for try await b in bytes { data.append(b) }
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            let message = (json["error"] as? [String: Any])?["message"] as? String ?? "HTTP \(status)"
            throw Failure(message: status == 401 ? L("The API key was rejected. Check it in Settings → Models.") : message)
        }
        var reply = Reply()
        for try await line in bytes.lines where line.hasPrefix("data:") {
            guard let event = try? JSONSerialization.jsonObject(with: Data(line.dropFirst(5).utf8)) as? [String: Any] else { continue }
            if let text = try reply.take(event) { onText(text) }
        }
        guard reply.ended else { throw Failure(message: L("The connection was lost before the answer ended.")) }
        return ["content": reply.content, "stop_reason": reply.stopReason]
    }

    /// Puts the blocks of a streamed answer together.
    struct Reply {
        private var blocks: [[String: Any]] = []
        private var input = "" // a tool call's arguments, as JSON text in pieces
        private(set) var stopReason = ""
        private(set) var ended = false

        /// Text to show, if the event has any; "" begins a new piece.
        mutating func take(_ e: [String: Any]) throws -> String? {
            switch e["type"] as? String {
            case "content_block_start":
                guard let block = e["content_block"] as? [String: Any] else { return nil }
                blocks.append(block)
                input = ""
                return block["type"] as? String == "text" ? "" : nil
            case "content_block_delta":
                guard let d = e["delta"] as? [String: Any], !blocks.isEmpty else { return nil }
                func add(_ key: String) { blocks[blocks.count - 1][key] = (blocks[blocks.count - 1][key] as? String ?? "") + (d[key] as? String ?? "") }
                switch d["type"] as? String {
                case "text_delta": add("text"); return d["text"] as? String
                case "thinking_delta": add("thinking")
                case "signature_delta": add("signature")
                case "compaction_delta": blocks[blocks.count - 1].merge(d.filter { $0.key != "type" }) { $1 }
                case "input_json_delta": input += d["partial_json"] as? String ?? ""
                default: break
                }
            case "content_block_stop":
                if blocks.last?["type"] as? String == "tool_use", !input.isEmpty { // cut off by max_tokens: nothing to run
                    blocks[blocks.count - 1]["input"] = (try? JSONSerialization.jsonObject(with: Data(input.utf8))) as? [String: Any] ?? [:]
                }
            case "message_delta": stopReason = (e["delta"] as? [String: Any])?["stop_reason"] as? String ?? stopReason
            case "message_stop": ended = true
            case "error": throw Failure(message: (e["error"] as? [String: Any])?["message"] as? String ?? L("The answer broke off."))
            default: break
            }
            return nil
        }

        /// What goes back into the conversation. When another model took over in the middle, the first one's thoughts and
        /// tool calls are dropped: the API takes back only its text.
        var content: [[String: Any]] {
            let last = blocks.lastIndex { $0["type"] as? String == "fallback" } ?? 0
            return blocks.enumerated().filter { i, b in i >= last || !["thinking", "redacted_thinking", "tool_use"].contains(b["type"] as? String) }.map(\.element)
        }
    }

    /// The answer joins the conversation. What came before a summary in it is no longer sent: the API wouldn't read it.
    static func add(_ content: [[String: Any]], to messages: inout [[String: Any]]) {
        var content = content
        if let i = content.lastIndex(where: { $0["type"] as? String == "compaction" && $0["content"] is String }) {
            content.removeFirst(i)
            messages = []
        }
        messages.append(["role": "assistant", "content": content])
    }

    /// The browser tools (same as the CLI / MCP server) as API tool definitions.
    static let tools: [[String: Any]] = CLI.innerTools.map { t in
        [
            "name": t.name,
            "description": t.about,
            "input_schema": [
                "type": "object",
                "properties": Dictionary(uniqueKeysWithValues: t.params.map { ($0, CLI.property($0)) }),
                "required": t.required,
            ] as [String: Any],
        ]
    }

    // MARK: Key

    static let secret = APIKey(service: "app.samesame.anthropic")
    static var key: String? { secret.value }
}

/// A key the user gave Blue for one service, in the Keychain.
struct APIKey {
    let service: String
    private var item: [CFString: Any] { [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: "api-key"] }

    var value: String? {
        var query = item
        query[kSecReturnData] = true
        var out: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func set(_ key: String?) {
        SecItemDelete(item as CFDictionary)
        guard let key, !key.isEmpty else { return }
        var add = item
        add[kSecValueData] = Data(key.utf8)
        SecItemAdd(add as CFDictionary, nil)
    }
}
