import SwiftUI

// What agents did, kept on this Mac: pages opened, controls pressed, sign-ins, and what the user answered when asked.
// samesame://agents shows it. Private tabs aren't in it (agents don't see them), typed text only where the user was asked about it or where it went to a site (Receipt.swift).

/// One step. `tool` and `what` are kept apart, so the words are made when it's shown.
struct AgentStep: Identifiable {
    var id: Int64 = 0
    var date = Date.now
    /// The conversation or the program outside it belongs to, who worked, and what the user had asked for.
    var session = "", agent = "", task = ""
    var tool = "", what = "", url = "", title = ""
    /// "" done; "allowed", "always", "declined" or "never" for a question; "failed".
    var result = ""
    /// The whole script or text the user was shown, or why it failed.
    var detail = ""
    /// What went to the site because of it, as JSON.
    var sentText = ""
    var sent: [Sent] { sentText.isEmpty ? [] : (try? JSONDecoder().decode([Sent].self, from: Data(sentText.utf8))) ?? [] }
    /// The calls it was, to be made again without the agent, as JSON.
    var callsText = ""
    var calls: [Call] { callsText.isEmpty ? [] : (try? JSONDecoder().decode([Call].self, from: Data(callsText.utf8))) ?? [] }
    /// When it was written down.
    var ended = Date.now

    var words: String {
        let none = what.isEmpty
        return switch tool {
        case "ask": L("Asked to \(what)")
        case "open": L("Opened \(what)")
        case "navigate": L("Went to \(what)")
        case "read": L("Read the page")
        case "click": none ? L("Pressed a button without a name") : L("Pressed “\(what)”")
        case "type": none ? L("Typed into a field") : L("Typed into “\(what)”")
        case "press": L("Pressed \(what)")
        case "fill": none ? L("Filled in a form") : L("Filled in: \(what)")
        case "sign_in": L("Signed in")
        case "download", "save": none ? L("Saved a file") : L("Saved a file: \(what)")
        case "arrange": L("Rearranged your tabs")
        case "drag": L("Dragged \(what)")
        case "upload": L("Gave the page a file: \(what)")
        case "handoff": none ? L("Left the page to you") : L("Left the page to you: \(what)")
        case "dialog": none ? L("Answered the page") : L("Answered the page: “\(what)”")
        case "eval": L("Ran a script")
        case "boost": L("Changed how the site looks")
        default: tool
        }
    }
}

@MainActor
enum Journal {
    static let daysKey = "agentJournalDays"
    /// 0: nothing is kept.
    static var days: Int { UserDefaults.standard.object(forKey: daysKey) as? Int ?? 90 }
    private static let reads: Set = ["snapshot", "text", "screenshot", "scroll"]
    private static let kept: Set = ["open", "navigate", "click", "type", "press", "fill", "sign_in", "handoff", "dialog", "eval", "boost", "upload", "download", "save", "drag", "arrange"]
    /// The page a conversation read last: looking at it again isn't a new step.
    static var lastRead: [String: String] = [:]

    /// The step as it stands before it's taken; nil when it isn't one to keep.
    static func step(_ tool: String, _ args: [String: Any], on tab: Tab?) async -> AgentStep? {
        guard days > 0, kept.contains(tool) || reads.contains(tool), tab?.isPrivate != true, var s = blank else { return nil }
        s.tool = reads.contains(tool) ? "read" : tool
        if let tab { (s.url, s.title) = (Agent.shortAddress(tab), tab.displayTitle) }
        let ref = args["ref"] as? String ?? ""
        func called(_ ref: String) async -> String {
            guard ref.wholeMatch(of: /(f\d+)?e\d+/) != nil else { return ref } // a number from a snapshot says nothing to the user
            guard let tab, let at = try? await Agent.locate(tab, ref) else { return "" }
            return (try? await Agent.page(tab, "return about(find(ref)).name", ["ref": at.ref], in: at.frame)) as? String ?? ""
        }
        switch tool {
        case "open", "navigate": s.what = String((args["url"] as? String ?? "").replacing(/^https?:\/\/(www\.)?/, with: "").prefix(120))
        case "click", "type", "press":
            let name = await called(ref)
            let key = args["key"] as? String ?? ""
            s.what = tool == "press" ? key + (name.isEmpty ? "" : " (\(name))") : name
        case "fill": s.what = ((try? Agent.fields(args)) ?? [:]).keys.filter { $0.wholeMatch(of: /(f\d+)?e\d+/) == nil }.sorted().joined(separator: ", ")
        case "drag": s.what = await called(args["from"] as? String ?? "") + " → " + called(args["to"] as? String ?? "")
        case "upload": s.what = (args["files"] as? [String] ?? Agent.list(args["files"])).map { ($0 as NSString).lastPathComponent }.joined(separator: ", ")
        case "handoff": s.what = args["reason"] as? String ?? ""
        case "dialog": s.what = String((tab?.dialog?.message ?? "").prefix(120))
        default: break
        }
        return s
    }

