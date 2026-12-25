import SwiftUI

/// Finished conversations, newest first, in chats.json. Read only when the list opens.
enum ChatHistory {
    static let keep = 50
    static let daysKey = "chatDays" // 0 = no limit
    static let file = Browser.dir.appending(path: "chats.json")

    struct Chat: Codable, Identifiable {
        let id: UUID
        var date: Date
        var items: [ChatSession.Item]
        var title: String { items.first { $0.role == .user }.map { String($0.title.prefix(80)) } ?? L("Chat") }
    }

    static func all(_ file: URL = file) -> [Chat] {
        Kept.open(file).0
    }

    /// `open`: those still in a tab stay however many come after them.
    static func save(_ chat: Chat, open: Set<UUID> = [], to file: URL = file) {
        change(file) { [chat] + fresh($0).filter { $0.id != chat.id }.enumerated().filter { $0.offset < keep - 1 || open.contains($0.element.id) }.map(\.element) }
    }

    /// Without the ones older than the user keeps.
    static func fresh(_ chats: [Chat], now: Date = .now) -> [Chat] {
        let days = UserDefaults.standard.integer(forKey: daysKey)
        return days == 0 ? chats : chats.filter { now.timeIntervalSince($0.date) < Double(days) * 86_400 }
    }
    static func tidy(_ file: URL = file) {
        guard UserDefaults.standard.integer(forKey: daysKey) != 0 else { return }
        let old = all(file)
        if fresh(old).count != old.count { change(file) { fresh($0) } }
        // A damaged file put aside has conversations too: it goes when the last of them would.
        for c in Kept.copies(of: file) ?? [] where fresh([Chat(id: UUID(), date: (try? c.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .now, items: [])]).isEmpty { try? FileManager.default.removeItem(at: c) }
    }

    static func delete(_ id: UUID, in file: URL = file) { change(file) { $0.filter { $0.id != id } } }
    static func clear(_ file: URL = file) { for f in [file] + (Kept.copies(of: file) ?? []) { try? FileManager.default.removeItem(at: f) } }

    private static func change(_ file: URL, _ new: ([Chat]) -> [Chat]) {
        let (old, state): ([Chat], Kept.State) = Kept.open(file)
        if state != .locked { try? JSONEncoder().encode(new(old)).write(to: file, options: .atomic) }
    }
}

/// What the conversation shows: messages, and runs of tool steps folded into one line.
enum ChatBlock: Identifiable {
    case item(ChatSession.Item)
    case steps([ChatSession.Item])

    var id: UUID {
        switch self {
        case .item(let i): i.id
        case .steps(let s): s[0].id
        }
    }

    static func group(_ items: [ChatSession.Item]) -> [ChatBlock] {
        items.reduce(into: []) { out, item in
            guard item.role == .tool else { if !item.title.isEmpty { out.append(.item(item)) }; return }
            if case .steps(let s)? = out.last { out[out.count - 1] = .steps(s + [item]) } else { out.append(.steps([item])) }
        }
    }
}

/// The agent panel on the right: a card like the page's. Header (earlier chats, model, menu), conversation, input.
struct ChatView: View {
    @Environment(Browser.self) private var browser
    var floating = false
    /// The tab it stands in, and its conversation; nil: the panel.
    var pane: Tab?
    var own: ChatSession?
    @State private var draft = ChatDraft()
    @State private var without: Set<Tab.ID> = [] // tabs on screen, taken off this message with their ×
    @State private var showHistory = false
    @State private var showModels = false
    @FocusState private var focused: Bool

    private var chat: ChatSession { own ?? browser.chat }
    /// What stands on screen beside the chat, a split's notes too: the one with the keyboard first.
    private var beside: [Tab] {
        guard let tab = pane ?? browser.selected else { return [] }
        let all = browser.panes(tab).filter { !$0.isInternal || $0.noteID != nil }
        return all.filter { $0.id == browser.selectedID } + all.filter { $0.id != browser.selectedID }.sorted { !$0.isInternal && $1.isInternal }
    }
    private var seen: [Tab] { beside.filter { !without.contains($0.id) } }
    private var page: Tab? { seen.first }

