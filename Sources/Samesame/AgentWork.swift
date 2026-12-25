import SwiftUI

// What agents are doing, for the user: which pages they have open now, the step under way on each,
// and the pages they opened over the last two hours. Shown at the bottom of the sidebar.

/// A page an agent had open. In memory only: gone after two hours or when Blue quits.
struct AgentVisit: Identifiable {
    let id = UUID()
    let url: URL
    var title: String
    var agent: String
    var date: Date

    static let keep: TimeInterval = 2 * 3600
}

extension Agent {
    /// Who is calling, for the user's eyes only (nothing is decided by it). The default is the chat's own Claude API loop.
    @TaskLocal static var caller = "Claude"
    /// The chat a call belongs to ("" = an agent outside Blue), so stopping it takes its questions with it.
    @TaskLocal static var session = ""

    /// "claude-code" → "Claude"; clients nobody has heard of keep the name they gave.
    nonisolated static func displayName(_ client: String) -> String {
        let known = [("claude", "Claude"), ("codex", "Codex"), ("command", "Command Code"), ("gemini", "Gemini"), ("cursor", "Cursor"), ("grok", "Grok")]
        let s = client.lowercased()
        if s == "pi" || s.hasSuffix("/pi") { return "Pi" }
        return known.first { s.contains($0.0) }?.1 ?? (client.isEmpty ? "Agent" : String(client.prefix(24)))
    }

