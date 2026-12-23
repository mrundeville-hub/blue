import SwiftUI
import WebKit

// What really went to a site because of a step an agent took, from what WebKit hands to the network and not from the agent's words.
// A form's submission stands in its navigation, what a page's script sends in the requests `Loads` hears of, both with their body.
// (macOS 27's willSubmitForm isn't used: it leaves out text areas and lists, and 27.0 declares it without ever calling it.)
// Of the values only those are kept that also stood, for the user to see, in a field of the page: nothing hidden, no token, and
// what the page library calls a secret only by its field's name.
// ponytail: a WebSocket, a beacon and what a service worker sends aren't seen; the receipt says that it saw nothing.

/// One thing sent. An empty `to`: something should have been, and nothing was seen.
struct Sent: Codable, Equatable {
    /// `value` "" is a secret: it went, and isn't kept.
    struct Field: Codable, Equatable { var label = "", value = ""; var name: String { label.isEmpty ? L("Text") : label } }
    var at = Date.now
    /// Site and path.
    var to = ""
    /// By a form, and the button it went off with; else by the page's script.
    var form = false, by = ""
    var fields: [Field] = []
    /// Other values in it, not kept; nil = what was in it can't be told.
    var more: Int?
    var size: Int?
}

/// Open from the moment an agent's step begins until its next one, the user's first touch, another page, or five seconds after it ended.
@MainActor
final class Receipt {
    /// What the page held when it was pressed or its form went off (`holding` in the page library).
    struct Held {
        struct Field { var name = "", label = "", value = "", shown = "", secret = false }
        /// `whole`: these are the very fields WebKit took for the form.
        var by = "", whole = false, fields: [Field] = []
    }

    private(set) var sent: [Sent] = []
    /// The step sends or deletes something, by what the user was asked.
    var expects = false
    /// Its step in the journal, once that is written.
    var step: AgentStep?
    private weak var tab: Tab?
    private let began = Date.now

    init?(_ tool: String, for step: AgentStep?) { guard step != nil, Agent.acts.contains(tool), tool != "eval", tool != "boost" else { return nil } }

    func start(on t: Tab) { tab = t; t.loads.receipt = self }

