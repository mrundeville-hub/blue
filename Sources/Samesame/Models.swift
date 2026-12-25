import SwiftUI

// How much AI there is, and which agent, model and effort answer for what.

enum AI {
    /// Off: none at all, agents from outside included. When asked: nothing starts by itself.
    enum Level: String { case on, asked, off }
    static let levelKey = "aiLevel"
    static let lineKey = "askInLine" // ⌘J opens a line under the page first
    static var level: Level { UserDefaults.standard.string(forKey: levelKey).flatMap(Level.init) ?? .on }
    static let offText = L("AI is off. Turn it on in Settings → AI.")
}

/// What an agent is asked for. Each can have its own; one without uses the chat's.
enum Purpose: String, CaseIterable, Identifiable {
    case chat, task, command, tidy
    var id: Self { self }
    var name: String { switch self { case .chat: L("Chat"); case .task: L("Tasks and Routines"); case .command: L("Text Commands"); case .tidy: L("Tidying") } }
    var detail: String {
        switch self {
        case .chat: L("The panel, and the line under the page.")
        case .task: L("From blue “…”, other agents and Routines.")
        case .command: L("What you do with selected text. A command can have its own.")
        case .tidy: L("Names for folders and files. A small, quick model is enough.")
        }
    }
}

struct AgentChoice: Codable, Hashable {
    var backend = "acp" // "acp" (Command Code, Cursor, Grok, Pi) | "claude-api"
    /// How the ACP agent is started.
    var command = commandCode
    /// "" = the agent's own.
    var model = "", effort = ""

    static let commandCode = "commandcode acp"
    /// The agents Blue starts itself: their makers offer them to other programs. Claude Code isn't one: see ChatSession.
    static func mayRun(_ command: String) -> Bool { ["commandcode", Cursor.program, Grok.program, "pi"].contains(Sandbox.program(command)) }
    /// What was saved before that rule becomes Command Code.
    var allowed: AgentChoice { backend == "claude-api" || Self.mayRun(command) ? self : AgentChoice() }

    /// Two choices one running agent can serve.
    func sameAgent(_ o: AgentChoice) -> Bool { backend == o.backend && (backend != "acp" || command == o.command) }

    var agentName: String { backend == "acp" ? Agent.displayName(command) : "Claude API" }
    var listKey: String { backend == "acp" ? command : backend }

    @MainActor var models: [ACPAgent.Model] {
        backend == "acp" ? ACPAgent.models(command) : ClaudeAPI.models
    }
    /// The model that answers, by its id.
    @MainActor var usedModel: String { !model.isEmpty ? model : backend == "acp" ? ACPAgent.standardModel(command) ?? "" : ClaudeAPI.model }
    @MainActor var modelName: String {
        models.first { $0.id == usedModel }?.shown ?? agentName
    }

    static let efforts = ["low", "medium", "high", "xhigh", "max"]

    // The chat's own keep the keys they always had.
    private static let apiModelKey = "claudeAPIModel", effortKey = "agentEffort"
    @MainActor static var chat: AgentChoice {
        get {
            let d = UserDefaults.standard, backend = ChatSession.backend, command = backend == "acp" ? ChatSession.acpCommand : commandCode
            let model = backend == "acp" ? ACPAgent.model(command) : d.string(forKey: apiModelKey)
            return AgentChoice(backend: backend, command: command, model: model ?? "", effort: d.string(forKey: effortKey) ?? "")
        }
        set {
            let d = UserDefaults.standard
            d.set(newValue.backend, forKey: ChatSession.backendKey)
            d.set(newValue.effort, forKey: effortKey)
            guard newValue.backend == "acp" else { return d.set(newValue.model, forKey: apiModelKey) }
            d.set(newValue.command, forKey: ChatSession.acpCommandKey)
            if !newValue.model.isEmpty { ACPAgent.choose(newValue.model, for: newValue.command) }
        }
    }

    /// nil: like the chat's.
    @MainActor static func own(_ p: Purpose) -> AgentChoice? {
        p == .chat ? nil : UserDefaults.standard.data(forKey: "agentFor." + p.rawValue).flatMap { try? JSONDecoder().decode(AgentChoice.self, from: $0).allowed }
    }
    @MainActor static func set(_ c: AgentChoice?, for p: Purpose) {
        if p == .chat { if let c { chat = c } } else { UserDefaults.standard.set(c.flatMap { try? JSONEncoder().encode($0) }, forKey: "agentFor." + p.rawValue) }
    }
    @MainActor static func of(_ p: Purpose) -> AgentChoice { own(p) ?? chat }
}