    var body: some View {
        VStack(spacing: 0) {
            if pane == nil { header(chat) }
            if chat.items.isEmpty {
                Spacer(minLength: 0)
                suggestions
            } else { conversation(chat) }
            composer(chat)
        }
        .takesFiles(draft, browser)
        .overlay { if browser.hidesPrivate { EmptyNote(icon: "eye-slash", title: "The chat is hidden").frame(maxHeight: .infinity).background(.background, in: .rect(cornerRadius: Look().corners)) } } // over it: what is being typed stays
        .font(.system(size: 13.5))
        .environment(\.openURL, OpenURLAction { url in // links open here, not in the default browser
            guard url.scheme?.hasPrefix("http") == true else { return .discarded }
            browser.add(Tab(url: url), select: true)
            return .handled
        })
        .onAppear { focused = pane == nil || pane?.id == browser.selectedID; AgentModels.shared.load(chat.choice) }
        .onChange(of: focused) { if focused, let pane { browser.focus(pane) } }
        .onChange(of: browser.selectedID) { if let pane, pane.id == browser.selectedID { focused = true } }
        .onChange(of: browser.chatDraft, initial: true) {
            if let text = browser.chatDraft {
                draft.text = text
                browser.chatDraft = nil
                focused = true
                // Focusing selects everything; typing should continue the draft, not replace it.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    if let editor = NSApp.keyWindow?.firstResponder as? NSTextView { editor.setSelectedRange(NSRange(location: editor.string.utf16.count, length: 0)) }
                }
            }
        }
    }

    // MARK: Header