    /// How it ended.
    static func end(_ step: AgentStep?, on tab: Tab?, _ receipt: Receipt? = nil, said: String = "", error: (any Error)? = nil) {
        guard var s = step else { return Repeat.write(with: nil) }
        if s.tool == "download" || s.tool == "save" { (s.what, s.detail, s.result) = (said.firstMatch(of: /^saved (.+?) \(/).map { String($0.1) } ?? "", said, said.hasPrefix("clicked") ? "failed" : "") }
        if let tab, ["open", "navigate", "read"].contains(s.tool) { (s.url, s.title) = (Agent.shortAddress(tab), tab.displayTitle) } // where it led
        if let error { (s.result, s.detail) = ("failed", String("\(error)".prefix(300))) }
        if s.tool == "read" {
            guard lastRead[s.session] != s.url else { return Repeat.write(with: nil) }
            lastRead[s.session] = s.url
        }
        (s.sentText, s.ended) = (receipt?.text ?? "", .now)
        s.id = add(s)
        receipt?.step = s
        Repeat.write(with: s)
    }

    /// Something went out after its step was written.
    static func late(_ receipt: Receipt) {
        guard let s = receipt.step, let browser = Agent.browser else { return }
        browser.historyStore.keep(receipt.text, of: s.id, s.date)
        browser.store.journalVersion += 1
    }

    /// The user was asked.
    static func asked(_ text: String, host: String, detail: String?, _ answer: ChatSession.Answer) {
        guard days > 0, var s = blank else { return }
        (s.tool, s.what, s.detail) = ("ask", text, Receipt.veiled(String((detail ?? "").prefix(4000))))
        if host.contains(".") { s.url = "https://\(host)/" }
        s.result = switch answer { case .once, .look: "allowed"; case .always: "always"; case .deny: "declined"; case .never: "never" }
        add(s)
    }

    /// Who is at work now; nil for a conversation that began on a private page.
    static var blank: AgentStep? {
        guard let browser = Agent.browser else { return nil }
        let chat = (browser.tasks + browser.store.windows.map(\.chat)).first { $0.id.uuidString == Agent.session }
        guard chat?.isPrivate != true else { return nil }
        return AgentStep(session: Agent.session, agent: Agent.displayName(Agent.caller), task: chat?.title ?? "")
    }

    @discardableResult private static func add(_ s: AgentStep) -> Int64 {
        guard let browser = Agent.browser else { return 0 }
        let id = browser.historyStore.add(s)
        if tidied < .now - 86400 { tidied = .now; browser.tidyJournal() }
        browser.store.journalVersion += 1
        return id
    }

    private static var tidied = Date.distantPast

    /// Steps in a row of one conversation, newest first. A program outside has the same one for good: a quarter of an hour of nothing ends a run.
    struct Run: Identifiable {
        var steps: [AgentStep]
        var id: Int64 { steps[0].id }
    }
    static func runs(_ steps: [AgentStep]) -> [Run] {
        steps.reduce(into: []) { out, s in
            if let last = out.last?.steps.last, last.session == s.session, last.agent == s.agent, last.date.timeIntervalSince(s.date) < 900 { out[out.count - 1].steps.append(s) } else { out.append(Run(steps: [s])) }
        }
    }
}

extension Browser {
    func openJournal() { openInternal(Tab.journalURL, title: L("Agent Journal")) }