extension ACPAgent.Model {
    var shown: String { name.replacingOccurrences(of: " (latest)", with: "") }
}

/// The agents on this Mac and the models they offer; the views follow `version`.
@Observable @MainActor
final class AgentModels {
    static let shared = AgentModels()
    var version = 0
    private(set) var asking: Set<String> = []

    struct Known: Identifiable {
        let name: String, choice: AgentChoice, program: String, about: String
        /// The key it needs, how one begins, and where to get it.
        var key: APIKey?, sample = "", keyPage: URL?
        /// The user can sign in instead.
        var account: AgentAccount?
        var id: String { name }
    }
    static let known = [
        Known(name: "Command Code", choice: AgentChoice(), program: "commandcode", about: L("Its own plan, many models")),
        Known(name: "Cursor", choice: AgentChoice(command: Cursor.program + " acp"), program: Cursor.program, about: L("Your Cursor plan"), key: Cursor.key, keyPage: Cursor.keyPage, account: Cursor.account),
        Known(name: "Grok", choice: AgentChoice(command: Grok.program + " agent stdio"), program: Grok.program, about: L("Your Grok plan"), account: Grok.account),
        Known(name: "Pi", choice: AgentChoice(command: "pi"), program: "pi", about: L("Any provider you set up in Pi")),
        Known(name: "Claude API", choice: AgentChoice(backend: "claude-api"), program: "", about: L("Billed to your own key"), key: ClaudeAPI.secret, sample: "sk-ant-…"),
    ]
    /// Where they are installed; a shell without the user's .zshrc may not know (Sandbox.arguments).
    static let places = ["\(NSHomeDirectory())/.local/bin/", "/opt/homebrew/bin/", "/usr/local/bin/", "\(NSHomeDirectory())/.bun/bin/", "\(NSHomeDirectory())/.npm-global/bin/", "\(NSHomeDirectory())/.grok/bin/"]
    static func installed(_ k: Known) -> Bool { k.program.isEmpty || places.contains { FileManager.default.isExecutableFile(atPath: $0 + k.program) } }
    static func has(_ k: Known) -> Bool { installed(k) && (k.key == nil && k.account == nil || k.account?.signedIn == true || k.key?.value != nil) }

    /// The ones to choose from: found here, and whatever is chosen already.
    static func offered(_ now: AgentChoice) -> [AgentChoice] {
        let found = known.filter(has).map(\.choice)
        let typed = [AgentChoice.chat, now].filter { c in !found.contains { $0.sameAgent(c) } }
        return found + typed.reduce(into: []) { list, c in if !list.contains(where: { $0.sameAgent(c) }) { list.append(c) } }
    }

    /// Asks an agent once for its models, and remembers them.
    func load(_ c: AgentChoice, again: Bool = false) {
        guard c.backend == "acp", !c.command.isEmpty, again || ACPAgent.models(c.command).isEmpty, asking.insert(c.command).inserted else { return }
        Task {
            let chat = ChatSession(), agent = ACPAgent.of(c.command, chat: chat)
            // It must not hang in "asking" when an agent waits for a sign-in.
            let limit = Task { try? await Task.sleep(for: .seconds(30)); agent.close() }
            try? await agent.start()
            limit.cancel()
            agent.close()
            asking.remove(c.command)
            version += 1
        }
    }

    // Models taken out of the lists.
    private static let hiddenKey = "modelsHidden"
    static func hidden(_ c: AgentChoice) -> Set<String> { Set((UserDefaults.standard.dictionary(forKey: hiddenKey)?[c.listKey] as? [String]) ?? []) }
    static func hide(_ ids: Set<String>, for c: AgentChoice) {
        UserDefaults.standard.set((UserDefaults.standard.dictionary(forKey: hiddenKey) ?? [:]).merging([c.listKey: ids.sorted()]) { $1 }, forKey: hiddenKey)
        shared.version += 1
    }
    /// The chosen one leads and is always there; the rest keep the agent's own order.
    static func listed(_ c: AgentChoice) -> [ACPAgent.Model] {
        let now = c.usedModel, off = hidden(c), all = c.models
        return all.filter { $0.id == now } + all.filter { $0.id != now && !off.contains($0.id) }
    }
}

// MARK: Settings → AI

struct AISettings: View {
    @Environment(Browser.self) private var browser
    @AppStorage(AI.levelKey) private var level = AI.Level.on
    @AppStorage(AI.lineKey) private var line = false

