import Foundation
import SQLite3
import Testing
import WebKit
import SwiftUI
@testable import Samesame

@Test func urlFromInput() {
    #expect(Browser.url(from: "github.com").absoluteString == "https://github.com")
    #expect(Browser.url(from: " https://x.dev/a ").absoluteString == "https://x.dev/a")
    #expect(Browser.url(from: "localhost:3000").absoluteString == "http://localhost:3000")
    #expect(Browser.url(from: "203.0.113.7:5005/#/signin").absoluteString == "http://203.0.113.7:5005/#/signin")
    #expect(Browser.url(from: "192.168.1.1").absoluteString == "http://192.168.1.1")
    #expect(Browser.url(from: "1.2.3.4.example.com").scheme == "https")
    #expect(Browser.url(from: "swift ui").absoluteString == "https://www.google.com/search?q=swift%20ui")
    #expect(Browser.url(from: "hello").host() == "www.google.com")
    for s in ["node.js", "README.md", "readme.md", "main.rs", "3.14", "1.2.3", "script.py.txt", "src/main.rs", "e.g.", "...", "c++", "3.14*2"] { #expect(Browser.url(from: s).host() == "www.google.com", "\(s)") }
    for s in ["example.md", "foo.rs/path", "foo.rs:8080", "GitHub.com", "bbc.co.uk", "printer.local", "nas.lan/files", "пример.рф", "xn--e1afmkfd.xn--p1ai", "me@example.com", "example.com.", "README.md/x", "node.js:3000"] {
        #expect(Browser.url(from: s).absoluteString.hasPrefix("https://") && Browser.url(from: s).host() != "www.google.com", "\(s)")
    }
    for e in SearchEngine.allCases { #expect(e.url("c++ & c").query()?.hasSuffix("=c%2B%2B%20%26%20c") == true && e.suggestURL("c++")?.query()?.hasSuffix("=c%2B%2B") == true) }
}

@MainActor @Test func historyRanking() {
    let h = HistoryStore(path: ":memory:")
    let gh = URL(string: "https://github.com/")!, blog = URL(string: "https://blog.dev/github-tips")!
    h.record(blog, title: "Tips")
    h.record(blog, title: "Tips")
    h.record(gh, title: "GitHub")
    #expect(h.count == 2 && h.recent().first { $0.url == blog }?.count == 2)
    // Host-prefix match beats a more-visited substring match.
    #expect(h.search("git").map(\.url) == [gh, blog])
    #expect(h.search("zzz").isEmpty)
    h.record(URL(string: "https://ya.ru/")!, title: "Привет Мир")
    #expect(h.search("привет").count == 1) // Cyrillic is matched case-insensitively
    h.delete([gh])
    #expect(h.count == 2)
}

@MainActor @Test func sidebarSections() {
    let b = Browser(persist: false)
    let a = Tab(url: URL(string: "https://a.com")!, lazy: true)
    let c = Tab(url: URL(string: "https://c.com")!, lazy: true)
    b.add(a, select: false)
    b.add(c, select: false) // new tabs go to the top of Today
    #expect(b.today.map(\.id) == [c.id, a.id])

    // Drag a onto the pinned divider → pinned, home URL remembered.
    b.move(a.id, before: nil, kind: .pinned)
    #expect(b.pinned.map(\.id) == [a.id] && a.homeURL?.host() == "a.com")
    #expect(b.ordered.map(\.id) == [a.id, c.id])
    b.select(number: 9)
    #expect(b.selectedID == c.id)

    // Closing a pinned tab keeps it (unloaded); closing a Today tab removes it and can be reopened.
    b.close(a)
    #expect(b.pinned.count == 1 && !a.isLoaded)
    b.close(c)
    #expect(b.today.isEmpty)
    b.reopenClosed()
    #expect(b.today.first?.url?.host() == "c.com")

    // Stale Today tabs move to the archive; pinned ones never do.
    let stale = b.today[0]
    b.selectedID = a.id
    stale.lastActive = .distantPast
    a.lastActive = .distantPast
    b.archiveStale()
    #expect(b.today.isEmpty && b.pinned.count == 1 && b.archive.first?.url.host() == "c.com")
}

@MainActor @Test func splitAndPeek() {
    let b = Browser(persist: false)
    let a = Tab(url: URL(string: "https://a.com")!, lazy: true)
    let c = Tab(url: URL(string: "https://c.com")!, lazy: true)
    b.add(a, select: false)
    b.add(c, select: true)
    b.split(c, with: a)
    #expect(b.panes(a).map(\.id) == [c.id, a.id])
    #expect(b.sidebarRows(b.today).map(\.id) == [c.id]) // pair shows as one row

    // Clicking into the other pane makes it active; closing it falls back to its partner.
    b.focus(a)
    #expect(b.selectedID == a.id)
    b.close(a)
    #expect(b.selectedID == c.id && b.splits.isEmpty)

    b.openPeek(Tab(url: URL(string: "https://p.com")!))
    #expect(b.peek != nil && b.tabs.count == 1)
    b.expandPeek()
    #expect(b.peek == nil && b.tabs.count == 2 && b.selected?.url?.host() == "p.com")

    #expect(Tab.site(URL(string: "https://mail.google.com/x")) == Tab.site(URL(string: "https://accounts.google.com")))
    #expect(Tab.site(URL(string: "https://github.com")) != Tab.site(URL(string: "https://gitlab.com")))
}

@MainActor @Test func folders() {
    let b = Browser(persist: false)
    let a = Tab(url: URL(string: "https://a.com")!, lazy: true)
    b.add(a, select: false)
    let f = b.newFolder(with: a)
    #expect(a.kind == .pinned && a.folder == f && b.pinned(in: f).count == 1 && b.pinned(in: nil).isEmpty)
    b.move(a.id, before: nil, kind: .today) // unpinning leaves the folder
    #expect(a.folder == nil)
    b.move(a.id, before: nil, kind: .pinned, folder: f)
    b.deleteFolder(f) // tabs survive as loose pinned tabs
    #expect(b.folders.isEmpty && a.kind == .pinned && a.folder == nil)
}

@Test func boostScripts() {
    let s = Boost.scripts(host: "example.com", Boost(css: "body { color: \"red\" }", js: "return 1"))
    #expect(s.count == 2 && s[0].1 == .atDocumentStart && s[1].1 == .atDocumentEnd)
    #expect(s[0].0.contains(#"location.hostname.endsWith('.' + "example.com")"#))
    #expect(s[0].0.contains(#""body { color: \"red\" }""#)) // CSS is JSON-escaped, not spliced raw
    #expect(Boost.scripts(host: "x.com", Boost()).isEmpty)
    #expect(Browser.boostHost(URL(string: "https://www.github.com/a")) == "github.com")
}

@Test func addressBarParts() {
    #expect(AddressBar.parts(URL(string: "https://calendar.google.com/r/week")) == ("calendar.", "google.com"))
    #expect(AddressBar.parts(URL(string: "https://www.github.com/apple")) == ("", "github.com"))
    #expect(AddressBar.parts(URL(string: "http://127.0.0.1:3000/")) == ("", "127.0.0.1"))
    #expect(AddressBar.parts(URL(string: "http://localhost:3000/")) == ("", "localhost"))
    #expect(AddressBar.parts(URL(string: "https://www.bbc.co.uk/news")) == ("", "bbc.co.uk"))
    #expect(AddressBar.parts(URL(string: "https://news.bbc.co.uk/")) == ("news.", "bbc.co.uk"))
    #expect(AddressBar.parts(URL(string: "https://me.github.io/")) == ("", "me.github.io"))
    #expect(AddressBar.parts(URL(string: "https://почта.пример.рф/")) == ("почта.", "пример.рф"))
    #expect(AddressBar.parts(URL(string: "https://xn--e1afmkfd.xn--p1ai/")) == ("", "пример.рф"))
    #expect(AddressBar.parts(URL(string: "https://пример.com/")) == ("", "пример.com"))
    #expect(AddressBar.parts(URL(string: "https://p\u{430}ypal.com/")) == ("", "xn--pypal-4ve.com")) // one Cyrillic letter
    #expect(AddressBar.parts(URL(string: "https://xn--80ak6aa92e.com/")) == ("", "xn--80ak6aa92e.com")) // all Cyrillic, looks Latin
}

@Test func iconsDecode() throws {
    #expect(Icon.svg.count >= 34)
    for (name, svg) in Icon.svg { #expect(NSImage(data: Data(svg.utf8)) != nil, "icon \(name)") }
    // An icon that isn't there ends Blue.
    let code = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Sources/Samesame")
    for file in try FileManager.default.contentsOfDirectory(at: code, includingPropertiesForKeys: nil) where file.pathExtension == "swift" {
        for m in try String(contentsOf: file, encoding: .utf8).matches(of: /\bIcon(?:\.sized|\.image)?\("([a-z0-9-]+)"[,)]/) { #expect(Icon.svg[String(m.1)] != nil, "icon \(m.1) in \(file.lastPathComponent)") }
    }
}

@MainActor @Test func nothingSelectedHighlightsNothing() {
    let b = Browser(persist: false)
    let a = Tab(url: URL(string: "https://a.com")!, lazy: true)
    b.add(a, select: false)
    #expect(b.selectedID == nil && !b.isActive(a)) // was true: nil == nil
}

@MainActor @Test func idleTabsSleep() {
    let b = Browser(persist: false)
    let idle = Tab(url: URL(string: "about:blank")!), shown = Tab(url: URL(string: "about:blank")!)
    b.add(idle, select: false)
    b.add(shown, select: true)
    idle.lastActive = .distantPast
    shown.lastActive = .distantPast
    b.sleepIdleTabs()
    #expect(!idle.isLoaded && idle.url != nil) // page dropped, tab kept
    #expect(shown.isLoaded) // the visible tab never sleeps
}

@Test func searchEngines() {
    #expect(SearchEngine.yandex.url("swift ui").absoluteString == "https://yandex.ru/search/?text=swift%20ui")
    #expect(SearchEngine.duckduckgo.url("a").absoluteString == "https://duckduckgo.com/?q=a")
    #expect(Prefs.archiveAfter == 12 * 3600 && Prefs.sleepAfter == 10 * 60 && Prefs.asksWhereToSave) // defaults
}

@MainActor @Test func neverMeansNever() {
    let b = Browser(persist: false)
    let t = Tab(url: URL(string: "about:blank")!)
    b.add(t, select: false)
    t.lastActive = .distantPast
    b.sleepIdleTabs(after: nil)
    b.archiveStale(after: nil)
    #expect(t.isLoaded && b.today.count == 1)
}

@MainActor @Test func privateTabsLeaveNoTrace() {
    let b = Browser(persist: false)
    let normal = Tab(url: URL(string: "https://a.com")!, lazy: true)
    let secret = Tab(url: URL(string: "https://secret.com")!, lazy: true, isPrivate: true)
    b.add(normal, select: false)
    b.add(secret, select: true)
    b.didVisit(secret)
    #expect(b.historyStore.count == 0) // not recorded
    b.setKind(secret, .pinned)
    #expect(secret.kind == .today) // can't be pinned (pinned tabs are saved)
    #expect(secret.sibling(nil).isPrivate) // links and popups stay private
    b.close(secret)
    b.reopenClosed()
    #expect(!b.tabs.contains { $0.url?.host() == "secret.com" }) // not in the reopen stack
}

@MainActor @Test func profilesInherit() {
    let b = Browser(persist: false)
    b.addProfile()
    let work = b.profiles[0].id
    let t = Tab(url: URL(string: "https://a.com")!, lazy: true, profile: work)
    b.add(t, select: true)
    b.newTab()
    #expect(b.newTabProfile == work && !b.newTabPrivate) // ⌘T inherits the current tab's profile
    #expect(t.sibling(nil).profile == work)
    b.deleteProfile(work)
    #expect(b.profiles.isEmpty && !b.tabs.contains { $0.profile == work })
}

@MainActor @Test func importMerges() throws {
    // Chromium Bookmarks file → folders by top-level bar folder, loose items under "<Browser> Bookmarks".
    let json = #"{"roots":{"bookmark_bar":{"children":[{"type":"url","name":"A","url":"https://a.com/"},{"type":"folder","name":"Work","children":[{"type":"folder","name":"Deep","children":[{"type":"url","name":"B","url":"https://b.com/"}]}]}]},"other":{"children":[]}}}"#
    let file = FileManager.default.temporaryDirectory.appending(path: "bm-\(UUID()).json")
    try Data(json.utf8).write(to: file)
    let marks = try Importer.chromiumBookmarks(file, browser: "Chrome")
    #expect(marks.map(\.folder) == ["Chrome Bookmarks", "Work"]) // nested "Deep" flattened into "Work"

    let b = Browser(persist: false)
    #expect(b.importBookmarks(marks) == 2)
    #expect(b.importBookmarks(marks) == 0) // already bookmarked → skipped
    #expect(b.bookmarks.count == 2 && b.pinned.isEmpty && b.folders.isEmpty) // bookmarks stay out of the sidebar
    #expect(b.suggestions(for: "a.com").contains { $0.title.hasPrefix("★") })

    let old = Date(timeIntervalSince1970: 0), new = Date()
    b.importHistory([Visit(url: URL(string: "https://a.com/")!, title: "A", count: 3, last: old)])
    #expect(b.importHistory([Visit(url: URL(string: "https://a.com/")!, title: "A", count: 2, last: new)]) == 0)
    let merged = b.historyStore.recent().first
    #expect(merged?.count == 5 && abs((merged?.last ?? .distantPast).timeIntervalSince(new)) < 0.001)
    #expect(Importer.Epoch.chromium.date(13_000_000_000_000_000).timeIntervalSince1970.rounded() == 1_355_526_400)
}

@MainActor @Test func historyIsATab() {
    let b = Browser(persist: false)
    b.openHistory()
    b.newTab()
    b.openHistory() // reused
    #expect(b.tabs.count == 1 && b.selected?.url == Tab.historyURL && b.selected?.isLoaded == false)
}

@MainActor @Test func closingPinnedFromRowRemovesIt() {
    let b = Browser(persist: false)
    let a = Tab(url: URL(string: "https://a.com")!, lazy: true)
    b.add(a, select: true)
    b.setKind(a, .pinned)
    b.close(a) // ⌘W: unload only, stays pinned
    #expect(b.pinned.count == 1)
    b.close(a, remove: true) // row × / menu "Close": gone
    #expect(b.pinned.isEmpty && b.tabs.isEmpty)
}

@MainActor @Test func recentTabsCycle() {
    let b = Browser(persist: false)
    let a = Tab(url: URL(string: "https://a.com")!, lazy: true), c = Tab(url: URL(string: "https://c.com")!, lazy: true),
        d = Tab(url: URL(string: "https://d.com")!, lazy: true)
    for t in [a, c, d] { b.add(t, select: true) } // used a, then c, then d
    b.cycleRecent(1) // ⌃Tab once → the previous one (c)
    #expect(b.selectedID == c.id)
    b.cycleRecent(1) // still holding ⌃ → one further back (a)
    #expect(b.selectedID == a.id)
    b.endRecentCycle() // release ⌃: a is now the most recent
    b.cycleRecent(1)
    #expect(b.selectedID == d.id) // d was used just before a
}

@MainActor @Test func renameAndQR() {
    let t = Tab(url: URL(string: "https://a.com")!, title: "Page", lazy: true)
    t.customTitle = "My page"
    #expect(t.displayTitle == "My page")
    t.customTitle = nil
    #expect(t.displayTitle == "Page")
    #expect(QRCodeView.image("https://example.com") != nil)
}

@MainActor @Test func chromeWebStoreIDs() {
    #expect(Extensions.storeID(URL(string: "https://chromewebstore.google.com/detail/dark-reader/eimadpbcbfnmbkopoojfekhnkhdbieeh")) == "eimadpbcbfnmbkopoojfekhnkhdbieeh")
    #expect(Extensions.storeID(URL(string: "https://chromewebstore.google.com/category/extensions")) == nil)
    #expect(Extensions.storeID(URL(string: "https://example.com/detail/x/eimadpbcbfnmbkopoojfekhnkhdbieeh")) == nil)
}

@Test func siteSearchShortcuts() {
    #expect(Browser.url(from: "yt lo-fi beats").absoluteString == "https://www.youtube.com/results?search_query=lo-fi%20beats")
    #expect(Browser.url(from: "gh a&b").absoluteString == "https://github.com/search?q=a%26b")
    #expect(Browser.url(from: "yt").host()?.contains("youtube") != true) // a bare keyword is a normal search
}

@MainActor @Test func passwordCSV() {
    let rows = Passwords.csv("name,url,username,password\r\nGitHub,https://github.com/login,me,\"p,a\"\"ss\"\r\nX,https://x.com,\"multi\nline\",x1\n")
    #expect(rows.count == 3)
    #expect(rows[1] == ["GitHub", "https://github.com/login", "me", "p,a\"ss"])
    #expect(rows[2] == ["X", "https://x.com", "multi\nline", "x1"])
}

@MainActor @Test func commandBarActions() {
    let b = Browser(persist: false)
    b.commandBar = .newTab
    #expect(CommandBar.actions(b, matching: "read").map(\.title) == ["Reader", "Read Aloud"])
    #expect(CommandBar.actions(b, matching: "r").isEmpty) // one letter is still a URL/search
    b.commandBar = .edit
    #expect(CommandBar.actions(b, matching: "read").isEmpty) // editing the URL: no commands
    #expect(CommandBar.commands(b, matching: "").count > 20) // Tab: all of them, there too
    #expect(CommandBar.commands(b, matching: "read").map(\.title) == ["Reader", "Read Aloud"])
    let page = Suggestion(url: URL(string: "https://www.a.example/b%20c/d?token=1")!, title: "A")
    #expect(CommandRow.address(page) == "a.example/b c/d")
    #expect(CommandRow.address(Suggestion(url: URL(string: "samesame://settings")!, title: "Settings")) == nil)
    #expect(CommandRow.fill("D4F0FF") == CommandRow.fill("") && CommandRow.fill("1E4636") != CommandRow.fill(""))
}

@MainActor @Test func nestedFolders() {
    let b = Browser(persist: false)
    let outer = b.newFolder()
    let inner = b.newFolder(in: outer)
    let t = Tab(url: URL(string: "https://a.com")!, title: "A", lazy: true)
    b.add(t, select: true)
    b.move(t.id, before: nil, kind: .pinned, folder: inner)
    #expect(b.subfolders(of: nil).map(\.id) == [outer])
    #expect(b.folder(outer, holds: t.id))
    b.deleteFolder(inner) // its tab moves up into outer
    #expect(t.folder == outer)
    #expect(b.subfolders(of: outer).isEmpty)
}

@MainActor @Test func apiToolsAreValidJSON() throws {
    let data = try JSONSerialization.data(withJSONObject: ClaudeAPI.tools)
    let tools = try #require(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
    #expect(tools.count == CLI.innerTools.count) // no `task` for the in-app agent
    let type = try #require(tools.first { $0["name"] as? String == "type" })
    let schema = try #require(type["input_schema"] as? [String: Any])
    let props = try #require(schema["properties"] as? [String: [String: String]])
    #expect(props["submit"]?["type"] == "boolean")
    #expect(props["tab"]?["type"] == "integer")
    #expect(schema["required"] as? [String] == ["ref", "text"])
}

/// In the serialized suite: it sets the shared agent settings and `Agent.browser`.
extension AgentReachTests {
    @Test func acpAgentPermissions() async throws {
        // Under the one name Blue starts, and in the home folder like the real one: its sandbox can't read shared temporary files.
        let dir = URL.cachesDirectory.appending(path: "blue-test-\(UUID())"), script = dir.appending(path: "commandcode").path
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: URL(filePath: #filePath).deletingLastPathComponent().appending(path: "fake-acp.py"), to: URL(filePath: script))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script)
        defer { try? FileManager.default.removeItem(at: dir) }
        UserDefaults.standard.set("acp", forKey: ChatSession.backendKey)
        UserDefaults.standard.set("'\(script)'", forKey: ChatSession.acpCommandKey)
        defer {
            UserDefaults.standard.removeObject(forKey: ChatSession.backendKey)
            UserDefaults.standard.removeObject(forKey: ChatSession.acpCommandKey)
        }
        let chat = ChatSession()
        chat.send("hello", tab: nil)
        // Blue's tools pass (they ask the user themselves, in the window); the agent's own shell → refused.
        for _ in 0..<100 where chat.running { try await Task.sleep(for: .milliseconds(50)) }
        #expect(chat.items.filter { $0.role == .assistant }.map(\.text) == ["hi ", "yes yes no"])
        #expect(chat.items.filter { $0.role == .tool }.map(\.text) == ["Looking at the open tabs", "Clicking", "shell"])
        #expect(ChatBlock.group(chat.items).count == 4) // question, "hi", three steps as one, answer
        // Its models are remembered, the picked one is set on the session, and a new agent gets the conversation as text.
        #expect(ACPAgent.models(ChatSession.acpCommand).map(\.name) == ["Small", "Big"])
        chat.choose(AgentChoice(backend: "acp", command: ChatSession.acpCommand, model: "big"))
        let saved = chat.saved
        chat.open(saved)
        chat.send("more", tab: nil)
        for _ in 0..<100 where chat.running { try await Task.sleep(for: .milliseconds(50)) }
        #expect(chat.items.count == 12 && chat.id == saved.id)
        chat.send("report", tab: nil)
        for _ in 0..<100 where chat.running { try await Task.sleep(for: .milliseconds(50)) }
        let report = try #require(chat.items.last?.text)
        #expect(report.contains("model=big") && report.contains("User: hello") && !report.contains("twice"))
        chat.reset()

        // Tasks: a chat left while it works goes on in the list, is saved as done, and opens again where it was.
        let b = Browser(persist: false)
        Agent.browser = b
        b.adopt(b.chat)
        let first = b.chat
        first.send("hello", tab: nil)
        #expect(b.listedTasks.map(\.key) == [first.key]) // out of sight: listed even before it's left
        b.newChat()
        #expect(b.chat !== first && first.running && b.tasks.map(\.key) == [first.key])
        guard case .working = first.state(b) else { Issue.record("should be working"); return }
        for _ in 0..<100 where first.running { try await Task.sleep(for: .milliseconds(50)) }
        #expect(first.unseen && first.state(b) == .done("yes yes no"))
        let empty = b.chat
        b.openChat(first.saved) // from the history: the live one, not a copy
        #expect(b.chat === first && !first.unseen && b.tasks.count == 1 && !b.tasks.contains { $0 === empty })

        var steps: [String] = []
        let answer = try await Agent.task("hello", session: nil) { steps.append($0) }
        #expect(answer.contains("yes yes no") && steps.first == "session \(b.tasks[0].key)" && b.tasks.count == 2)
        #expect(try await Agent.gated("session_list", [:]).0.hasPrefix("\(b.tasks[0].key) done — hello"))
        _ = try await Agent.task("more", session: b.tasks[0].key) { _ in }
        #expect(b.tasks.count == 2)
        await #expect(throws: AgentError.self) { try await Agent.task("more", session: "nope") { _ in } }

        b.tidyTasks(now: .now + 700) // the process rests, the conversation doesn't end
        _ = try await Agent.task("report", session: b.tasks[0].key) { _ in }
        #expect(b.tasks[0].items.last?.text.hasSuffix("twice") == true) // a new process, told the conversation so far
        b.tidyTasks(now: .now + 7300)
        #expect(b.tasks.isEmpty)
        for key in ["acpModels", "acpModel", "acpDefaultModel"] { UserDefaults.standard.removeObject(forKey: key) }
    }
}

@MainActor @Test func agentTabsAndStableNumbers() {
    let restored = Tab(url: URL(string: "https://a.com")!, lazy: true, num: 500)
    #expect(restored.num == 500)
    let next = Tab(url: URL(string: "https://b.com")!, lazy: true)
    #expect(next.num == 501) // new tabs never reuse a restored number
    let b = Browser(persist: false)
    let mine = Tab(url: URL(string: "https://c.com")!, lazy: true)
    mine.agent = true
    b.add(mine, select: false)
    #expect(b.agentTabs.map(\.id) == [mine.id])
    #expect(!b.today.contains { $0.id == mine.id })
    #expect("Отправить сообщение".range(of: Agent.riskyWords, options: [.regularExpression, .caseInsensitive]) != nil)
    #expect("Search".range(of: Agent.riskyWords, options: [.regularExpression, .caseInsensitive]) == nil)
}

@Test func codexSetupBlockIsReplaced() {
    let config = "model = \"x\"\n\n[mcp_servers.bluetooth]\ncommand = \"b\"\n\n[mcp_servers.blue]\ncommand = \"/old\"\nargs = [\"mcp\"]\n\n[mcp_servers.other]\ncommand = \"o\"\n"
    let stripped = Setup.stripCodexBlock(config)
    #expect(!stripped.contains("/old") && stripped.contains("[mcp_servers.bluetooth]"))
    #expect(stripped.contains("[mcp_servers.other]") && stripped.contains("model = \"x\""))
}

/// Plain http pages open: without this macOS refuses them all.
@Test func plainHttpIsAllowed() throws {
    let file = URL(filePath: #filePath).appending(path: "../../../Resources/Info.plist").standardizedFileURL
    let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil) as? [String: Any]
    #expect((plist?["NSAppTransportSecurity"] as? [String: Any])?["NSAllowsArbitraryLoadsInWebContent"] as? Bool == true)
}

@Test func signInsSurviveTheImport() throws {
    let file = FileManager.default.temporaryDirectory.appending(path: "ck-\(UUID()).db")
    defer { try? FileManager.default.removeItem(at: file) }
    var db: OpaquePointer?
    #expect(sqlite3_open(file.path, &db) == SQLITE_OK)
    let made = sqlite3_exec(db, """
        CREATE TABLE meta(key, value); INSERT INTO meta VALUES('version', '24');
        CREATE TABLE cookies(host_key, name, value, encrypted_value, path, expires_utc, is_secure, is_httponly, samesite, top_frame_site_key);
        INSERT INTO cookies VALUES
          ('a.com', 'session', 'mine', x'', '/', 0, 1, 1, 1, ''),
          ('a.com', 'session', 'framed', x'', '/', 0, 1, 1, 0, 'https://other.com'),
          ('.b.com', 'sid', 'own part', x'', '/', 0, 1, 1, 0, 'https://b.com'),
          ('.b.com', 'sid', 'plain', x'', '/', 0, 1, 1, 0, ''),
          ('c.com', 'old', 'x', x'', '/', 13000000000000000, 1, 1, 0, '');
        """, nil, nil, nil)
    sqlite3_close(db)
    #expect(made == SQLITE_OK)
    let got = try Importer.chromiumCookies(file, key: Data(count: 16))
    #expect(got.map(\.value) == ["own part", "mine", "plain"] || got.map(\.value) == ["own part", "plain", "mine"])
    #expect(got.allSatisfy { ($0.expires ?? .distantPast) > .now && $0.http?.isSessionOnly == false })
}

@Test func chromiumDecryptsPasswordsAndCookies() {
    // openssl kdf PBKDF2(SHA1, "peanuts", "saltysalt", 1003) / aes-128-cbc, iv = 16 spaces
    let key = Importer.chromiumKey(Data("peanuts".utf8))
    #expect(key.map { String(format: "%02x", $0) }.joined() == "d9a09d499b4e1b7461f28e67972c6dbd")
    let cipher = Data([0x72, 0x18, 0xb8, 0xec, 0x87, 0x74, 0xbc, 0xaa, 0xd0, 0xe8, 0x30, 0x5f, 0x7a, 0x6c, 0xf9, 0x65])
    #expect(Importer.chromiumDecrypt(Data("v10".utf8) + cipher, key: key) == Data("hunter2".utf8))
    #expect(Importer.chromiumDecrypt(Data("plain".utf8), key: key) == Data("plain".utf8))
    let c = Importer.Cookie(domain: ".example.com", name: "sid", value: "1", path: "/", expires: .distantFuture,
                            secure: true, httpOnly: true, sameSite: 1).http
    #expect(c?.isSecure == true && c?.isHTTPOnly == true && c?.sameSitePolicy == .sameSiteLax)
}

/// GitHub's black mark turns white on a dark window; a picture with its own background stays; an empty one is none.
@Test func iconsLostOnTheirBackground() throws {
    func icon(_ size: Int, _ draw: (NSRect) -> Void) throws -> Data {
        let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        draw(NSRect(x: 0, y: 0, width: size, height: size))
        NSGraphicsContext.restoreGraphicsState()
        return try #require(rep.representation(using: .png, properties: [:]))
    }
    func circle(_ color: NSColor, on back: NSColor? = nil) throws -> (Favicons.Tone?, Int)? {
        Favicons.look(at: try icon(64) { r in back?.setFill(); if back != nil { r.fill() }; color.setFill(); NSBezierPath(ovalIn: r).fill() })
    }
    #expect(try circle(.black)?.0 == .dark)
    #expect(try circle(.white)?.0 == .light)
    #expect(try circle(.red)?.0 == nil)
    #expect(try circle(.black, on: .black)?.0 == nil)
    #expect(try circle(.black)?.1 == 64)
    #expect(try Favicons.look(at: icon(16) { _ in }) == nil)
    #expect(Favicons.look(at: Data("<html>".utf8)) == nil)
}

@Test func faviconLinksFromPage() {
    let html = #"<head><link rel="mask-icon" href="/m.svg"><link href="/favicon.png" rel="shortcut icon"><link rel='apple-touch-icon' href='//cdn.x.com/t.png?a=1&amp;b=2'><link rel=stylesheet href=/s.css></head>"#
    #expect(Favicons.iconLinks(in: html, base: URL(string: "https://calendar.google.com/calendar/")!).map(\.absoluteString)
            == ["https://calendar.google.com/favicon.png", "https://cdn.x.com/t.png?a=1&b=2"])
}

@Test func tidyTabTitles() {
    #expect(Tab.tidy("The future of game development - YouTube", host: "www.youtube.com") == "The future of game development")
    #expect(Tab.tidy("GitHub - dittofeed/dittofeed: Open-source customer engagement", host: "github.com") == "dittofeed/dittofeed: Open-source customer engagement")
    #expect(Tab.tidy("budget - Google Drive", host: "drive.google.com") == "budget")
    #expect(Tab.tidy("(9+) Team Content | Board", host: "app.notion.com") == "(9+) Team Content | Board") // "Board" isn't the site
    #expect(Tab.tidy("YouTube", host: "youtube.com") == "YouTube")
}

@Test func captureComposition() throws {
    func solid(_ w: Int, _ h: Int, _ gray: CGFloat) -> CGImage {
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(CGColor(gray: gray, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        return c.makeImage()!
    }
    func red(_ i: CGImage, _ x: Int, _ y: Int) -> CGFloat { NSBitmapImageRep(cgImage: i).colorAt(x: x, y: y)!.redComponent }
    let shot = solid(914, 120, 1), blue = CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)
    // A 457×60pt block at 2x gets 24pt margins (1010 × 216).
    let auto = try #require(Capture.compose(shot, scale: 2, secrets: [], color: blue, picture: nil, ratio: nil))
    #expect(auto.width == 1010 && auto.height == 216)
    let square = try #require(Capture.compose(shot, scale: 2, secrets: [], color: blue, picture: nil, ratio: 1))
    #expect(square.width == 1010 && square.height == 1010) // only adds backdrop, never crops
    // No backdrop = just the shot; a secret in its top-left quarter is painted over, the rest stays.
    let bare = try #require(Capture.compose(shot, scale: 2, secrets: [CGRect(x: 0, y: 0, width: 0.25, height: 0.25)], color: nil, picture: nil, ratio: nil))
    #expect(bare.width == 914 && bare.height == 120)
    #expect(red(bare, 20, 10) < 0.7 && red(bare, 20, 110) > 0.95 && red(bare, 800, 10) > 0.95)
}

@MainActor @Test func readyMadeBoosts() throws {
    let old = try JSONDecoder().decode(Boost.self, from: Data(#"{"css":"a{}","js":"","enabled":false}"#.utf8)) // saved before `ideas`
    #expect(old.ideas == nil && old.activeCSS.isEmpty)
    #expect(BoostIdea.for("m.youtube.com").count == BoostIdea.for("youtube.com").count && BoostIdea.for("notyoutube.com").isEmpty)
    let b = Browser(persist: false)
    b.setBoost(Boost(css: "h1{}", enabled: false, ideas: ["yt-grid": true, "yt-wide": false]), for: "youtube.com")
    let css = b.boosts["youtube.com"]!.activeCSS
    #expect(css.contains("items-per-row") && !css.contains("#secondary") && !css.contains("h1{}")) // each has its own switch
    b.setBoost(nil, for: "youtube.com") // deleting your own keeps the ready-made ones
    #expect(b.boosts["youtube.com"]?.ideas?["yt-grid"] == true && b.boosts["youtube.com"]?.css == "")
    b.setBoost(Boost(), for: "youtube.com")
    #expect(b.boosts["youtube.com"] == nil)
}

@MainActor @Test func pagesRunAtScreenRate() throws {
    let p = WKPreferences(), key = "PreferPageRenderingUpdatesNear60FPSEnabled"
    let all = try #require(WKPreferences.perform(NSSelectorFromString("_features"))?.takeUnretainedValue() as? [NSObject])
    let cap = try #require(all.first { $0.value(forKey: "key") as? String == key }) // fails when WebKit renames it
    typealias Getter = @convention(c) (NSObject, Selector, NSObject) -> Bool
    let get = NSSelectorFromString("_isEnabledForFeature:")
    func capped() -> Bool { unsafeBitCast(p.method(for: get), to: Getter.self)(p, get, cap) }
    #expect(capped())
    Web.uncapFrames(p)
    #expect(!capped())
    Web.uncapFrames(p, false)
    #expect(capped())
}

/// The app was renamed; what it stores was not. If one of these changes, everyone's tabs, sign-ins or passwords vanish.
@MainActor @Test func renamingKeepsTheData() throws {
    #expect(Browser.dir.path.hasSuffix("Application Support/Samesame") && Sock.path.contains("/Samesame/"))
    #expect(Tab.historyURL.scheme == "samesame" && Tab(url: Tab.historyURL, lazy: true).isInternal)
    let info = try #require(NSDictionary(contentsOf: URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Resources/Info.plist")))
    #expect(info["CFBundleIdentifier"] as? String == "app.samesame.browser" && info["CFBundleName"] as? String == "Blue")
}

/// Without this WebKit silently drops Download Image of the page's menu.
@MainActor @Test func menuDownloadsAreTaken() {
    #expect(Tab(url: URL(string: "https://a.com")!, lazy: true).responds(to: NSSelectorFromString("_webView:contextMenuDidCreateDownload:")))
}

@MainActor @Test func chatHistoryAndMarkdown() throws {
    let file = FileManager.default.temporaryDirectory.appending(path: "chats-\(UUID()).json")
    defer { try? FileManager.default.removeItem(at: file) }
    var ids: [UUID] = []
    for n in 0..<(ChatHistory.keep + 3) {
        let c = ChatHistory.Chat(id: UUID(), date: .now + Double(n), items: [.init(role: .user, text: "q\(n)")])
        ids.append(c.id)
        ChatHistory.save(c, to: file)
    }
    #expect(ChatHistory.all(file).count == ChatHistory.keep && ChatHistory.all(file).first?.title == "q\(ChatHistory.keep + 2)")
    ChatHistory.delete(ids.last!, in: file)
    #expect(ChatHistory.all(file).first?.id == ids[ids.count - 2])

    let md = ChatText.parts("# Title\nOne *two*\n\n- a\n  - b\n2. c\n```swift\nlet x = 1\n# not a title\n```\nend")
    #expect(md == [.heading("Title"), .text("One *two*"), .bullet("•", 0, "a"), .bullet("•", 1, "b"), .bullet("2.", 0, "c"), .code("let x = 1\n# not a title"), .text("end")])
    #expect(ChatText.parts("```\nstill streaming") == [.code("still streaming")])
}

/// The sidebar's words read on every look, top to bottom: 4.5:1, the least for small text.
@MainActor @Test func sidebarWordsRead() {
    typealias RGB = Paint.RGB
    func lay(_ ink: RGB, _ share: Double, on ground: RGB) -> RGB { ink * share + ground * (1 - share) }
    func light(_ c: RGB) -> Double {
        func part(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * part(c.x) + 0.7152 * part(c.y) + 0.0722 * part(c.z)
    }
    func contrast(_ a: RGB, _ b: RGB) -> Double { (max(light(a), light(b)) + 0.05) / (min(light(a), light(b)) + 0.05) }
    let white = RGB(1, 1, 1)
    for app in [ColorScheme.light, .dark] {
        for p in Paint.presets where !p.paint.isGlass {
            let dark = p.paint.scheme(app) == .dark, own = p.paint.ink, ink = own?.words ?? (dark ? white : RGB(0, 0, 0))
            let system = own == nil ? 0.85 : 1 // how much of white or black is in `.primary`; an ink is whole
            var grounds = p.paint.shown(dark: app == .dark)
            if let name = p.paint.material {
                // The material, averaged over 8 points: about a letter.
                Material.folder = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Resources/themes")
                let (w, h) = (200, 125), picture = Material.image(name, small: false)
                #expect(picture != nil, "\(name)")
                let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
                c.interpolationQuality = .high
                if let picture { c.draw(picture, in: CGRect(x: 0, y: 0, width: w, height: h)) }
                let px = c.data!.assumingMemoryBound(to: UInt8.self)
                grounds = (0..<w * h).map { i in
                    lay(RGB(Double(px[i * 4]), Double(px[i * 4 + 1]), Double(px[i * 4 + 2])) / 255, p.paint.share, on: Paint.base(dark: app == .dark))
                }
                grounds.sort { light($0) < light($1) }
                grounds = [grounds[0], grounds.last!] // the darkest and the lightest
            }
            for ground in grounds {
                let chip = lay(white, SidebarChip.lit(dark: dark, ink: own != nil), on: ground)
                #expect(contrast(own?.lesser ?? lay(ink, Muted.share, on: ground), ground) >= 4.5, "\(p.name), \(app): a folder")
                #expect(contrast(lay(ink, system, on: chip), chip) >= 4.5, "\(p.name), \(app): the open tab")
            }
        }
    }
}

@Test func windowPaint() {
    // Blue at full strength is the color itself, #002FA7, and gets white text even in the light theme.
    let blue = Paint.presets.first { $0.name == "Blue" }!.paint
    let shown = blue.shown(dark: false)[0]
    #expect(shown == Paint.rgb("002FA7") && Color(red: shown.x, green: shown.y, blue: shown.z).hex == "002FA7")
    #expect(blue.scheme(.light) == .dark)
    #expect(Paint(color: "F1EBDF", strength: 1).scheme(.dark) == .light)
    #expect(Paint().scheme(.dark) == .dark && Paint().shown(dark: true).isEmpty)
    #expect(abs(Paint(color: "D4F0FF").share - 0.15) < 0.001) // the look before there was a full scale
    #expect(Paint(color: "junk!!").shown(dark: false).isEmpty)
}

@MainActor @Test func severalWindows() throws {
    let main = Browser(persist: false)
    func tab(_ name: String, _ kind: TabKind = .today, in b: Browser) -> Samesame.Tab {
        let t = Tab(url: URL(string: "https://\(name).example"), title: name, lazy: true)
        t.kind = kind
        b.add(t, select: false)
        return t
    }
    let pinned = tab("pinned", .pinned, in: main), one = tab("one", in: main), two = tab("two", in: main)
    main.selectedID = two.id
    main.newWindow()
    let b = try #require(main.store.windows.last)
    #expect(b !== main && main.store.front === b && b.commandBar == .newTab)
    let mine = tab("mine", in: b)
    b.selectedID = mine.id
    #expect(b.today.map(\.title) == ["mine"] && main.today.map(\.title) == ["two", "one"] && b.pinned.map(\.id) == [pinned.id])

    // A page is on screen once: picked elsewhere, its window comes forward and this one stays where it is.
    b.selectedID = pinned.id
    main.selectedID = pinned.id
    #expect(main.selectedID == two.id && b.selectedID == pinned.id && pinned.browser === b)
    b.selectedID = one.id // the other window's own tab
    #expect(b.selectedID == pinned.id && main.selectedID == one.id)
    #expect(!main.here.contains { $0.id == pinned.id } && !main.splitCandidates.contains { $0.id == mine.id })

    // Moving the page on screen leaves its window on another one.
    two.loadIfNeeded()
    b.move(one.id, before: nil, kind: .today)
    #expect(one.windowID == b.id && main.selectedID == two.id)
    // Closed from the other window's sidebar.
    main.close(pinned, remove: true)
    #expect(b.selectedID != pinned.id && !b.tabs.contains { $0.id == pinned.id })

    main.sleepIdleTabs(now: .now + 1e6, after: 60)
    #expect(two.isLoaded) // on screen there

    // A window that goes takes its tabs to the archive; ⇧⌘T brings them back into the one left.
    let agent = tab("agent", in: b)
    agent.agent = true
    let count = b.today.count
    b.windowClosed()
    #expect(main.store.windows.count == 1 && main.store.front === main && main.today.map(\.id) == [two.id])
    #expect(main.archive.count == count && main.agentTabs.map(\.id) == [agent.id] && agent.browser === main)
    main.reopenClosed()
    #expect(main.today.count == 2 && main.selected?.windowID == nil)

    main.newWindow(with: two)
    #expect(main.store.front.selectedID == two.id && main.selectedID != two.id && main.store.windows.count == 2)
}
