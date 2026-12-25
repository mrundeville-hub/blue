import SwiftUI

// Conversations that go on without being on screen: tasks handed over by `blue "…"` or MCP, and chats the user
// left running. They stand in the sidebar's agent list with their state and answer; a click continues one in the panel.

extension ChatSession {
    /// Short id for `blue session`.
    var key: String { String(id.uuidString.prefix(8)).lowercased() }

    enum State: Equatable { case needsYou(String), working(String), failed(String), done(String) }

    /// One line for the list: the step under way, or how it ended.
    func state(_ browser: Browser) -> State {
        let id = id.uuidString
        if let h = browser.handoffs.first(where: { $0.session == id }) { return .needsYou(h.reason) }
        if browser.agentApprovals.contains(where: { $0.session == id }) { return .needsYou(L("Waiting for your OK")) }
        if running { return .working(items.last?.role == .tool ? items.last!.text : L("Thinking")) }
        guard let last = items.last(where: { $0.role != .tool }), last.role != .user else { return .failed(L("Stopped")) }
        let line = ChatText.firstLine(last.text)
        return last.role == .error ? .failed(line) : .done(line)
    }
}

extension Browser {
    static let keepTasks = 20

    /// What the list shows: also the panel's own chat while it works out of sight.
    var listedTasks: [ChatSession] {
        store.windows.filter { w in w.chat.running && !w.chatShown && !tasks.contains { $0 === w.chat } }.map(\.chat) + tasks
    }
    var chatShown: Bool { chatOpen || askLine || ChatPanel.visible(self) }

    /// Every conversation saves itself after each turn, and says so when nobody is looking.
    @discardableResult
    func adopt(_ c: ChatSession) -> ChatSession {
        c.onEnd = { [unowned store, weak c] in
            guard let c else { return }
            if store.persist, !c.isPrivate { ChatHistory.save(c.saved, open: Set(store.tabs.compactMap(\.chatID))) }
            guard !store.windows.contains(where: { $0.chat === c && $0.chatShown || $0.chatPane?.chatID == c.id }) else { return }
            c.unseen = true
            if case .done = c.state(store.front) { store.front.show(L("Done: \(c.title)")) }
        }
        return c
    }

    func addTask(_ c: ChatSession) {
        guard !tasks.contains(where: { $0 === c }) else { return }
        tasks.insert(c, at: 0)
        while tasks.count > Self.keepTasks, let old = tasks.lastIndex(where: { t in !t.running && !store.windows.contains { $0.chat === t } }) { tasks.remove(at: old).rest() }
    }

    /// Puts another conversation in the panel. One still working goes on in the list.
    private func switchChat(to c: ChatSession) {
        guard c !== chat else { return }
        if chat.running { addTask(chat) } else if !tasks.contains(where: { $0 === chat }) { chat.rest() }
        chat = c
        c.unseen = false
    }

    func newChat() { switchChat(to: adopt(ChatSession())) }

    /// An earlier chat; the live one when it's still here.
    func openChat(_ saved: ChatHistory.Chat) {
        if let pane = tabs.first(where: { $0.chatID == saved.id }) { return selectedID = pane.id }
        if let live = tasks.first(where: { $0.id == saved.id }) { return switchChat(to: live) }
        guard saved.id != chat.id else { return }
        let c = adopt(ChatSession())
        c.open(saved)
        switchChat(to: c)
    }

    func openTask(_ c: ChatSession) {
        if let pane = tabs.first(where: { $0.chatID == c.id }) { c.unseen = false; return selectedID = pane.id }
        switchChat(to: c)
        c.unseen = false
        askLine = false
        if !chatShown { toggleChat(floating: false) }
    }

    func removeTask(_ c: ChatSession) {
        if c.running { c.stop() }
        tasks.removeAll { $0 === c }
        if !store.chats.contains(where: { $0 === c }) { c.rest() } // it stays in the chat history
    }

    /// Every minute: agents that have been idle for ten give their memory back, tasks done two hours ago leave the list.
    func tidyTasks(now: Date = .now) {
        for c in tasks + store.chats where !c.running && now.timeIntervalSince(c.usedAt) > 600 { c.rest() }
        if tasks.contains(where: { !$0.running && now.timeIntervalSince($0.usedAt) > AgentVisit.keep }) {
            tasks.removeAll { !$0.running && now.timeIntervalSince($0.usedAt) > AgentVisit.keep }
        }
    }
}

// MARK: A chat in a tab, beside a page

extension Store {
    /// Those the user talks to; tasks are apart.
    var chats: [ChatSession] { windows.map(\.chat) + paneChats.values }
}