    private func header(_ chat: ChatSession) -> some View {
        HStack(spacing: 2) {
            BarButton(icon: "clock-counter-clockwise", help: L("Earlier chats"), fg: .primary, active: showHistory) { showHistory.toggle() }
                .popover(isPresented: $showHistory, arrowEdge: .bottom) { ChatHistoryList { browser.openChat($0); showHistory = false } }
            Spacer(minLength: 4)
            Button { showModels.toggle() } label: {
                let model = ModelPicker.current(chat)
                HStack(spacing: 5) {
                    // A narrow panel keeps the more useful half: the title once there is one.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 5) { Text(chat.items.isEmpty ? L("New chat") : chat.title).fontWeight(.medium); Text(model).foregroundStyle(.secondary) }.lineLimit(1).fixedSize()
                        Text(chat.items.isEmpty ? model : chat.title).fontWeight(.medium).lineLimit(1)
                    }
                    Icon("caret-down", size: 10).foregroundStyle(.secondary)
                }
                .font(.system(size: 13))
                .padding(.horizontal, 12).frame(height: 28)
                .background(.primary.opacity(showModels ? 0.1 : 0.05), in: .capsule).contentShape(.capsule)
            }
            .buttonStyle(.plain).accessibilityLabel("Choose model")
            .popover(isPresented: $showModels, arrowEdge: .bottom) { ModelPicker(chat: chat) { showModels = false } }
            Spacer(minLength: 4)
            Menu {
                Button("New Chat") { browser.newChat(); focused = true }.disabled(chat.items.isEmpty)
                Button("Copy Conversation") { chat.copy(browser) }.disabled(chat.items.isEmpty)
                Divider()
                Button(floating ? "Dock in Window" : "Open in Floating Window") { browser.toggleChat(floating: !floating) }
                Button("AI Settings…") { browser.openSettings(.ai) }
            } label: { Image(nsImage: Icon.sized("dots-three", 17)) }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                .frame(width: 30, height: 30).accessibilityLabel("Chat menu")
            if !chat.items.isEmpty {
                BarButton(icon: "plus", help: L("New chat"), fg: .primary) { browser.newChat(); focused = true }
            }
            if !floating { BarButton(icon: "x", help: Shortcuts.shared.tip(.askAgent, L("Close")), fg: .primary) { browser.closeChat() } }
        }
        .padding(.horizontal, 6).frame(height: 40)
        .padding(.leading, floating ? 64 : 0) // floating panel: clear its traffic lights
        .zIndex(1)
    }

    // MARK: Conversation

    private func conversation(_ chat: ChatSession) -> some View {
        let blocks = ChatBlock.group(chat.items)
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(blocks) { block in
                        switch block {
                        case .item(let item): ChatRow(item: item)
                        case .steps(let steps): ChatSteps(steps: steps, working: chat.running && block.id == blocks.last?.id)
                        }
                    }
                    if chat.running, case .item(let last)? = blocks.last, last.role != .assistant {
                        HStack(spacing: 8) { AgentMark(working: true); Text("Thinking") }.foregroundStyle(.secondary)
                    }
                    if !chat.running { AfterTask(chat: chat).id(chat.id) }
                    Color.clear.frame(height: 1).id("end")
                }
                .padding(.horizontal, 14).padding(.vertical, 8)
            }
            .onAppear { proxy.scrollTo("end", anchor: .bottom) }
            .onChange(of: chat.items.last?.text) { proxy.scrollTo("end", anchor: .bottom) }
            .onChange(of: chat.items.count) { proxy.scrollTo("end", anchor: .bottom) }
        }
    }

    // MARK: Suggestions

    private var suggestions: some View {
        VStack(alignment: .leading, spacing: 0) {
            let actions = SiteSkills.of(page?.url)?.actions ?? []
            ForEach(actions.prefix(4)) { a in IdeaRow(text: a.name, tab: page) { send(a.prompt) } }
            if actions.isEmpty {
                ForEach(Self.ideas(for: page?.url, tabs: browser.today.count), id: \.self) { idea in IdeaRow(text: idea, tab: page) { send(idea) } }
            }
        }
        .padding(.horizontal, 8).padding(.bottom, 4)
    }

    /// Three things worth asking here.
    static func ideas(for url: URL?, tabs: Int) -> [String] {
        let host = url?.host() ?? ""
        func on(_ hosts: String...) -> Bool { hosts.contains { host == $0 || host.hasSuffix("." + $0) } }
        if url == nil { return [L("What are my open tabs about?"), L("Find tabs I can close"), L("Plan something for today")] }
        if on("amazon.com", "ozon.ru", "wildberries.ru", "ebay.com", "market.yandex.ru", "aliexpress.com") { return [L("Is this a good deal?"), L("Summarize the reviews"), L("Find better alternatives")] }
        if on("outlook.live.com", "mail.yandex.ru") { return [L("Which mail needs a reply?"), L("Summarize today's mail"), L("Find newsletters I don't read")] }
        return [L("Summarize this page"), L("What matters most here?"), tabs > 3 ? L("Compare my open tabs") : L("Find more on this topic")]
    }

    // MARK: Input

    private func composer(_ chat: ChatSession) -> some View {
        let extra = draft.attached(browser).filter { t in !seen.contains { $0 === t } }
        return VStack(alignment: .leading, spacing: 8) {
            ForEach(Routines.matching(draft.text)) { s in
                Button { draft.text = "/\(s.name) "; focused = true } label: {
                    HStack(spacing: 6) {
                        Text("/" + s.name).fontWeight(.medium)
                        Text(s.prompt).foregroundStyle(.secondary).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 4).contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
            ChatField(draft: draft, prompt: "Ask anything, or give a task. @ adds a tab", axis: .vertical, focused: $focused) { send() }
                .lineLimit(1...8)
                .padding(.horizontal, 4).padding(.top, 2)
            HStack(spacing: 6) {
                Menu {
                    Button("Add Files…") { draft.choose(browser) }
                    Divider()
                    let others = ChatDraft.offered(browser).filter { t in !seen.contains { $0 === t } && !draft.tabs.contains(t.id) }
                    ForEach(others.prefix(30)) { t in Button(String(t.displayTitle.prefix(60))) { draft.tabs.append(t.id) } }
                    if others.isEmpty { Text("No other tabs") }
                } label: { Image(nsImage: Icon.sized("plus", 15)) }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                    .frame(width: 26, height: 26).background(.primary.opacity(0.06), in: .circle)
                    .help("Add files or tabs").accessibilityLabel("Add files or tabs")
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        ForEach(seen) { t in TabChip(tab: t) { without.insert(t.id) } }
                        ForEach(extra) { t in TabChip(tab: t) { draft.tabs.removeAll { $0 == t.id } } }
                        ForEach(draft.files) { f in FileChip(file: f) { draft.files.removeAll { $0.id == f.id } } }
                        if draft.reading > 0 { ProgressView().controlSize(.small) }
                    }
                }
                .scrollIndicators(.never)
                Button { if chat.running { chat.stop() } else { send() } } label: {
                    let ready = chat.running || draft.ready
                    Icon(chat.running ? "stop-fill" : "arrow-up", size: 14)
                        .foregroundStyle(ready ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
                        .frame(width: 26, height: 26)
                        .background(ready ? AnyShapeStyle(AgentMark.blue) : AnyShapeStyle(.primary.opacity(0.06)), in: .circle)
                }
                .buttonStyle(.plain).help(chat.running ? "Stop" : "Send").accessibilityLabel(chat.running ? "Stop" : "Send")
            }
        }
        .padding(8)
        .background(.primary.opacity(0.045), in: .rect(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).stroke(.primary.opacity(focused ? 0.16 : 0.08), lineWidth: 1) }
        .padding(8)
        .onChange(of: beside.map(\.id).sorted { $0.uuidString < $1.uuidString }) { without = [] }
    }

    /// `idea`: one of the suggestions instead of what is written.
    private func send(_ idea: String? = nil) {
        guard !chat.running, idea != nil || draft.ready else { return }
        chat.send(idea ?? draft.text, tab: page, attached: seen.dropFirst() + draft.attached(browser), files: draft.files)
        draft.clear()
    }
}