    func tidyJournal() {
        historyStore.clearSteps(before: .now - Double(Journal.days) * 86400)
        store.journalVersion += 1
    }
}

struct JournalView: View {
    @Environment(Browser.self) private var browser
    @AppStorage(Journal.daysKey) private var days = 90
    @State private var query = ""
    @State private var confirm = false

    var body: some View {
        let _ = browser.store.journalVersion
        let steps = browser.historyStore.steps(matching: query)
        let byDay = Dictionary(grouping: steps) { Calendar.current.startOfDay(for: $0.date) }
        ListPage(prompt: "Search what agents did", query: $query, empty: !steps.isEmpty ? nil : !query.isEmpty ? EmptyNote(icon: "magnifying-glass", title: "Nothing found")
            : EmptyNote(icon: "file-text", title: "Nothing yet", text: days == 0 ? "The journal is off in Settings → Agents." : "Pages agents open, what they press, and what you answer them stand here. Only on this Mac.")) {
            if !steps.isEmpty { Button("Clear…") { confirm = true } }
        } rows: {
            List {
                ForEach(byDay.keys.sorted(by: >), id: \.self) { day in
                    Section(dayTitle(day)) {
                        ForEach(Journal.runs(byDay[day]!)) { run in
                            HStack(spacing: 8) {
                                AgentMark().frame(width: 16)
                                Text(run.steps[0].agent).fontWeight(.semibold)
                                Text(run.steps[0].task).foregroundStyle(.secondary).lineLimit(1)
                                Spacer(minLength: 8)
                                switch Repeat.script(run.steps.reversed()) {
                                case .steps(let calls): RepeatButton(calls: calls, name: run.steps[0].task).font(.caption)
                                case .no(let why): Text(Repeat.words(why)).font(.caption).foregroundStyle(.tertiary).lineLimit(1).help(Repeat.words(why))
                                case nil: EmptyView()
                                }
                            }
                            .padding(.top, 6).listRowSeparator(.hidden)
                            ForEach(run.steps) { StepRow(step: $0).listRowSeparator(.hidden) }
                        }
                    }
                }
            }
        }
        .confirmationDialog("Clear the journal?", isPresented: $confirm) {
            Button("Clear", role: .destructive) { browser.historyStore.clearSteps(); browser.store.journalVersion += 1 }
        } message: { Text("What agents did so far can't be looked up afterwards.") }
    }
}

private struct StepRow: View {
    @Environment(Browser.self) private var browser
    let step: AgentStep
    @State private var open = false

    var body: some View {
        let url = URL(string: step.url), bad = ["failed", "declined", "never"].contains(step.result)
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(step.date.formatted(date: .omitted, time: .shortened)).font(.caption).foregroundStyle(.secondary).frame(width: 50, alignment: .leading)
                if let url { Favicon(url: URL(string: "https://\(url.host() ?? "")/favicon.ico")) } else { Color.clear.frame(width: 16, height: 16) }
                Text(step.words).lineLimit(open ? nil : 1)
                if !step.detail.isEmpty { Button(open ? "Less" : "More") { open.toggle() }.buttonStyle(.plain).font(.caption).foregroundStyle(.secondary) }
                Spacer(minLength: 8)
                if !answer.isEmpty { Text(answer).font(.caption).foregroundStyle(bad ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary)) }
                Text(url?.host() ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            if open { Text(step.detail).font(.caption.monospaced()).textSelection(.enabled).padding(.leading, 82) }
            SentRow(sent: step.sent).font(.caption).foregroundStyle(.secondary).padding(.leading, 82)
        }
        .contextMenu {
            if let url { Button("Open Page") { browser.add(Tab(url: url), select: true) } }
            if step.result == "always", let host = url?.host() { Button("Ask Again on \(host)") { browser.agentAllowedHosts = browser.agentAllowedHosts.filter { $0 != host && !$0.hasPrefix(host + "|") } } }
        }
    }

    private var answer: String {
        switch step.result {
        case "allowed": L("You allowed it")
        case "always": L("Always allowed")
        case "declined": L("You declined")
        case "never": L("Never again")
        case "failed": L("Didn't work")
        default: ""
        }
    }
}