    /// The step in words: "Clicking “Next”".
    nonisolated static func doing(_ tool: String, _ args: [String: Any]) -> String {
        func name(_ key: String) -> String? {
            guard let s = args[key] as? String, !s.isEmpty, s.range(of: #"^(f\d+)?e\d+$"#, options: .regularExpression) == nil else { return nil }
            return String(s.prefix(40))
        }
        return switch tool {
        case "open", "navigate": (args["url"] as? String).map { L("Opening \(String($0.replacingOccurrences(of: #"^https?://(www\.)?"#, with: "", options: .regularExpression).prefix(40)))") } ?? L("Opening the page")
        case "sign_in": L("Signing in")
        case "memory": L("Reading its notes")
        case "note": L("Writing in your note")
        case "every": L("Setting up a routine")
        case "routines": L("Looking at your routines")
        case "remember": L("Noting something")
        case "handoff": L("Waiting for you")
        case "back": L("Going back")
        case "click": name("ref").map { L("Clicking “\($0)”") } ?? L("Clicking")
        case "hover": name("ref").map { L("Pointing at “\($0)”") } ?? L("Pointing at a control")
        case "type": name("ref").map { L("Typing into “\($0)”") } ?? L("Typing")
        case "drag": name("from").map { L("Dragging “\($0)”") } ?? L("Dragging")
        case "scroll": L("Scrolling")
        case "download", "save": L("Saving a file")
        case "upload": L("Giving the page a file")
        case "arrange": L("Rearranging your tabs")
        case "tabs": L("Looking at the open tabs")
        case "show": L("Showing the tab")
        case "close": L("Closing the tab")
        case "press": (args["key"] as? String).map { L("Pressing \($0)") } ?? L("Pressing a key")
        case "fill": L("Filling in the form")
        case "wait": name("text").map { L("Waiting for “\($0)”") } ?? L("Waiting for the page")
        case "screenshot": L("Looking at the page")
        case "eval", "run": L("Running a script")
        case "dialog": L("Answering the page")
        default: L("Reading the page")
        }
    }

    /// Runs one step on a tab while the sidebar says what it is.
    static func showing<T>(_ step: String, on tab: Tab?, _ work: () async throws -> T) async rethrows -> T {
        guard let tab, tab.agent, let browser else { return try await work() }
        if tab.agentName.isEmpty { tab.agentName = caller }
        tab.agentDoing = step
        browser.agentStepped(tab, at: nil)
        defer {
            if tab.agentDoing == step { tab.agentDoing = nil }
            browser.agentStepped(tab, at: tab.url) // where the step ended up, after any redirect
        }
        return try await work()
    }
}

extension Browser {
    /// An agent used this tab: remember its page and light up the sidebar's pill for a while.
    func agentStepped(_ tab: Tab, at url: URL?) {
        tab.agentAt = .now
        if let url, url.scheme?.hasPrefix("http") == true, !tab.isPrivate {
            agentVisits.removeAll { $0.url == url }
            agentVisits.insert(AgentVisit(url: url, title: tab.title, agent: tab.agentName, date: .now), at: 0)
        }
        if !agentsWorking { agentsWorking = true }
        agentsRest?.cancel()
        agentsRest = Task { // models think between steps, so it isn't over at once
            try? await Task.sleep(for: .seconds(20))
            if !Task.isCancelled { agentsWorking = agentTabs.contains { $0.agentDoing != nil } }
        }
    }

    /// Pages agents had open and no longer do, newest first.
    var agentEarlier: [AgentVisit] {
        let now = Set(agentTabs.compactMap(\.url))
        return agentVisits.filter { !now.contains($0.url) && $0.date.timeIntervalSinceNow > -AgentVisit.keep }
    }

    /// Every minute: forget visits older than two hours and close tabs their agent left (Settings → Tabs, an hour ago)
    /// (they stay in Earlier, one click away).
    func tidyAgents(now: Date = .now) {
        if agentVisits.contains(where: { now.timeIntervalSince($0.date) > AgentVisit.keep }) {
            agentVisits.removeAll { now.timeIntervalSince($0.date) > AgentVisit.keep }
        }
        unclaimed = unclaimed.filter { id, _ in tabs.contains { $0.id == id } }
        guard let after = Prefs.agentTabsClose else { return }
        for t in agentTabs where !isShown(t) && t.agentDoing == nil && !t.isPlaying && now.timeIntervalSince(t.agentAt) > after { close(t, remove: true) }
    }
}

/// The browser's sign for an agent: a square with a face. While one works it looks around and blinks; `asleep`, its eyes are closed.
/// Below nine points it is a plain square of International Klein Blue.
struct AgentMark: View {
    var working = false
    var asleep = false
    var size: CGFloat = 14
    static let blue = Color(red: 0, green: 0x2F / 255, blue: 0xA7 / 255)
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Group {
            if size < 9 {
                RoundedRectangle(cornerRadius: size * 0.28).fill(Self.blue)
                    .overlay { RoundedRectangle(cornerRadius: size * 0.28).stroke(.white.opacity(scheme == .dark ? 0.5 : 0), lineWidth: 0.5) } // keeps its edge on dark and blue windows
            } else {
                AgentFace(size: size, mood: working ? .working : asleep ? .asleep : .awake, dark: scheme == .dark)
            }
        }
        .frame(width: size, height: size).accessibilityHidden(true)
    }
}

/// Core Animation runs it in the window server; SwiftUI's own would lay out the window on every frame.
struct AgentFace: NSViewRepresentable {
    enum Mood { case awake, working, asleep }
    let size: CGFloat, mood: Mood, dark: Bool

    final class Face: NSView {
        let gaze = CALayer(), eyes = [CALayer(), CALayer()]
        var mood = Mood.awake { didSet { if mood != oldValue { move() } } }

        init() {
            super.init(frame: .zero)
            wantsLayer = true
            eyes.forEach(gaze.addSublayer)
            layer?.addSublayer(gaze)
        }
        required init?(coder: NSCoder) { nil }
        override func hitTest(_ point: NSPoint) -> NSView? { nil } // a click is for the row it stands in
        override func viewDidMoveToWindow() { move() } // a layer outside a window loses its animations

        func draw(_ s: CGFloat, dark: Bool) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let blue = NSColor(AgentMark.blue).cgColor, white = CGColor(gray: 1, alpha: 1)
            layer?.backgroundColor = dark ? white : blue // on a blue window it is the window that looks through the eyes
            layer?.cornerRadius = s * 0.3
            layer?.cornerCurve = .continuous
            gaze.frame = CGRect(x: 0, y: 0, width: s, height: s)
            let w = s * 0.14, h = mood == .asleep ? s * 0.08 : s * 0.32
            for (eye, x) in zip(eyes, [0.33, 0.67]) {
                eye.bounds = CGRect(x: 0, y: 0, width: mood == .asleep ? w * 1.7 : w, height: h)
                eye.position = CGPoint(x: s * x, y: s * (mood == .asleep ? 0.44 : 0.53))
                eye.cornerRadius = min(w, h) / 2
                eye.backgroundColor = dark ? blue : white
            }
            CATransaction.commit()
        }

        private func move() {
            (eyes + [gaze]).forEach { $0.removeAllAnimations() }
            guard window != nil, mood == .working else { return } // Reduce Motion isn't asked: nothing travels, two dots stir within their own few points
            func play(_ path: String, _ steps: [(Double, Double)], on layer: CALayer) {
                let a = CAKeyframeAnimation(keyPath: path)
                (a.keyTimes, a.values) = (steps.map { NSNumber(value: $0.0) }, steps.map(\.1))
                (a.duration, a.repeatCount, a.calculationMode) = (5, .infinity, .linear)
                a.preferredFrameRateRange = CAFrameRateRange(minimum: 8, maximum: 30, preferred: 24)
                layer.add(a, forKey: path)
            }
            let s = gaze.bounds.width
            // Left along a line, back, down to the right, up: reading a page.
            play("transform.translation.x", [(0, 0), (0.08, -0.14 * s), (0.28, -0.14 * s), (0.36, 0.14 * s), (0.56, 0.14 * s), (0.62, 0), (0.78, 0), (0.84, 0.08 * s), (0.94, 0.08 * s), (1, 0)], on: gaze)
            play("transform.translation.y", [(0, 0), (0.08, 0.05 * s), (0.36, 0.05 * s), (0.56, 0.05 * s), (0.62, -0.1 * s), (0.78, -0.1 * s), (0.84, 0.08 * s), (0.94, 0.08 * s), (1, 0)], on: gaze)
            for eye in eyes { play("transform.scale.y", [(0, 1), (0.3, 1), (0.32, 0.12), (0.34, 1), (0.68, 1), (0.7, 0.12), (0.72, 1), (0.74, 0.12), (0.76, 1), (1, 1)], on: eye) }
        }
    }

    func makeNSView(context: Context) -> Face { Face() }
    func updateNSView(_ v: Face, context: Context) { v.draw(size, dark: dark); v.mood = mood; v.draw(size, dark: dark) }
}

/// The pill at the bottom of the sidebar. Resting the pointer on it opens the list; a click keeps the list open.
struct AgentPill: View {
    /// In the row over the page: the list opens downwards.
    var top = false
    @Environment(Browser.self) private var browser
    @State private var open = false
    @State private var pinned = false
    @State private var overPill = false
    @State private var overList = false
    @State private var pending: Task<Void, Never>?