/// The same conversation in a tab of its own.
struct ChatPane: View {
    @Environment(Browser.self) private var browser
    let tab: Tab

    var body: some View {
        let chat = tab.chatID.flatMap { browser.store.paneChats[$0] }
        Group {
            if let chat {
                ChatView(pane: tab, own: chat).id(chat.id).frame(maxWidth: 760)
                    .onChange(of: chat.items.isEmpty || chat.isPrivate ? L("Chat") : chat.title, initial: true) { tab.title = $1 }
                    .onAppear { chat.unseen = false }
            } else { Color.clear }
        }
        .onChange(of: tab.chatID, initial: true) { browser.wakeChat(tab) }
    }
}

/// Its bar: earlier chats, a new one and the menu; the name opens the choice of a model.
struct ChatBar: View {
    @Environment(Browser.self) private var browser
    let tab: Tab
    @State private var showHistory = false
    @State private var showModels = false

    var body: some View {
        let chat = tab.chatID.flatMap { browser.store.paneChats[$0] }, empty = chat?.items.isEmpty != false
        PaneBar(tab: tab) { browser.selectedID = tab.id; showModels.toggle() } tools: {
            BarButton(icon: "clock-counter-clockwise", help: L("Earlier chats"), fg: .primary, active: showHistory) { showHistory.toggle() }
                .popover(isPresented: $showHistory, arrowEdge: .bottom) { ChatHistoryList { browser.setChat($0, in: tab); showHistory = false } }
            Menu {
                Button("New Chat") { browser.setChat(in: tab) }.disabled(empty)
                Button("Copy Conversation") { chat?.copy(browser) }.disabled(empty)
                Divider()
                Button("AI Settings…") { browser.openSettings(.ai) }
            } label: { Image(nsImage: Icon.sized("dots-three", 17)) }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
                .frame(width: 30, height: 30).accessibilityLabel("Chat menu")
        } name: {
            HStack(spacing: 5) {
                Text(empty || browser.hidesPrivate ? chat.map(ModelPicker.current) ?? L("Chat") : chat!.title).lineLimit(1)
                Icon("caret-down", size: 10).foregroundStyle(.secondary)
            }
            .popover(isPresented: $showModels, arrowEdge: .bottom) { if let chat { ModelPicker(chat: chat) { showModels = false } } }
        }
    }
}