    /// For the journal: also that nothing was seen where something should have been.
    var text: String {
        let all = sent.isEmpty && expects && tab != nil ? [Sent()] : Array(sent.sorted { ($0.form ? 1 : 0, $0.fields.count) > ($1.form ? 1 : 0, $1.fields.count) }.prefix(6))
        return all.isEmpty ? "" : (try? JSONEncoder().encode(all)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    private var open: Bool { step.map { $0.ended.timeIntervalSinceNow > -5 } ?? true }

    /// The page waits meanwhile, so its fields are still there to ask for.
    func form(_ action: WKNavigationAction) async {
        guard open, let url = action.request.url else { return }
        let get = action.request.httpMethod == "GET", body = get ? url.query(percentEncoded: true).map { Data($0.utf8) } : action.request.httpBody
        let held = await held(in: action.value(forKey: "sourceFrame") as? WKFrameInfo)
        add(Self.sent(url, form: true, body: body, size: get ? nil : body?.count, held))
    }

    func request(_ r: URLRequest) {
        guard open, let url = r.url else { return }
        let body = r.httpBody, size = body?.count ?? r.value(forHTTPHeaderField: "Content-Length").flatMap(Int.init)
        Task {
            // Told at once, so that it counts even if the page is gone before it answers.
            add(Self.sent(url, form: false, body: body, size: size, nil))
            if let held = await held(in: nil) { add(Self.sent(url, form: false, body: body, size: size, held)) }
        }
    }

    private func add(_ s: Sent) {
        if let i = sent.firstIndex(where: { $0.to == s.to && $0.form == s.form }) {
            guard s.fields.count > sent[i].fields.count else { return }
            sent[i] = s
        } else { sent.append(s) }
        if step != nil { Journal.late(self) }
    }

    private func held(in frame: WKFrameInfo?) async -> Held? {
        guard let tab else { return nil }
        var frames: [Agent.Frame?] = [nil]
        if let frame { if !frame.isMainFrame { tab.frameCount += 1; frames = [.init(info: frame, tag: "f\(tab.frameCount)", path: [])] } }
        else { frames += await Agent.frames(tab).map(Optional.some) }
        for f in frames {
            guard let h = (try? await Agent.page(tab, "return S.held", in: f)) as? [String: Any], let at = h["at"] as? Double, at / 1000 >= began.timeIntervalSince1970 - 0.1 else { continue }
            return Held(by: h["by"] as? String ?? "", whole: h["whole"] as? Bool == true, fields: (h["fields"] as? [[String: Any]] ?? []).map {
                .init(name: $0["name"] as? String ?? "", label: $0["label"] as? String ?? "", value: $0["value"] as? String ?? "", shown: $0["shown"] as? String ?? "", secret: $0["secret"] as? Bool == true)
            })
        }
        return nil
    }

    // MARK: Reading what was sent

    nonisolated static func sent(_ url: URL, form: Bool, body: Data?, size: Int?, _ held: Held?) -> Sent {
        var s = Sent(to: place(url), form: form, by: form ? held?.by ?? "" : "", size: size)
        if let values = body.flatMap(values) {
            var used: Set<Int> = []
            for f in held?.fields ?? [] {
                let want = flat(f.value)
                guard let i = values.firstIndex(where: { v in
                    let got = flat(v.value)
                    if !f.name.isEmpty, v.name == f.name { return f.secret || got == want }
                    // Without its name a short value may be anything, and one that holds the text may be the page's markup around it.
                    return !f.secret && want.count >= 3 && (got == want || want.count >= 8 && got.contains(want))
                }) else { continue }
                used.insert(i)
                s.fields.append(field(f))
            }
            s.more = values.count - used.count
        } else if form, held?.whole == true { // with a file in it WebKit doesn't show the body, but these were just taken for it
            s.fields = held!.fields.map(field)
        }
        s.fields = Array(s.fields.prefix(40))
        return s
    }

    nonisolated private static func field(_ f: Held.Field) -> Sent.Field {
        let shown = f.secret ? "" : veiled(f.shown)
        return Sent.Field(label: String(f.label.prefix(80)), value: shown.count > 300 ? shown.prefix(300) + "…" : shown)
    }

    /// "example.com/contact": no query, and nothing long that may be a key.
    nonisolated static func place(_ url: URL) -> String {
        let path = url.path.split(separator: "/").map { $0.count > 30 && !$0.contains("-") ? "…" : String($0) }.joined(separator: "/")
        return String(((url.host() ?? "").replacing(/^www\./, with: "") + (path.isEmpty ? "" : "/" + path)).prefix(120))
    }

    /// Everything a body says, by name: of a form, of its multipart kind, or the ends of a JSON tree. nil = some other kind.
    nonisolated static func values(_ body: Data) -> [(name: String, value: String)]? {
        guard body.count <= 1_000_000 else { return nil }
        var out: [(name: String, value: String)] = []
        func walk(_ x: Any, _ name: String) {
            switch x {
            case let d as [String: Any]: for (k, v) in d { walk(v, k) }
            case let a as [Any]: for v in a { walk(v, name) }
            case let s as String:
                if s.hasPrefix("{") || s.hasPrefix("["), let inner = try? JSONSerialization.jsonObject(with: Data(s.utf8)) { walk(inner, name) } else if !s.isEmpty { out.append((name, s)) }
            case is NSNull: break
            default: out.append((name, "\(x)"))
            }
        }
        if let json = try? JSONSerialization.jsonObject(with: body) { walk(json, ""); return out }
        let text = String(decoding: body, as: UTF8.self)
        if text.hasPrefix("--"), let line = text.firstRange(of: "\r\n") {
            for part in text[line.upperBound...].components(separatedBy: "\r\n" + text[..<line.lowerBound]) {
                guard let m = part.firstMatch(of: /(?s)^(?:\r\n)?(.*?)\r\n\r\n(.*)$/), let name = m.1.firstMatch(of: /name="([^"]*)"/) else { continue }
                walk(m.1.firstMatch(of: /filename="([^"]*)"/).map { String($0.1) } ?? String(m.2), String(name.1))
            }
            return out
        }
        guard text.contains("="), !text.contains(where: \.isWhitespace) else { // plain words, or something else altogether
            return text.unicodeScalars.contains { $0 == "\u{FFFD}" || $0.value < 32 && !"\n\r\t".unicodeScalars.contains($0) } ? nil : [("", text)]
        }
        for pair in text.split(separator: "&") {
            let two = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map { $0.replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? String($0) }
            walk(two.count > 1 ? two[1] : "", two[0])
        }
        return out
    }

    nonisolated private static func flat(_ s: String) -> String { s.split(whereSeparator: \.isWhitespace).joined(separator: " ") }

    /// 13 to 19 digits that add up like a card's become dots, wherever they were typed.
    nonisolated static func veiled(_ s: String) -> String {
        s.replacing(/\d(?:[ -]?\d){12,18}/) { m in
            let digits = m.0.compactMap(\.wholeNumberValue).reversed().enumerated().map { i, d in i % 2 == 0 ? d : d * 2 > 9 ? d * 2 - 9 : d * 2 }
            return digits.reduce(0, +) % 10 == 0 ? "••••" : String(m.0)
        }
    }
}

/// Under its step in the journal: one line, opening for the fields.
struct SentRow: View {
    let sent: [Sent]
    @State var open = false

    var body: some View {
        if let first = sent.first {
            Button { open.toggle() } label: {
                HStack(spacing: 6) {
                    Text(Self.line(first)).lineLimit(1)
                    Icon(open ? "caret-up" : "caret-down", size: 9)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            if open {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(details.enumerated()), id: \.offset) { Text($1) }
                }
                .textSelection(.enabled).padding(.leading, 10)
                .overlay(alignment: .leading) { Rectangle().fill(.primary.opacity(0.12)).frame(width: 1) }
            }
        }
    }

    static func line(_ s: Sent) -> String {
        s.to.isEmpty ? L("Blue saw nothing being sent") : s.fields.isEmpty ? L("Sent to \(s.to)") : L("Sent to \(s.to): \(s.fields.map(\.name).joined(separator: ", "))")
    }

    private var details: [String] {
        guard let s = sent.first, !s.to.isEmpty else { return [L("If something was, it went a way Blue can't see.")] }
        var out = s.fields.map { $0.name + ": " + ($0.value.isEmpty ? L("•••• (not kept)") : $0.value) }
        if let more = s.more { if more > 0 { out.append(L("Other values, not kept: \(more). Hidden fields, codes and the like.")) } } else { out.append(L("What else was in it Blue can't tell.")) }
        out.append((s.form ? s.by.isEmpty ? L("By a form on the page") : L("By a form on the page, with “\(s.by)”") : L("By the page's own script"))
            + (s.size.map { " · " + $0.formatted(.byteCount(style: .file)) } ?? "") + " · " + s.at.formatted(date: .omitted, time: .standard))
        return out + sent.dropFirst().map { Self.line($0) }
    }
}