    private func update() {
        pending?.cancel()
        let want = overPill || overList || pinned
        guard want != open else { return }
        pending = Task {
            try? await Task.sleep(for: .milliseconds(want ? 250 : 350))
            if !Task.isCancelled { open = want }
        }
    }

    private func close() { pending?.cancel(); (open, pinned, overList) = (false, false, false) }

    var body: some View {
        let tasks = browser.listedTasks, busy = tasks.contains(where: \.running)
        let tabs = browser.agentTabs, asking = browser.handoffs.first, earlier = browser.agentEarlier
        if !browser.hidesPrivate, !tabs.isEmpty || !earlier.isEmpty || asking != nil || !tasks.isEmpty {
            let live = !tabs.isEmpty || busy || asking != nil
            let names = (tabs.isEmpty ? earlier.map(\.agent) : tabs.map(\.agentName)).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
            Button {
                if pinned { close() } else { pending?.cancel(); (open, pinned) = (true, true) }
            } label: {
                HStack(spacing: 8) {
                    AgentMark(working: browser.agentsWorking || busy, asleep: !live).frame(width: 16)
                    Text(asking.map { L("\($0.agent) needs you") } ?? (tabs.isEmpty ? tasks.first(where: \.running) ?? tasks.first(where: \.unseen) : nil)?.title ?? (names.isEmpty ? "Tasks" : names.joined(separator: ", "))).lineLimit(1)
                    Spacer(minLength: 0)
                    if tasks.contains(where: \.unseen) { Circle().fill(AgentMark.blue).frame(width: 6, height: 6).accessibilityLabel("A task is done") }
                    if !tabs.isEmpty { Text("\(tabs.count)").foregroundStyle(.secondary).monospacedDigit() }
                }
                .foregroundStyle(live ? .primary : .secondary)
                .padding(.horizontal, 8).frame(height: 28)
                .sidebarChip(active: open || tabs.contains { browser.isActive($0) }, idle: 0.35)
                .background(.ultraThinMaterial, in: .rect(cornerRadius: 8)) // its words stand over the sidebar's picture
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Agents at work")
            .onHover { overPill = $0; update() }
            .overlay(alignment: top ? .topTrailing : .bottom) {
                if open {
                    AgentList(tasks: tasks, tabs: tabs, earlier: earlier, pin: { pinned = true }, close: close)
                        .onHover { overList = $0; update() }
                        .frame(width: top ? 280 : nil)
                        .padding(top ? .top : .bottom, 34)
                }
            }
            .zIndex(1)
        }
    }
}

struct AgentList: View {
    @Environment(Browser.self) private var browser
    let tasks: [ChatSession]
    let tabs: [Tab]
    let earlier: [AgentVisit]
    let pin: () -> Void
    let close: () -> Void
    @State private var query = ""
    @FocusState private var searching: Bool