extension ChatSession {
    func copy(_ browser: Browser) {
        let text = items.filter { $0.role == .user || $0.role == .assistant }.map { ($0.role == .user ? "> " : "") + $0.title }.joined(separator: "\n\n")
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        browser.show(L("Copied"))
    }
}

/// What a finished turn leaves to be done with it.
private struct AfterTask: View {
    @Environment(Browser.self) private var browser
    let chat: ChatSession
    @State private var calls: [Call]?

    var body: some View {
        // Not a Group: an empty one never appears, and there would be no offer.
        VStack(alignment: .leading, spacing: 0) {
            if let left = chat.left, AI.level != .off {
                Button("Hand the Rest to the Agent") { chat.left = nil; chat.send(left, tab: nil) }
            } else if let calls { RepeatButton(calls: calls, name: chat.title).font(.system(size: 12)) }
        }
        .onAppear {
            guard chat.items.last?.role == .assistant else { return }
            let turn = browser.historyStore.steps(limit: 200).filter { $0.session == chat.id.uuidString && $0.date >= chat.began }
            if case .steps(let c) = Repeat.script(turn.reversed()) { calls = c }
        }
    }
}

private struct IdeaRow: View {
    let text: String
    let tab: Tab?
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if let tab { Favicon(tab: tab) } else { Icon("browsers", size: 16).foregroundStyle(.secondary) }
                Text(text).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).frame(height: 32)
            .background(.primary.opacity(hover ? 0.06 : 0), in: .rect(cornerRadius: 8)).contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { hover = $0 }
    }
}

private struct TabChip: View {
    let tab: Tab
    let remove: () -> Void
    @State private var hover = false

    var body: some View {
        HStack(spacing: 6) {
            // The × takes the icon's place, so the chip doesn't change its width under the pointer.
            if hover {
                Button(action: remove) { Icon("x", size: 11).frame(width: 14, height: 14) }.buttonStyle(.plain).accessibilityLabel("Remove \(tab.displayTitle)")
            } else { Favicon(tab: tab, size: 14) }
            Text(tab.displayTitle).font(.system(size: 12)).lineLimit(1).frame(maxWidth: 150, alignment: .leading).fixedSize()
        }
        .padding(.leading, 7).padding(.trailing, 9).frame(height: 26)
        .background(.primary.opacity(0.06), in: .capsule)
        .onHover { hover = $0 }
    }
}

struct ChatRow: View {
    let item: ChatSession.Item

    var body: some View {
        switch item.role {
        case .user:
            VStack(alignment: .trailing, spacing: 6) {
                ForEach(item.files ?? []) { FileChip(file: $0) }
                if !item.text.isEmpty {
                    Text(item.text).textSelection(.enabled)
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .background(.primary.opacity(0.07), in: .rect(cornerRadius: 14))
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.leading, 36)
        case .assistant, .tool:
            ChatText(text: item.text).frame(maxWidth: .infinity, alignment: .leading)
        case .error:
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Icon("warning-fill", size: 13).foregroundStyle(.orange)
                Text(item.text).textSelection(.enabled).foregroundStyle(.secondary)
            }
        }
    }
}

/// "3 steps", or the step under way; a click lists them all.
private struct ChatSteps: View {
    let steps: [ChatSession.Item]
    let working: Bool
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { open.toggle() } label: {
                HStack(spacing: 8) {
                    AgentMark(working: working)
                    Text(working || steps.count == 1 ? steps.last!.text : L("\(steps.count) steps")).lineLimit(1)
                    if steps.count > 1 { Icon(open ? "caret-up" : "caret-down", size: 10) }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            if open, steps.count > 1 {
                VStack(alignment: .leading, spacing: 5) { ForEach(steps) { Text($0.text).lineLimit(2) } }
                    .font(.system(size: 12))
                    .padding(.leading, 12)
                    .overlay(alignment: .leading) { Rectangle().fill(.primary.opacity(0.12)).frame(width: 1) }
                    .padding(.leading, 5)
            }
        }
        .foregroundStyle(.secondary)
    }
}

