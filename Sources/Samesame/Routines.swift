import SwiftUI

// What the user set up for the agent once: tasks at set times, prompts by name, and what it should know about them.

struct Routine: Codable, Identifiable, Equatable {
    var id = UUID()
    var prompt = ""
    var hour = 9, minute = 0
    /// Calendar's weekdays, Sunday = 1; none = every day.
    var days: Set<Int> = []
    var on = true
    /// When it last ran; at first, when it was made, so it waits for its time.
    var last = Date.now
    /// Every so many hours instead of at a time.
    var every: Int?
    /// It looks for something to happen: silent until then, and done once it has.
    var watch: Bool?
    /// How it last ended, and the conversation to open.
    var result: String?
    var chat: UUID?
    /// Steps Blue takes by itself, in place of a prompt (Repeat.swift), and what the user calls them. The prompt stays empty then:
    /// an earlier version, which doesn't know of steps, has nothing to run and leaves the record be.
    var name: String?
    var steps: [Call]?

    var title: String { name ?? prompt }
    var isEmpty: Bool { prompt.isEmpty && steps == nil }

    /// Its latest time that has come. One missed while the Mac slept or Blue was closed is done once, however many there were.
    func isDue(now: Date = .now, _ calendar: Calendar = .current) -> Bool {
        guard on, !isEmpty else { return false }
        if let every { return now.timeIntervalSince(last) >= Double(every) * 3600 - 30 && (days.isEmpty || days.contains(calendar.component(.weekday, from: now))) }
        var from = now.addingTimeInterval(1)
        for _ in 0..<7 { // back to a day it runs on
            guard let time = calendar.nextDate(after: from, matching: DateComponents(hour: hour, minute: minute, second: 0), matchingPolicy: .nextTime, direction: .backward), last < time else { return false }
            if days.isEmpty || days.contains(calendar.component(.weekday, from: time)) { return true }
            from = time
        }
        return false
    }

    /// "weekdays 9:00", "daily 8", "mon,thu 8:15", "hourly", "every 2h".
    static func when(_ text: String) -> Routine? {
        var r = Routine()
        let s = text.lowercased().trimmingCharacters(in: .whitespaces)
        if s == "hourly" || s == "every hour" { r.every = 1; return r }
        if let m = s.wholeMatch(of: /every (\d{1,2}) ?h(ours?)?/), let n = Int(m.1), (1...24).contains(n) { r.every = n; return r }
        let names = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]
        guard let m = s.wholeMatch(of: /(?:([a-z, ]+?) )?(?:at )?(\d{1,2})(?::(\d{2}))? ?(am|pm)?/), var h = Int(m.2), let min = Int(m.3 ?? "0"), min < 60 else { return nil }
        if let half = m.4 { guard (1...12).contains(h) else { return nil }; h = h % 12 + (half == "pm" ? 12 : 0) }
        guard h < 24 else { return nil }
        (r.hour, r.minute) = (h, min)
        switch m.1.map(String.init) {
        case nil, "daily", "every day": break
        case "weekdays": r.days = [2, 3, 4, 5, 6]
        case "weekends": r.days = [1, 7]
        case let list?:
            for d in list.split(whereSeparator: { $0 == "," || $0 == " " }) {
                guard d.count >= 3, let i = names.firstIndex(of: String(d.prefix(3))) else { return nil }
                r.days.insert(i + 1)
            }
        }
        return r
    }
}

/// A prompt by name: "/standup" in the chat, with anything after it added.
struct Skill: Codable, Identifiable, Equatable {
    var id = UUID()
    var name = "", prompt = ""
}

@MainActor
enum Routines {
    static let aboutKey = "aboutYou"

    static var all: [Routine] { get { Kept.value("routines") ?? [] } set { Kept.set(newValue.isEmpty ? nil : newValue, "routines") } }
    static var skills: [Skill] { get { Kept.value("skills") ?? [] } set { Kept.set(newValue.isEmpty ? nil : newValue, "skills") } }