    private var levelText: String {
        switch level {
        case .on: L("Agents answer when you ask, routines run at their time, and folders and files get names.")
        case .asked: L("Only what you ask for: no routines, no names given by themselves.")
        case .off: L("No chat, no text commands, no routines, and no agents from outside.")
        }
    }

    var body: some View {
        Form {
            Section {
                Picker("AI", selection: $level) {
                    Text("On").tag(AI.Level.on)
                    Text("When Asked").tag(AI.Level.asked)
                    Text("Off").tag(AI.Level.off)
                }
                .pickerStyle(.segmented)
                .onChange(of: level) { if level == .off { browser.closeChat(); browser.askLine = false; browser.store.chats.forEach { $0.stop() }; browser.tasks.forEach { $0.stop() } } }
            } footer: {
                Text(levelText).font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Picker(selection: $line) {
                    Text("Line").tag(true)
                    Text("Chat").tag(false)
                } label: { Named("\(Shortcuts.shared[.askAgent].isEmpty ? "Ask Agent" : Shortcuts.shared[.askAgent]) opens", L("A line under the page; the same keys again open the whole chat. Or the chat at once.")) }
            }
            .disabled(level == .off)
            Section {
                ForEach(SettingsView.Section.allCases.filter { $0.group == 1 && $0 != .ai }) { s in
                    Button { browser.settingsSection = s } label: {
                        HStack(spacing: 10) {
                            DuoIcon(name: s.icon, tint: s.tint)
                            Named(s.rawValue, s.about)
                            Spacer()
                            Icon("caret-right", size: 12).foregroundStyle(.tertiary)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: Settings → Models

struct ModelsSettings: View {
    @State private var models = AgentModels.shared
    @Environment(Browser.self) private var browser
    @State private var key = ""
    @State private var addingKey: String? // the agent it is for

    var body: some View {
        let _ = models.version
        Form {
            Section {
                ForEach(AgentModels.known) { k in
                    HStack {
                        Named(k.name, k.about)
                        Spacer()
                        if !AgentModels.installed(k) { Text("Not on this Mac").foregroundStyle(.tertiary) }
                        else if let a = k.account, a.signedIn {
                            Text("Signed In").foregroundStyle(.secondary)
                            Button("Sign Out") { leave(k); a.signOut(); models.version += 1 }
                        }
                        else if let a = k.account, a.signingIn {
                            Text(a.code.isEmpty ? L("Waiting for you on the site…") : L("The site shows \(a.code)?")).foregroundStyle(.secondary)
                            Button("Cancel") { a.cancel() }
                        }
                        else if let a = k.account, k.key?.value == nil {
                            Button("Sign In") { signIn(a, k) }
                            if k.key != nil { Button(addingKey == k.id ? "Cancel" : "Use a Key") { (key, addingKey) = ("", addingKey == k.id ? nil : k.id) } }
                        }
                        else if let secret = k.key {
                            if secret.value != nil {
                                Text("Key in the Keychain").foregroundStyle(.secondary)
                                Button("Remove") { leave(k); secret.set(nil); models.version += 1 }
                            } else { Button(addingKey == k.id ? "Cancel" : "Add Key") { (key, addingKey) = ("", addingKey == k.id ? nil : k.id) } }
                        } else { Text("Found").foregroundStyle(.secondary) }
                    }
                    if let secret = k.key, addingKey == k.id {
                        HStack {
                            SecureField("Key", text: $key, prompt: Text(verbatim: k.sample).foregroundStyle(.tertiary)).labelsHidden()
                            if let page = k.keyPage { Button("Get a Key") { browser.add(Tab(url: page), select: true) } }
                            Button("Save") { secret.set(key.trimmingCharacters(in: .whitespaces)); (key, addingKey) = ("", nil); models.version += 1 }.disabled(key.isEmpty)
                        }
                    }
                }
            } header: { Text("Agents") } footer: {
                Text("They answer in the chat, for tasks and for text commands. Each has its own sign-in and billing, gets Blue's browser tools and nothing else: its shell and files are closed to it.").font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Integrations()
            } header: { Text("Your Claude Code and Codex") } footer: {
                Text("They use Blue from their own window or the terminal, over MCP and the blue command, on your own plan. Blue doesn't run them for you: Anthropic doesn't allow other apps to work through a Claude plan.").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(Purpose.allCases) { p in
                Section { ChoiceRows(purpose: p) } header: { Text(p.name) } footer: { Text(p.detail).font(.caption).foregroundStyle(.secondary) }
            }
            ModelLists()
        }
        .formStyle(.grouped)
    }

    /// Nothing goes on answering on what the user took back.
    private func leave(_ k: AgentModels.Known) {
        guard !k.program.isEmpty else { return }
        (browser.store.chats + browser.tasks).forEach { $0.leaveAgent(k.program) }
    }

    /// Its maker's site opens in a tab; once the user is done there, the agent tells its models.
    private func signIn(_ account: AgentAccount, _ k: AgentModels.Known) {
        addingKey = nil
        account.signIn { browser.add(Tab(url: $0), select: true) } done: { ok in
            guard ok else { return browser.show(L("Couldn't sign in to \(account.name)")) }
            models.version += 1
            models.load(k.choice, again: true)
            browser.show(L("Signed in to \(account.name)"))
        }
    }
}

/// Agent, model and effort of one purpose.
private struct ChoiceRows: View {
    @Environment(Browser.self) private var browser
    let purpose: Purpose

    var body: some View {
        let _ = AgentModels.shared.version
        ChoicePickers(choice: Binding(get: { purpose == .chat ? .chat : AgentChoice.own(purpose) }, set: { c in
            AgentChoice.set(c, for: purpose)
            if purpose == .chat { browser.store.chats.forEach { $0.agentChanged() } }
            AgentModels.shared.version += 1
        }), like: purpose == .chat ? nil : L("Like Chat"))
    }
}

/// `like`: what no choice of its own is called; nil when there has to be one.
struct ChoicePickers: View {
    @Binding var choice: AgentChoice?
    let like: String?
    @State private var models = AgentModels.shared

    var body: some View {
        let _ = models.version
        let now = choice ?? .chat
        let offered = AgentModels.offered(now)
        Picker("Agent", selection: Binding(
            get: { choice.map { c in offered.first { $0.sameAgent(c) } ?? c } },
            set: { c in choice = c.map { AgentChoice(backend: $0.backend, command: $0.command) }; if let c { models.load(c) } })) {
            if let like { Text(like).tag(AgentChoice?.none) }
            ForEach(offered, id: \.self) { Text($0.agentName).tag(AgentChoice?.some($0)) }
        }
        if let c = choice {
            if models.asking.contains(c.command) { LabeledContent("Model") { Text("Asking the agent…").foregroundStyle(.secondary) } }
            else if c.models.isEmpty { LabeledContent("Model") { Button("Ask the Agent") { models.load(c, again: true) } } }
            else {
                Picker("Model", selection: Binding(get: { c.usedModel }, set: { choice?.model = $0 })) {
                    ForEach(AgentModels.listed(c)) { Text($0.shown).tag($0.id) }
                }
            }
            if c.backend != "acp" {
                Picker("Effort", selection: Binding(get: { c.effort }, set: { choice?.effort = $0 })) {
                    Text("Default").tag("")
                    ForEach(AgentChoice.efforts, id: \.self) { Text($0 == "xhigh" ? L("Extra high") : named($0.capitalized)).tag($0) }
                }
            }
        }
    }
}

/// Which models the lists show; only agents with many have something to hide.
private struct ModelLists: View {
    @State private var models = AgentModels.shared
    @State private var open: String?
    @State private var query = ""

    var body: some View {
        let _ = models.version
        let many = AgentModels.known.map(\.choice).filter { $0.models.count > 5 }
        if !many.isEmpty {
            Section {
                ForEach(many, id: \.listKey) { c in
                    let off = AgentModels.hidden(c), all = c.models
                    HStack {
                        Text(c.agentName)
                        Spacer()
                        Text("\(all.count - off.count) of \(all.count)").foregroundStyle(.secondary)
                        Button("Update") { models.load(c, again: true) }.disabled(models.asking.contains(c.command))
                        Button(open == c.listKey ? "Done" : "Choose") { open = open == c.listKey ? nil : c.listKey; query = "" }
                    }
                    if open == c.listKey {
                        HStack {
                            TextField("Search", text: $query, prompt: Text("Search \(all.count) models").foregroundStyle(.tertiary)).labelsHidden()
                            Button("All") { AgentModels.hide([], for: c) }
                            Button("None") { AgentModels.hide(Set(all.map(\.id)), for: c) }
                        }
                        ForEach(all.filter { query.isEmpty || ($0.name + $0.id).localizedCaseInsensitiveContains(query) }) { m in
                            Toggle(m.shown, isOn: Binding(get: { !off.contains(m.id) }, set: { on in
                                var ids = off
                                if on { ids.remove(m.id) } else { ids.insert(m.id) }
                                AgentModels.hide(ids, for: c)
                            })).toggleStyle(.checkbox)
                        }
                    }
                }
            } header: { Text("Models in Lists") } footer: {
                Text("The one in use is always there.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