/// An answer's Markdown: headings, lists and code blocks; bold, links and the like inside lines.
struct ChatText: View {
    let text: String

    enum Part: Equatable { case text(String), heading(String), bullet(String, Int, String), code(String) }

    static func parts(_ s: String) -> [Part] {
        var out: [Part] = [], code: [Substring]?, paragraph: [Substring] = []
        func flush() { if !paragraph.isEmpty { out.append(.text(paragraph.joined(separator: "\n"))); paragraph = [] } }
        for line in s.split(separator: "\n", omittingEmptySubsequences: false) {
            let t = line.drop { $0 == " " }
            if t.hasPrefix("```") {
                if let c = code { out.append(.code(c.joined(separator: "\n"))); code = nil } else { flush(); code = [] }
            } else if code != nil {
                code!.append(line)
            } else if t.isEmpty {
                flush()
            } else if let m = t.wholeMatch(of: /#{1,6} +(.+)/) {
                flush(); out.append(.heading(String(m.1)))
            } else if let m = t.wholeMatch(of: /([-*•]|\d+[.)]) +(.+)/) {
                flush(); out.append(.bullet("-*•".contains(m.1) ? "•" : String(m.1), (line.count - t.count) / 2, String(m.2)))
            } else { paragraph.append(line) }
        }
        flush()
        if let code { out.append(.code(code.joined(separator: "\n"))) } // still being written
        return out
    }

    static func inline(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
    }

    /// The first line without its marks.
    static func firstLine(_ s: String) -> String {
        for part in parts(s) {
            switch part {
            case .text(let t), .heading(let t), .bullet(_, _, let t), .code(let t):
                let line = String(inline(String(t.prefix { $0 != "\n" })).characters)
                if !line.isEmpty { return line }
            }
        }
        return ""
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(Self.parts(text).enumerated()), id: \.offset) { _, part in
                switch part {
                case .text(let s): Text(Self.inline(s)).lineSpacing(3)
                case .heading(let s): Text(Self.inline(s)).font(.system(size: 14.5, weight: .semibold)).padding(.top, 4)
                case .bullet(let mark, let level, let s):
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Text(mark).foregroundStyle(.secondary)
                        Text(Self.inline(s)).lineSpacing(3)
                    }
                    .padding(.leading, CGFloat(level) * 14)
                case .code(let s):
                    ScrollView(.horizontal) { Text(s).font(.system(size: 12, design: .monospaced)).padding(10) }
                        .scrollIndicators(.never)
                        .background(.primary.opacity(0.05), in: .rect(cornerRadius: 8))
                }
            }
        }
        .textSelection(.enabled)
    }
}

/// Earlier chats: a click continues one.
private struct ChatHistoryList: View {
    let open: (ChatHistory.Chat) -> Void
    @State private var chats = ChatHistory.all()
    @State private var query = ""
    @State private var hovered: UUID?