    /// From the minute timer. Each run is a task in the sidebar's list, under the same permissions as any other.
    static func runDue(_ browser: Browser, now: Date = .now) {
        guard AI.level == .on else { return }
        for r in all where r.isDue(now: now) { run(r, browser) }
    }

    static let quiet = "Nothing yet"

    static func run(_ r: Routine, _ browser: Browser) {
        let chat = browser.adopt(ChatSession(.task))
        // Marked first: a routine that fails doesn't start again every minute.
        change(r.id) { $0.last = .now; $0.chat = chat.id }
        browser.addTask(chat)
        let saves = chat.onEnd
        chat.onEnd = { [weak browser, weak chat] in
            guard let browser, let chat else { return }
            let failed = chat.items.last?.role == .error
            let said = chat.items.last { $0.role == .assistant || $0.role == .error }.map { ChatText.firstLine($0.text) } ?? L("Stopped")
            change(r.id) { $0.result = said }
            guard r.watch == true, !failed else { return saves?() ?? () }
            if said.localizedCaseInsensitiveContains(quiet) { browser.removeTask(chat); return } // looked and found nothing: nobody needs to know
            change(r.id) { $0.on = false }
            saves?()
            browser.callUser(L("Found: \(said)"))
        }
        if let steps = r.steps { return chat.does(r.title) { try await Repeat.run(steps, in: $0) } }
        chat.send(r.prompt + (r.watch == true ? "\n\nYou are watching for this. If it hasn't happened, answer exactly “\(quiet)” and nothing else. If it has, say what and where in the first sentence." : ""), tab: nil)
    }

    private static func change(_ id: Routine.ID, _ how: (inout Routine) -> Void) {
        all = all.map { var x = $0; if x.id == id { how(&x) }; return x }
    }

    /// From an agent or `blue every`: a yes from the user first, whoever asks.
    static func add(_ when: String, _ task: String, watch: Bool) async throws -> String {
        guard var r = Routine.when(when) else { throw AgentError("when: “weekdays 9:00”, “daily 8”, “mon,thu 8:15”, “hourly” or “every 2h”") }
        r.prompt = task.trimmingCharacters(in: .whitespacesAndNewlines)
        r.watch = watch ? true : nil
        guard !r.prompt.isEmpty, r.prompt.count <= 2000 else { throw AgentError("missing 'task', up to 2000 characters") }
        guard let browser = Agent.browser, await browser.askAgent(L("have Blue's agent do this by itself: \(RoutinesSettings.when(r).lowercased())"), host: L("your routines"), always: false, detail: r.prompt, kind: "routine") else { throw AgentError("The user doesn't want that routine.") }
        all.append(r)
        return "\(watch ? "Watching" : "Set"): \(RoutinesSettings.when(r))"
    }

