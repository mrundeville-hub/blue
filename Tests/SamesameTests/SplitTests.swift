import AppKit
import SwiftUI
import Testing
@testable import Samesame

@MainActor struct SplitTests {
    private func tabs(_ b: Browser, _ n: Int) -> [Samesame.Tab] {
        let t = (0..<n).map { Samesame.Tab(url: URL(string: "https://s\($0).example/")!, title: "\($0)", lazy: true) }
        for one in t.reversed() { b.add(one, select: false) }
        return t
    }

    @Test func threePanesLiveUntilClosed() async throws {
        let b = Browser(persist: false), t = tabs(b, 5)
        b.selectedID = t[0].id
        b.split(t[0], with: t[1], left: false)
        b.split(t[1], with: t[2], left: false)
        b.split(t[0], with: t[3], left: false) // no fourth
        #expect(b.panes(t[2]).map(\.title) == ["0", "1", "2"] && b.sidebarRows(b.today).map(\.title) == ["0", "3", "4"])
        // Minimized: in the row, not on screen; a click brings it back.
        b.putAside(t[0])
        #expect(b.selectedID == t[1].id && b.shown(t[1]).map(\.title) == ["1", "2"] && b.row(t[0]).count == 3 && !b.isShown(t[0]))
        // Another tab, and days later: the split is still there.
        b.selectedID = t[4].id
        for one in t { one.lastActive = .distantPast }
        b.archiveStale()
        #expect(b.panes(t[1]).count == 3 && b.today.map(\.title) == ["0", "1", "2", "4"]) // "3", on its own, went to the archive
        // The order and what is minimized outlive a restart.
        let saved = b.makeSession().tabs.filter { $0.group != nil }.sorted { $0.pane! < $1.pane! }
        #expect(saved.map(\.title) == ["0", "1", "2"] && saved.map(\.away) == [true, nil, nil])
        b.selectedID = t[0].id
        #expect(b.shown(t[0]).count == 3)
        // A narrow window shows all three too: nothing steps aside by itself.
        b.putAside(t[2])
        b.contentWidth = 700
        b.selectedID = t[2].id
        #expect(b.shown(t[2]).count == 3)
        // The row's ✕ closes all of it, ⇧⌘T brings all of it back.
        b.closeRow(t[1])
        for _ in 0..<100 where b.today.count > 1 { try await Task.sleep(for: .milliseconds(20)) } // the pages are asked first
        #expect(b.today.map(\.title) == ["4"] && b.splits.isEmpty)
        b.reopenClosed()
        #expect(b.selected.map(b.panes)?.map(\.title) == ["0", "1", "2"])
    }