    var body: some View {
        let shown = chats.filter { c in query.isEmpty || c.items.contains { $0.text.localizedCaseInsensitiveContains(query) } }
        VStack(alignment: .leading, spacing: 4) {
            TextField("Search chats…", text: $query).textFieldStyle(.plain).padding(.horizontal, 8).frame(height: 28)
            Divider()
            if shown.isEmpty {
                Text(chats.isEmpty ? "Your chats will be here" : "Nothing found").foregroundStyle(.secondary).padding(8)
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(shown) { c in
                        HStack(spacing: 8) {
                            Text(c.title).lineLimit(1)
                            Spacer(minLength: 8)
                            if hovered == c.id {
                                Button { ChatHistory.delete(c.id); chats = ChatHistory.all() } label: { Icon("trash", size: 13) }
                                    .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Delete chat")
                            } else {
                                Text(c.date, format: .relative(presentation: .named)).font(.system(size: 11)).foregroundStyle(.tertiary)
                            }
                        }
                        .padding(.horizontal, 8).frame(height: 30)
                        .background(.primary.opacity(hovered == c.id ? 0.07 : 0), in: .rect(cornerRadius: 7))
                        .contentShape(.rect)
                        .onHover { hovered = $0 ? c.id : nil }
                        .onTapGesture { open(c) }
                    }
                }
            }
            .frame(height: min(CGFloat(shown.count) * 30, 330))
            if !chats.isEmpty {
                Divider()
                Button("Delete All") { ChatHistory.clear(); chats = [] }.buttonStyle(.plain).foregroundStyle(.secondary).padding(.horizontal, 8).frame(height: 26)
            }
        }
        .font(.system(size: 13)).padding(6).frame(width: 300)
    }
}

/// Which agent answers and with which model.
struct ModelPicker: View {
    let chat: ChatSession
    let close: () -> Void
    @State private var query = ""
    @State private var hovered: String?

    @MainActor static func current(_ chat: ChatSession) -> String {
        _ = AgentModels.shared.version
        return chat.choice.modelName
    }

    var body: some View {
        let _ = AgentModels.shared.version
        let choice = chat.choice, offered = AgentModels.offered(choice), models = AgentModels.listed(choice)
        let now = choice.usedModel
        let shown = models.filter { query.isEmpty || ($0.name + $0.id).localizedCaseInsensitiveContains(query) }
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Picker("Agent", selection: Binding(get: { offered.first { $0.sameAgent(choice) } ?? choice }, set: { c in
                    let next = AgentChoice(backend: c.backend, command: c.command, model: c.backend == "acp" ? ACPAgent.model(c.command) ?? "" : "", effort: choice.effort)
                    chat.choose(next)
                    AgentModels.shared.load(next)
                })) { ForEach(offered, id: \.self) { Text($0.agentName).tag($0) } }
                    .labelsHidden()
                if choice.backend != "acp" {
                    Picker("Effort", selection: Binding(get: { choice.effort }, set: { var c = choice; c.effort = $0; chat.choose(c) })) {
                        Text("Default effort").tag("")
                        ForEach(AgentChoice.efforts, id: \.self) { Text($0 == "xhigh" ? L("Extra high") : named($0.capitalized)).tag($0) }
                    }
                    .labelsHidden()
                }
            }
            .disabled(chat.running).padding(4)
            if models.count > 8 {
                TextField("Search \(models.count) models…", text: $query).textFieldStyle(.plain).padding(.horizontal, 8).frame(height: 26)
                Divider()
            }
            if models.isEmpty { Text(AgentModels.shared.asking.contains(choice.command) ? "Asking the agent for its models…" : "The agent didn't name its models.").foregroundStyle(.secondary).padding(8) }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(shown) { m in
                        HStack {
                            Text(m.shown).lineLimit(1)
                            Spacer(minLength: 8)
                            if m.id == now { AgentMark() }
                        }
                        .padding(.horizontal, 8).frame(height: 28)
                        .background(.primary.opacity(hovered == m.id ? 0.07 : 0), in: .rect(cornerRadius: 7))
                        .contentShape(.rect)
                        .onHover { hovered = $0 ? m.id : nil }
                        .onTapGesture { var c = choice; c.model = m.id; chat.choose(c); close() }
                        .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
                        .accessibilityAction { var c = choice; c.model = m.id; chat.choose(c); close() }
                    }
                }
            }
            .frame(height: min(CGFloat(shown.count) * 28, 340))
        }
        .font(.system(size: 13)).padding(6).frame(width: 290)
    }
}