    /// From an agent or `blue routines`: the list, one of them in full, or a change to it. Only pausing goes without a yes.
    static func manage(_ id: String, _ what: String, when: String, task: String) async throws -> String {
        func key(_ r: Routine) -> String { String(r.id.uuidString.prefix(6)).lowercased() }
        func line(_ r: Routine, _ words: String) -> String { "\(key(r)) \(r.on ? "on" : "paused") — \(RoutinesSettings.when(r))\(r.watch == true ? ", until it happens" : "") — \(words)" }
        let task = task.trimmingCharacters(in: .whitespacesAndNewlines), mine = all.filter { !$0.isEmpty }
        // They speak of the user's own matters: from here on the conversation knows something of them.
        if !mine.isEmpty { Agent.carried[Agent.session, default: .init()].from.insert(L("your routines")) }
        guard !id.isEmpty else {
            guard what.isEmpty, when.isEmpty, task.isEmpty else { throw AgentError("missing 'id': call routines without anything for the list. A new one is made with every") }
            return mine.isEmpty ? "no routines" : mine.map { line($0, ChatText.firstLine($0.title)) }.joined(separator: "\n")
        }
        guard let r = mine.first(where: { key($0) == id.lowercased() }) else { throw AgentError("no routine \(id)") }
        guard ["", "pause", "resume", "delete"].contains(what) else { throw AgentError("do: pause, resume or delete; when and task change it") }
        guard what.isEmpty || when.isEmpty && task.isEmpty else { throw AgentError("\(what) goes alone, without when and task") }
        if what == "pause" { change(r.id) { $0.on = false }; return "paused" }
        if what.isEmpty, when.isEmpty, task.isEmpty { return line(r, r.title) }

        let time = when.isEmpty ? nil : Routine.when(when)
        guard when.isEmpty || time != nil else { throw AgentError("when: “weekdays 9:00”, “daily 8”, “mon,thu 8:15”, “hourly” or “every 2h”") }
        guard task.isEmpty || r.steps == nil else { throw AgentError("this one repeats steps, without the agent: only its time can be changed") }
        guard task.count <= 2000 else { throw AgentError("task: up to 2000 characters") }
        let title = String(ChatText.firstLine(r.title).prefix(60)), hours = time.map { RoutinesSettings.when($0).lowercased() }
        let asks = switch what {
        case "delete": L("delete your routine “\(title)”")
        case "resume": L("turn your routine “\(title)” on again: \(RoutinesSettings.when(r).lowercased())")
        default: hours.map { L("change your routine “\(title)”: \($0)") } ?? L("change your routine “\(title)”")
        }
        guard let browser = Agent.browser, await browser.askAgent(asks, host: L("your routines"), always: false, detail: task.isEmpty ? nil : task, kind: what == "delete" ? "delete" : "routine") else { throw AgentError("The user doesn't want that.") }
        guard let now = all.first(where: { $0.id == r.id }), now.prompt == r.prompt else { throw AgentError("The routine changed while the user was asked. Look at it again.") }
        if what == "delete" { all.removeAll { $0.id == r.id }; return "deleted" }
        change(r.id) {
            if what == "resume" { $0.on = true }
            if let time { ($0.hour, $0.minute, $0.days, $0.every) = (time.hour, time.minute, time.days, time.every) }
            if !task.isEmpty { $0.prompt = task }
            $0.last = .now // it waits for its time, as a new one does
        }
        return all.first { $0.id == r.id }.map { line($0, $0.title) } ?? ""
    }

    /// Above the field before typing: what routines brought in the last hours.
    static func news(_ browser: Browser, now: Date = .now) -> [Suggestion] {
        all.filter { $0.result != nil && $0.chat != nil && $0.watch != true && now.timeIntervalSince($0.last) < 8 * 3600 }.sorted { $0.last > $1.last }.prefix(3).map { r in
            Suggestion(url: URL(string: "samesame://routine/\(r.id)")!, title: "\(r.title.prefix(40)): \(r.result!.prefix(80))", action: {
                browser.commandBar = nil
                if let live = browser.tasks.first(where: { $0.id == r.chat }) { browser.openTask(live) }
                else if let saved = ChatHistory.all().first(where: { $0.id == r.chat }) { browser.openChat(saved); if !browser.chatShown { browser.toggleChat(floating: false) } }
            }, section: "Now")
        }
    }

    /// What Settings shows, after a change made elsewhere: the kept ones in the order shown, and those still without a task.
    static func merged(_ shown: [Routine]) -> [Routine] {
        let kept = all
        return shown.compactMap { s in kept.first { $0.id == s.id } ?? (s.isEmpty ? s : nil) } + kept.filter { k in !shown.contains { $0.id == k.id } }
    }

    /// Worth having for somebody who goes to these sites.
    static func ideas(_ hosts: [String]) -> [Routine] {
        let known: [(String, String, String)] = [
            ("mail.google.com", "weekdays 9:00", L("Which letters since yesterday need a reply from me? Who, about what, by when.")), ("outlook.", "weekdays 9:00", L("Which letters since yesterday need a reply from me? Who, about what, by when.")),
            ("calendar.google.com", "weekdays 8:30", L("What's on my calendar today, what overlaps, and what should I prepare?")), ("github.com", "weekdays 10:00", L("Which pull requests and issues on GitHub wait for me?")),
            ("slack.com", "weekdays 17:30", L("What did I leave unanswered in Slack today?")), ("linear.app", "mon 9:30", L("What's assigned to me in Linear this week, and what is overdue?")),
            ("news.ycombinator.com", "daily 19:00", L("The five most interesting stories on Hacker News today, a sentence each, with links.")), ("x.com", "daily 20:00", L("What did the people I follow on X talk about today? Five points, with links.")),
        ]
        let have = Set(all.map(\.prompt))
        return known.filter { k in !have.contains(k.2) && hosts.contains { $0.contains(k.0) } }.compactMap { k in Routine.when(k.1).map { var r = $0; r.prompt = k.2; return r } }
    }