extension Browser {
    /// The chat in the split on screen: it stands in for the panel.
    var chatPane: Tab? { selected.flatMap { shown($0).first { $0.chatID != nil } } }

    /// The conversation of a chat's tab; after a restart it comes from the history.
    @discardableResult
    func wakeChat(_ tab: Tab) -> ChatSession? {
        guard let id = tab.chatID else { return nil }
        if let c = store.paneChats[id] { return c }
        let panel = store.windows.first { $0.chat.id == id }, live = panel?.chat ?? tasks.first { $0.id == id }, c = live ?? adopt(ChatSession(id: id))
        if live == nil, persist, let saved = ChatHistory.all().first(where: { $0.id == id }) { c.open(saved) }
        tasks.removeAll { $0 === c }
        store.paneChats[id] = c
        if let panel { panel.chat = panel.adopt(ChatSession()) } // it stands in one place
        return c
    }

    /// "Chat" of the "+": what is said in the panel moves over, else a new one.
    func openChatPane(beside tab: Tab) {
        guard AI.level != .off else { return show(AI.offText) }
        if let there = panes(tab).first(where: { $0.chatID != nil }) { return selectedID = there.id }
        var id = UUID()
        if chatOpen {
            if !chat.items.isEmpty { id = chat.id; store.paneChats[id] = chat; chat = adopt(ChatSession()) }
            closeChat()
        }
        open(Tab.chatURL(id), L("Chat"), beside: tab)
    }

    /// Another conversation in the same tab.
    func setChat(_ saved: ChatHistory.Chat? = nil, in tab: Tab) {
        if let saved, let there = tabs.first(where: { $0.chatID == saved.id }) { return selectedID = there.id }
        let old = tab.chatID
        tab.url = Tab.chatURL(saved?.id ?? UUID())
        if tab.homeURL != nil { tab.homeURL = tab.url }
        tab.title = saved?.title ?? L("Chat")
        wakeChat(tab)
        if let old { leaveChat(old) }
        save()
    }

    func leaveChat(_ id: UUID) {
        guard !tabs.contains(where: { $0.chatID == id }), let c = store.paneChats.removeValue(forKey: id) else { return }
        if c.running { addTask(c) } else { c.rest() }
    }

    /// Something to do for an agent, from a menu or the field: in the chat on screen, else in the panel.
    func ask(_ text: String, about tab: Tab?) {
        if let pane = chatPane {
            if wakeChat(pane).map({ $0.running || !$0.items.isEmpty }) == true { setChat(in: pane) }
            wakeChat(pane)?.send(text, tab: tab)
        } else {
            if chat.running || !chat.items.isEmpty { newChat() }
            if !chatShown { toggleChat(floating: false) }
            chat.send(text, tab: tab)
        }
    }
}

struct TaskRow: View {
    @Environment(Browser.self) private var browser
    let task: ChatSession
    let close: () -> Void
    @State private var hover = false

    private func open() { browser.openTask(task); close() }

    var body: some View {
        let state = task.state(browser)
        let (icon, line, loud): (String?, String, Bool) = switch state {
        case .needsYou(let s): (nil, L("Needs you: \(s)"), true)
        case .working(let s): (nil, s, false)
        case .failed(let s): ("warning-fill", s, false)
        case .done(let s): ("check", s, false)
        }
        HStack(spacing: 8) {
            Group { if let icon { Icon(icon, size: 14).foregroundStyle(icon == "check" ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange)) } else { AgentMark(working: true) } }
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(task.title).fontWeight(task.unseen ? .semibold : .regular).lineLimit(1)
                Text(line).font(.system(size: 11)).foregroundStyle(loud ? .primary : .secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            if hover {
                Button { if task.running { task.stop() } else { browser.removeTask(task) } } label: { Icon(task.running ? "stop-fill" : "x", size: 12) }
                    .buttonStyle(.plain).foregroundStyle(.secondary).tip(task.running ? L("Stop") : L("Remove from list"))
            } else if task.unseen {
                Circle().fill(AgentMark.blue).frame(width: 6, height: 6)
            }
        }
        .padding(.horizontal, 8).frame(height: 40)
        .background(.primary.opacity(hover ? 0.06 : 0), in: .rect(cornerRadius: 8))
        .contentShape(.rect)
        .onHover { hover = $0 }
        .onTapGesture(perform: open)
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
        .accessibilityAction { open() }
        .accessibilityAction(named: task.running ? "Stop" : "Remove") { if task.running { task.stop() } else { browser.removeTask(task) } }
    }
}