    /// Going from tab to tab and closing what lay over the page, the page has the keyboard (Space stops its video); a field being typed in keeps it.
    @Test func thePageOnScreenHasTheKeyboard() async throws {
        let b = Browser(persist: false), t = tabs(b, 2)
        let w = NSWindow(contentRect: CGRect(x: -4000, y: 0, width: 600, height: 400), styleMask: .titled, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        defer { w.close() }
        b.window = w
        let root = NSView(), pages = NSHostingView(rootView: BrowserView().environment(b)), field = NSTextField(frame: CGRect(x: 0, y: 0, width: 100, height: 20))
        w.contentView = root
        pages.frame = root.bounds
        root.addSubview(pages)
        w.orderFrontRegardless()
        func has(_ tab: Samesame.Tab) async throws -> Bool {
            for _ in 0..<100 where w.firstResponder !== tab.webView { try await Task.sleep(for: .milliseconds(20)) }
            return w.firstResponder === tab.webView
        }
        b.selectedID = t[0].id
        #expect(try await has(t[0]))
        b.cycle(1)
        #expect(try await has(t[1]))
        b.cycle(-1)
        #expect(try await has(t[0]))
        for open in [{ b.commandBar = .edit }, { b.findOpen = true }] {
            open()
            for _ in 0..<100 where !(w.firstResponder is NSText) { try await Task.sleep(for: .milliseconds(20)) }
            #expect(w.firstResponder is NSText)
            b.dismissOverlay()
            #expect(try await has(t[0]))
        }
        root.addSubview(field)
        w.makeFirstResponder(field)
        b.cycle(1)
        for _ in 0..<100 where t[1].webView.window == nil { try await Task.sleep(for: .milliseconds(20)) }
        try await Task.sleep(for: .milliseconds(100))
        #expect(t[1].webView.window === w && field.currentEditor() != nil)
    }

    @Test func rowNames() {
        for (title, url, name) in [("Inbox (3) - me@x.com - Gmail", "https://mail.google.com/mail", "Gmail"), ("How to | Medium", "https://medium.com/x", "Medium"), ("Week", "https://calendar.google.com/r", "Calendar"), ("Trip", "https://trains.example/a", "Trains")] {
            #expect(Samesame.Tab.siteName(title, host: URL(string: url)!.host()!) == name)
        }
        let b = Browser(persist: false), t = tabs(b, 2), other = Samesame.Tab(url: URL(string: "https://s0.example/b")!, title: "Same site", lazy: true)
        b.add(other, select: false)
        #expect(b.names([t[0], t[1], other]) == ["0", "S1", "Same site"] && b.names([t[0], t[1]]) == ["0", "1"])
    }

    /// Said in the panel, then opened from a pane's history: one conversation, in one place.
    @Test func chatStandsInOnePlace() {
        let b = Browser(persist: false), page = tabs(b, 1)[0]
        b.selectedID = page.id
        b.chat.items = [.init(role: .user, text: "Hello")]
        let said = b.chat
        b.openChatPane(beside: page)
        let pane = b.selected!
        #expect(b.panes(page).last === pane && b.wakeChat(pane) !== said && b.chatPane === pane)
        b.setChat(said.saved, in: pane)
        #expect(b.wakeChat(pane) === said && b.chat !== said && b.store.chats.filter { $0.id == said.id }.count == 1)
        b.toggleChat(floating: false)
        #expect(!b.chatOpen && b.selectedID == pane.id) // the pane stands in for the panel
        said.running = true
        b.close(pane)
        #expect(b.tasks.contains { $0 === said } && b.store.paneChats.isEmpty) // it goes on in the list
        said.running = false
    }

    @Test func listsWriteThemselves() {
        let b = Browser(persist: false), tab = Samesame.Tab(url: Samesame.Tab.noteURL(), lazy: true), v = NoteText.Editor(usingTextLayoutManager: true)
        (v.note, v.tab, v.browser) = (b.store.note(tab.noteID!), tab, b)
        v.delegate = v
        func type(_ s: String) { for c in s { if c == "\n" { v.insertNewline(nil) } else { v.insertText(String(c), replacementRange: v.selectedRange()) } } }
        type("Trip\n[] one\ntwo\n\n- three")
        #expect(v.string == "Trip\n☐ one\n☐ two\n• three" && v.note?.text == v.string)
    }
}

extension AgentReachTests { // one at a time: `Agent.browser` is everyone's
    @Test func noteIsKeptAndTheAgentWritesInIt() async throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "notes-\(UUID())"), b = Browser(persist: false, dir: dir), page = Samesame.Tab(url: URL(string: "https://s0.example/")!, title: "0", lazy: true), was = Agent.browser
        Agent.browser = b
        defer { Agent.browser = was; try? FileManager.default.removeItem(at: dir) }
        b.add(page, select: true)
        b.newNote(beside: page)
        let tab = try #require(b.selected), note = b.store.note(try #require(tab.noteID))
        #expect(b.panes(page).last === tab)
        note.text = "Kyoto\n"
        #expect(tab.title == "Kyoto")
        try await Agent.$session.withValue("chat") {
            Agent.lend(tab, to: "chat")
            _ = try await Agent.note("note", ["text": "- [ ] Tickets\n- Hotel"])
            _ = try await Agent.note("note", ["text": "Inn", "replace": "Hotel", "tab": tab.num])
            #expect(note.text == "Kyoto\n☐ Tickets\n• Inn")
            #expect(try await Agent.note("text", ["tab": tab.num]).contains("☐ Tickets"))
            #expect(try Agent.target([:]) === page) // its other tools work on the page
            await #expect(throws: AgentError.self) { _ = try await Agent.note("note", ["text": "x", "replace": "not there"]) }
        }
        DiskWriter.shared.flushNow()
        #expect(Browser(persist: false, dir: dir).store.recentNotes("tickets").map(\.title) == ["Kyoto"])
        // Another conversation is asked, and a yes to reading isn't one to writing.
        for (tool, answer) in [("text", ChatSession.Answer.once), ("note", .deny)] {
            let call = Task { try await Agent.$session.withValue("outside x") { try await Agent.note(tool, ["tab": tab.num, "text": "gone", "replace": "Kyoto"]) } }
            for _ in 0..<100 where b.agentApprovals.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
            try #require(b.agentApprovals.first).answer(answer)
            #expect((try? await call.value) == nil || tool == "text")
        }
        #expect(note.title == "Kyoto")
        // ⌘L to another note: a tab of its own, and this one is as it was.
        b.commandBar = .edit
        b.go(Samesame.Tab.noteURL())
        #expect(b.selectedID != tab.id && tab.title == "Kyoto")
        b.close(b.selected!)
        b.selectedID = tab.id
        note.text = " "
        b.close(tab)
        DiskWriter.shared.flushNow()
        #expect(b.store.recentNotes().isEmpty && b.splits.isEmpty) // an empty one leaves nothing
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["SNAP"] != nil)) func splitLook() async throws {
        func page(_ name: String, _ title: String, _ color: String) -> Samesame.Tab {
            let t = Samesame.Tab(url: URL(string: "https://\(name)/")!, title: title, lazy: true)
            t.webView.loadHTMLString("<title>\(title)</title><meta name=theme-color content='\(color)'><body style='margin:40px;font:16px system-ui;background:\(color)'><h1>\(title)</h1><p>Some words of the page, enough for two lines or three when it is narrow.", baseURL: URL(string: "https://\(name)/"))
            return t
        }
        let one = page("trains.example", "Tickets to Kyoto", "#fdf3ee"), two = page("maps.example", "Map of Kyoto, all of the old town", "#eef7f0"), three = page("github.com", "Pull requests", "#ffffff")
        for t in [three, two, one] { b.add(t, select: false) }
        b.setKind(one, .favorite); b.setKind(one, .today)
        b.selectedID = one.id
        b.split(one, with: two, left: false)
        try await Task.sleep(for: .milliseconds(800))
        try await snap("s2", CGSize(width: 1200, height: 560), dark: false, BrowserView())
        b.newNote(beside: one)
        let note = b.store.note(b.selected!.noteID!)
        note.text = "Trip to Kyoto\n☑ Buy the tickets\n☐ Choose a hotel near the station, not far from the river and the market\n☐ The temple early, before the crowd\n• Ask Dana about the inn\n\nThe train leaves at 9:14."
        try await snap("s3", CGSize(width: 1200, height: 560), dark: false, BrowserView())
        b.close(two)
        b.openChatPane(beside: one)
        let chat = b.wakeChat(b.selected!)!
        chat.items = [.init(role: .user, text: "Add three hotels near the station to my note"), .init(role: .tool, text: "Writing in your note"), .init(role: .assistant, text: "Done: three hotels are in the note, the nearest is **four minutes** away.")]
        try await snap("s4", CGSize(width: 1200, height: 560), dark: false, BrowserView())
        try await snap("s5", CGSize(width: 1200, height: 560), dark: true, BrowserView())
        b.putAside(one)
        b.commandBar = .split
        try await snap("s6", CGSize(width: 1200, height: 560), dark: false, BrowserView())
        try await snap("s7", CGSize(width: 400, height: 90), dark: false, VStack(spacing: 0) {
            CommandRow(suggestion: CommandBar.beside(b, "")[0], chosen: false, splitting: true)
            CommandRow(suggestion: Suggestion(url: URL(string: "https://x.example")!, title: "Search", isSearch: true), chosen: false, splitting: true)
        })
    }
}