    static func matching(_ input: String) -> [Skill] {
        guard input.hasPrefix("/"), !input.contains(where: \.isWhitespace) else { return [] }
        return skills.filter { $0.name.lowercased().hasPrefix(input.dropFirst().lowercased()) }
    }

    /// "/name more" → the skill's prompt and "more"; anything else as it is.
    static func expanded(_ text: String) -> String {
        guard text.hasPrefix("/") else { return text }
        let parts = text.dropFirst().split(maxSplits: 1, whereSeparator: \.isWhitespace).map(String.init)
        guard let s = skills.first(where: { $0.name.lowercased() == parts.first?.lowercased() }) else { return text }
        return s.prompt + (parts.count > 1 ? "\n\n" + parts[1] : "")
    }

    /// What a conversation starts with.
    static var about: String {
        let t = (UserDefaults.standard.string(forKey: aboutKey) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? "" : "[What the user wants you to know about them:\n\(t.prefix(4000))]\n"
    }
}

struct RoutinesSettings: View {
    @Environment(Browser.self) private var browser
    @State private var routines = Routines.all
    @AppStorage("routines") private var stored: Data?
    @State private var open: Routine.ID?
    @State private var hosts: [String] = []

    var body: some View {
        Form {
            Section {
                ForEach($routines) { $r in
                    HStack {
                        Named(r.title.isEmpty ? L("New routine") : String(r.title.prefix(60)), (r.steps != nil && !r.on ? L("Without the agent, when you run it") : r.steps != nil ? L("\(Self.when(r)), without the agent") : r.watch == true ? L("\(Self.when(r)), until it happens") : Self.when(r)) + (r.result.map { " · \(r.last.formatted(.relative(presentation: .named))): \($0.prefix(90))" } ?? ""))
                        Spacer()
                        if open == r.id { Button("Done") { open = nil } }
                        Menu {
                            Button("Run Now") { Routines.run(r, browser); routines = Routines.all }.disabled(r.isEmpty || r.steps == nil && AI.level == .off)
                            Button("Edit") { open = r.id }
                            Button("Delete") { routines.removeAll { $0.id == r.id } }
                        } label: { Image(nsImage: Icon.sized("dots-three", 16)) }
                            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().accessibilityLabel("Routine menu")
                        Toggle("On", isOn: Binding(get: { r.on }, set: { r.on = $0; r.last = .now })).labelsHidden().toggleStyle(.switch).controlSize(.mini)
                    }
                    if open == r.id {
                        if let steps = r.steps {
                            TextField("Name", text: Binding(get: { r.name ?? "" }, set: { r.name = $0 }))
                            StepList(calls: steps)
                        } else {
                            TextField("Task", text: $r.prompt, prompt: Text("Read my open news tabs and tell me what matters").foregroundStyle(.tertiary), axis: .vertical).lineLimit(2...8)
                        }
                        Picker("Repeat", selection: Binding(get: { r.every ?? 0 }, set: { r.every = $0 == 0 ? nil : $0; r.last = .now })) {
                            Text("At a Time").tag(0)
                            Text("Every Hour").tag(1)
                            ForEach([2, 3, 4, 6, 12], id: \.self) { Text("Every \($0) Hours").tag($0) }
                        }
                        if r.steps == nil { Toggle(isOn: Binding(get: { r.watch == true }, set: { r.watch = $0 ? true : nil })) { Named(L("Watch for it"), L("“A reply from Ana”, “tickets are on sale”: silent until it happens, then tells you and stops.")) } }
                        if r.every == nil { DatePicker("Time", selection: Binding(
                            get: { Calendar.current.date(bySettingHour: r.hour, minute: r.minute, second: 0, of: .now) ?? .now },
                            set: { let c = Calendar.current.dateComponents([.hour, .minute], from: $0); (r.hour, r.minute, r.last) = (c.hour ?? 9, c.minute ?? 0, .now) }), displayedComponents: .hourAndMinute) }
                        LabeledContent("Days") {
                            HStack(spacing: 4) {
                                ForEach(Self.week, id: \.self) { d in
                                    let chosen = r.days.isEmpty || r.days.contains(d)
                                    Button(Calendar.current.veryShortStandaloneWeekdaySymbols[d - 1]) {
                                        var days = r.days.isEmpty ? Set(1...7) : r.days
                                        if days.contains(d) { if days.count > 1 { days.remove(d) } } else { days.insert(d) }
                                        r.days = days.count == 7 ? [] : days
                                    }
                                    .buttonStyle(.plain).frame(width: 24, height: 24)
                                    .background(chosen ? AnyShapeStyle(AgentMark.blue) : AnyShapeStyle(.primary.opacity(0.08)), in: .circle)
                                    .foregroundStyle(chosen ? .white : .secondary)
                                    .accessibilityLabel(Calendar.current.standaloneWeekdaySymbols[d - 1]).accessibilityAddTraits(chosen ? .isSelected : [])
                                }
                            }
                        }
                    }
                }
                Button("New Routine") {
                    let r = Routine()
                    routines.append(r)
                    open = r.id
                }
            } header: { Text("For the Agent") } footer: {
                Text("The agent does these at their time while Blue is open, on its own billing, and they appear in the sidebar's list of tasks. It asks you the same things as always; with nobody to answer, it's a no. One missed while Blue was closed is done once. What an agent did once can be saved here from its journal, to be repeated without it.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            WatchedPages()
            let ideas = Routines.ideas(hosts).filter { i in !routines.contains { $0.prompt == i.prompt } }
            if !ideas.isEmpty {
                Section {
                    ForEach(ideas) { i in
                        HStack {
                            Named(i.prompt, Self.when(i))
                            Spacer()
                            Button("Add") { var r = i; r.last = .now; routines.append(r) }
                        }
                    }
                } header: { Text("Ideas") } footer: { Text("From the sites you go to most; that is worked out here and goes nowhere.").font(.caption).foregroundStyle(.secondary) }
            }
        }
        .formStyle(.grouped)
        .onAppear { hosts = browser.frequentHosts }
        .onChange(of: stored) { routines = Routines.merged(routines) } // changed elsewhere while this is open
        .onChange(of: routines) {
            let ran = Dictionary(uniqueKeysWithValues: Routines.all.map { ($0.id, $0) }) // the timer may have run one meanwhile
            Routines.all = routines.filter { !$0.isEmpty }.map { mine in
                guard let r = ran[mine.id], r.last > mine.last || r.last == mine.last && r.result != mine.result else { return mine }
                var x = mine
                (x.last, x.result, x.chat) = (r.last, r.result, r.chat)
                if x.watch == true, !r.on { x.on = false }
                return x
            }
        }
    }

    private static var week: [Int] { (0..<7).map { (Calendar.current.firstWeekday - 1 + $0) % 7 + 1 } }

    static func when(_ r: Routine) -> String {
        if let every = r.every { return every == 1 ? L("Every hour") : L("Every \(every) hours") }
        let time = (Calendar.current.date(bySettingHour: r.hour, minute: r.minute, second: 0, of: .now) ?? .now).formatted(date: .omitted, time: .shortened)
        let days = r.days.isEmpty ? L("Every day") : r.days == [2, 3, 4, 5, 6] ? L("Weekdays") : week.filter(r.days.contains).map { Calendar.current.shortStandaloneWeekdaySymbols[$0 - 1] }.joined(separator: ", ")
        return L("\(days) at \(time)")
    }
}