    var body: some View {
        func fits(_ title: String, _ url: URL?) -> Bool {
            query.isEmpty || title.localizedCaseInsensitiveContains(query) || url?.absoluteString.localizedCaseInsensitiveContains(query) == true
        }
        let now = tabs.filter { fits($0.displayTitle, $0.url) }, before = earlier.filter { fits($0.title, $0.url) }
        let jobs = tasks.filter { fits($0.title, nil) }
        let rows = CGFloat(jobs.count) * 40 + (jobs.isEmpty ? 0 : 24) + CGFloat(now.count) * 40 + CGFloat(before.count) * 28 + (now.isEmpty ? 0 : 24) + (before.isEmpty ? 0 : 24)
        return VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if !jobs.isEmpty {
                        header("Tasks") { jobs.forEach { if !$0.running { browser.removeTask($0) } } }
                        ForEach(jobs, id: \.key) { TaskRow(task: $0, close: close) }
                    }
                    if !now.isEmpty {
                        header("At Work") { now.forEach { browser.close($0, remove: true) } }
                        ForEach(now) { NowRow(tab: $0, close: close) }
                    }
                    if !before.isEmpty {
                        header("Earlier") { browser.agentVisits.removeAll { v in before.contains { $0.id == v.id } } }
                        ForEach(before) { v in EarlierRow(visit: v, close: close) }
                    }
                    if jobs.isEmpty, now.isEmpty, before.isEmpty { Text("Nothing found").foregroundStyle(.secondary).padding(8) }
                }
            }
            .scrollIndicators(.never)
            .frame(height: min(max(rows, 32), 380))
            Divider().padding(.vertical, 4)
            TextField("Search tasks and tabs…", text: $query).textFieldStyle(.plain)
                .focused($searching)
                .onChange(of: searching) { if searching { pin() } }
                .onExitCommand(perform: close)
                .padding(.horizontal, 8).frame(height: 26)
                .overlay(alignment: .trailing) {
                    if query.isEmpty { Button("Journal") { browser.openJournal(); close() }.buttonStyle(.plain).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).padding(.trailing, 8) }
                }
        }
        .font(.system(size: 13))
        .padding(6)
        .panel(.rect(cornerRadius: 14))
        .shadow(color: .black.opacity(0.12), radius: 10, y: 3)
    }

    private func header(_ title: String, clear: @escaping () -> Void) -> some View {
        HStack {
            Text(named(title))
            Spacer()
            Button(title == "At Work" ? L("Close all") : L("Clear"), action: clear).buttonStyle(.plain)
        }
        .font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
        .padding(.horizontal, 8).frame(height: 24)
    }
}

private struct NowRow: View {
    @Environment(Browser.self) private var browser
    let tab: Tab
    let close: () -> Void
    @State private var hover = false

    private func open() {
        if let h = browser.handoffs.first(where: { $0.tab === tab }) { browser.take(h) } else { browser.selectedID = tab.id }
        close()
    }

    var body: some View {
        let asked = browser.handoffs.first { $0.tab === tab }
        HStack(spacing: 8) {
            Favicon(tab: tab)
            VStack(alignment: .leading, spacing: 1) {
                Text(tab.displayTitle).lineLimit(1)
                Text(asked.map { "Needs you: \($0.reason)" } ?? "\(tab.agentName) · \(tab.agentDoing ?? (browser.agentsWorking && tab.agentAt.timeIntervalSinceNow > -20 ? "Thinking" : "Waiting"))")
                    .font(.system(size: 11)).foregroundStyle(asked == nil ? .secondary : .primary).lineLimit(1)
            }
            Spacer(minLength: 0)
            if hover {
                Button { browser.close(tab, remove: true) } label: { Icon("x", size: 12) }
                    .buttonStyle(.plain).foregroundStyle(.secondary).tip(L("Close tab"))
            }
        }
        .padding(.horizontal, 8).frame(height: 40)
        .background(.primary.opacity(browser.isActive(tab) ? 0.1 : hover ? 0.06 : 0), in: .rect(cornerRadius: 8))
        .contentShape(.rect)
        .onHover { hover = $0 }
        .onTapGesture(perform: open)
        .contextMenu { TabMenu(tab: tab) }
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
        .accessibilityAction { open() }
    }
}

private struct EarlierRow: View {
    @Environment(Browser.self) private var browser
    let visit: AgentVisit
    let close: () -> Void
    @State private var hover = false

    private func open() { browser.add(Tab(url: visit.url, title: visit.title), select: true); close() }

    var body: some View {
        HStack(spacing: 8) {
            Favicon(url: visit.url.host().flatMap { URL(string: "https://\($0)/favicon.ico") })
            Text(visit.title.isEmpty ? visit.url.host() ?? visit.url.absoluteString : visit.title).lineLimit(1)
            Spacer(minLength: 0)
            Text(Self.ago(visit.date)).font(.system(size: 11)).foregroundStyle(.tertiary).monospacedDigit()
        }
        .padding(.horizontal, 8).frame(height: 28)
        .background(.primary.opacity(hover ? 0.06 : 0), in: .rect(cornerRadius: 8))
        .contentShape(.rect)
        .onHover { hover = $0 }
        .onTapGesture(perform: open)
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton).accessibilityAction { open() }
    }

    static func ago(_ d: Date, now: Date = .now) -> String {
        let m = Int(now.timeIntervalSince(d) / 60)
        return m < 1 ? "now" : m < 60 ? "\(m)m" : "\(m / 60)h"
    }
}