/// ⌘J's short form: a line under the page with the answer above it. The same keys open the whole chat.
struct AskLine: View {
    @Environment(Browser.self) private var browser
    @State private var draft = ChatDraft()
    @FocusState private var focused: Bool

    var body: some View {
        let chat = browser.chat
        let answer = chat.items.last { $0.role == .assistant || $0.role == .error }
        VStack(alignment: .leading, spacing: 10) {
            if !chat.items.isEmpty {
                HStack(spacing: 8) {
                    AgentMark(working: chat.running)
                    Text(chat.running && chat.items.last?.role != .assistant ? (chat.items.last?.role == .tool ? chat.items.last!.text : L("Thinking")) : chat.items.last { $0.role == .user }?.title ?? "").lineLimit(1).foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    Button("Open Chat") { browser.toggleChat(floating: false) }.buttonStyle(.plain).foregroundStyle(.secondary)
                }
                .font(.system(size: 12))
                if let answer, !answer.text.isEmpty {
                    ScrollView { ChatRow(item: answer) }.frame(maxHeight: 300).fixedSize(horizontal: false, vertical: true).defaultScrollAnchor(.bottom)
                }
                Divider()
            }
            if !draft.tabs.isEmpty || !draft.files.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        ForEach(draft.attached(browser)) { t in TabChip(tab: t) { draft.tabs.removeAll { $0 == t.id } } }
                        ForEach(draft.files) { f in FileChip(file: f) { draft.files.removeAll { $0.id == f.id } } }
                    }
                }
                .scrollIndicators(.never)
            }
            HStack(alignment: .bottom, spacing: 8) {
                if chat.items.isEmpty { AgentMark() }
                ChatField(draft: draft, prompt: "Ask about this page, or give a task…", focused: $focused) { send() }
                    .onExitCommand { browser.askLine = false }
                Button { chat.running ? chat.stop() : send() } label: { Icon(chat.running ? "stop-fill" : "arrow-up", size: 13) }
                    .buttonStyle(.plain).foregroundStyle(!draft.ready && !chat.running ? .tertiary : .primary).accessibilityLabel(chat.running ? "Stop" : "Send")
            }
        }
        .font(.system(size: 13.5))
        .padding(.horizontal, 14).padding(.vertical, 12).frame(maxWidth: 520)
        .panel(.rect(cornerRadius: 18))
        .takesFiles(draft, browser)
        .padding(.bottom, 20)
        .onAppear { focused = true }
        .environment(\.openURL, OpenURLAction { url in
            guard url.scheme?.hasPrefix("http") == true else { return .discarded }
            browser.add(Tab(url: url), select: true)
            return .handled
        })
    }

    private func send() {
        guard !browser.chat.running, draft.ready else { return }
        browser.chat.send(draft.text, tab: browser.selected.flatMap { $0.isInternal ? nil : $0 }, attached: draft.attached(browser), files: draft.files)
        draft.clear()
    }
}

/// The chat popped out into its own floating window.
@MainActor
enum ChatPanel {
    private static var panel: NSPanel?

    private static weak var owner: Browser?
    static func visible(_ browser: Browser) -> Bool { owner === browser && panel?.isVisible == true }

    static func isIt(_ window: NSWindow) -> Bool { panel === window }

    static func show(_ browser: Browser) {
        if let panel, owner === browser { panel.makeKeyAndOrderFront(nil); return }
        hide()
        owner = browser
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 400, height: 560),
                        styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                        backing: .buffered, defer: false)
        p.titlebarAppearsTransparent = true
        p.titleVisibility = .hidden
        p.isReleasedWhenClosed = false
        p.level = .floating
        p.hidesOnDeactivate = false
        let host = NSHostingView(rootView: ChatView(floating: true).environment(browser).textContentType(.URL)
            .background(.background).ignoresSafeArea())
        host.sizingOptions = []
        p.contentView = host
        p.setContentSize(NSSize(width: 400, height: 560))
        p.center()
        p.makeKeyAndOrderFront(nil)
        panel = p
    }

    static func hide() {
        panel?.close()
        panel = nil
    }
}
