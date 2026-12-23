import AppKit
import SwiftUI
import Testing
@testable import Samesame

@Test func sums() {
    for (s, v) in ["18*1.2": 21.6, "2+3*4": 14, "(2+3)*4": 20, "-2^2": -4, "2^3^2": 512, "200*15%": 30, "1,5 + 1,5": 3, "7÷2": 3.5, "10-2-3": 5, "1,000*2": 2000, "1,234.5+1": 1235.5, "0,125*8": 1] {
        #expect(abs((Answers.calculate(s) ?? .nan) - v) < 1e-9, "\(s)")
    }
    for s in ["", "5", "-5", "a+b", "github.com", "1/0", "(1+2", "1+", "192.168.0.1", "c++", "2026"] { #expect(Answers.calculate(s) == nil, "\(s)") }
    #expect(Answers.for("1000*1234.5").first?.copied == "1234500")
}

@Test func topResult() {
    #expect(SearchEngine.topResult(" a&b ")?.query() == "q=!ducky%20a%26b" && SearchEngine.topResult("  ") == nil)
}

@Test func emojiByName() {
    #expect(Answers.for(":fire").first?.copied == "🔥")
    #expect(Answers.for(":red heart").first?.copied == "❤️" || Answers.for(":heavy black heart").first?.copied == "❤️")
    #expect(Answers.for(":").isEmpty && Answers.for(":zzzz").isEmpty)
}

@MainActor @Test func everyCommandHasKeysThatWork() {
    var seen: [String: Command] = [:]
    for c in Command.allCases where !c.standard.isEmpty {
        #expect(seen.updateValue(c, forKey: c.standard) == nil, "\(c) and \(String(describing: seen[c.standard])) share \(c.standard)")
        #expect(Keys.shortcut(c.standard) != nil, "\(c)")
        #expect(Keys.carbon(c.standard) != nil, "\(c)")
        #expect(!Shortcuts.taken.contains(c.standard))
    }
    #expect(Keys.shortcut("⇧⌘T") == KeyboardShortcut("t", modifiers: [.command, .shift]))
    #expect(Keys.shortcut("⌃⇥") == KeyboardShortcut(.tab, modifiers: .control))
    #expect(Keys.shortcut("") == nil && Keys.carbon("") == nil)
    #expect(Keys.shortcut("⌘F5") != nil && Keys.carbon("F5")?.mods == 0)
}

@MainActor @Test func pressedKeysAreWrittenInLatin() throws {
    func press(_ code: UInt16, _ chars: String, _ flags: NSEvent.ModifierFlags) throws -> String? {
        Keys.written(try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                                                   characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)))
    }
    #expect(try press(17, "е", [.command, .shift]) == "⇧⌘T") // the T key on a Russian layout
    #expect(try press(17, "t", []) == nil) // a plain letter is for typing
    #expect(try press(125, "\u{F701}", [.command, .option, .function, .numericPad]) == "⌥⌘↓")
    #expect(try press(96, "\u{F708}", [.function]) == "F5")
}

@MainActor @Test func changedShortcuts() {
    let s = Shortcuts.shared
    defer { s.resetAll() }
    s.set(.duplicateTab, "⌥⌘D")
    #expect(s[.duplicateTab] == "⌥⌘D" && s.owner(of: "⌥⌘D", besides: .newTab) == .duplicateTab)
    s.set(.capture, "")
    #expect(s.tip(.capture) == "Capture")
    s.set(.capture, nil)
    #expect(s.tip(.capture) == "Capture, ⇧⌘2" && s.custom.count == 1)
    s.set(.duplicateTab, Command.duplicateTab.standard)
    #expect(s.custom.isEmpty)
}

@Test func bookmarksThroughAFile() {
    let marks = [Importer.Bookmark(folder: "Work & Co", title: "A <b> \"q\"", url: URL(string: "https://a.example/?x=1&y=2")!),
                 Importer.Bookmark(folder: "Работа", title: "Страница", url: URL(string: "https://b.example/")!)]
    #expect(Importer.bookmarks(html: Importer.html(marks)) == marks)
    let chrome = """
        <DL><p>
            <DT><H3 ADD_DATE="1" PERSONAL_TOOLBAR_FOLDER="true">Bookmarks Bar</H3>
            <DL><p>
                <DT><A HREF="https://one.example/" ICON="data:image/png;base64,AA==">One</A>
                <DT><H3>Inner</H3>
                <DL><p><DT><A HREF="https://two.example/">Two</A></DL><p>
                <DT><A HREF="javascript:alert(1)">No</A>
                <DT><A HREF="https://three.example/">Three</A>
            </DL><p>
        </DL><p>
        """
    #expect(Importer.bookmarks(html: chrome).map { $0.folder + "/" + $0.title } == ["Bookmarks Bar/One", "Inner/Two", "Bookmarks Bar/Three"])
}

@MainActor @Test func passwordCheckup() {
    typealias L = Passwords.Login
    #expect(Passwords.isWeak("qwerty") && Passwords.isWeak("aaaaaaaaaaaaaaaa") && Passwords.isWeak("password1"))
    #expect(!Passwords.isWeak("Tr4v-elling") && !Passwords.isWeak("correct horse battery staple"))
    let t = Passwords.troubles([(L(host: "a.com", user: "x"), "Str0ng-and-long"), (L(host: "b.com", user: "x"), "Str0ng-and-long"),
                                (L(host: "mail.c.com", user: "x"), "An0ther-long-one"), (L(host: "c.com", user: "x"), "An0ther-long-one"), (L(host: "d.com", user: "x"), "12345")])
    #expect(t[L(host: "a.com", user: "x")] == .reused && t[L(host: "b.com", user: "x")] == .reused)
    #expect(t[L(host: "c.com", user: "x")] == nil) // one site's two addresses
    #expect(t[L(host: "d.com", user: "x")] == .weak)
    // SHA-1 of "password" is 5BAA6 1E4C9B93F3F0682250B6CF8331B7EE68FD8
    let hash = "5BAA61E4C9B93F3F0682250B6CF8331B7EE68FD8"
    #expect(Passwords.leaked(hash, in: "0018A45C4D1DEF81644B54AB7F969B88D65:1\r\n1E4C9B93F3F0682250B6CF8331B7EE68FD8:9545824\r\n"))
    #expect(!Passwords.leaked(hash, in: "0018A45C4D1DEF81644B54AB7F969B88D65:1\r\n1E4C9B93F3F0682250B6CF8331B7EE68FD8:0\r\n"))
}

@MainActor @Test func ownSiteSearch() {
    let d = UserDefaults.standard
    defer { d.removeObject(forKey: Prefs.siteSearches) }
    d.set(["ya": "https://yandex.ru/search/?text=%s&lr=2", "so": ""], forKey: Prefs.siteSearches)
    #expect(Browser.url(from: "ya синий цвет").absoluteString == "https://yandex.ru/search/?text=%D1%81%D0%B8%D0%BD%D0%B8%D0%B9%20%D1%86%D0%B2%D0%B5%D1%82&lr=2")
    #expect(Browser.url(from: "so swift").host()?.contains("stackoverflow") != true)
    #expect(Browser.url(from: "yt x").host() == "www.youtube.com")
}

@MainActor @Test func fieldBeforeTyping() {
    let b = Browser(persist: false)
    for (i, h) in ["one", "two", "three"].enumerated() {
        let t = Samesame.Tab(url: URL(string: "https://\(h).example/"), title: h, lazy: true)
        t.lastActive = .now + Double(i)
        b.add(t, select: false)
    }
    b.selectedID = b.tabs.first { $0.title == "one" }?.id
    b.historyStore.merge([Visit(url: URL(string: "https://often.example/a")!, title: "Often", count: 9, last: .now),
                          Visit(url: URL(string: "https://two.example/")!, title: "two", count: 50, last: .now),
                          Visit(url: URL(string: "https://old.example/")!, title: "Old", count: 90, last: .now - 90 * 86400)])
    let shown = b.startSuggestions().map(\.title)
    #expect(shown == ["three", "two", "Often"])
}

@MainActor @Test func readerPresetsAndOldThemes() {
    let d = UserDefaults.standard
    defer { d.removeObject(forKey: Prefs.readerTheme) }
    d.set("sepia", forKey: Prefs.readerTheme) // set before there were presets
    #expect(ReaderStyle().chosen.name == "Paper" && ReaderStyle().scheme == "light")
    for p in ReaderStyle.presets { #expect(ReaderStyle.fonts.contains { $0.name == p.font }, "\(p.name)") }
}

extension AgentReachTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SNAP"] != nil)) func settingsPages() async throws {
        UserDefaults.standard.set(["easylist": 83968, "ads-ru": 8333, "privacy": 57140, "ublock": 23489, "badware": 4751], forKey: AdBlock.countsKey)
        b.add(Samesame.Tab(url: URL(string: "https://www.youtube.com/"), title: "YouTube", lazy: true), select: true)
        defer { UserDefaults.standard.removeObject(forKey: AdBlock.countsKey) }
        let only = ProcessInfo.processInfo.environment["SNAP"]!.split(separator: ",").map(String.init)
        for s in SettingsView.Section.allCases where only == ["1"] || only.contains(s.rawValue) {
            b.settingsSection = s
            try await snap("settings-\(s.rawValue)", CGSize(width: 820, height: 760), dark: true, SettingsView())
        }
        b.settingsSection = .privacy
        try await snap("settings-light", CGSize(width: 820, height: 760), dark: false, SettingsView())
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["SNAP"] != nil)) func barAndField() async throws {
        let d = UserDefaults.standard
        defer { d.removeObject(forKey: Prefs.bookmarksBar); d.removeObject(forKey: Prefs.tabIcons) }
        d.set(true, forKey: Prefs.bookmarksBar)
        d.set("letters", forKey: Prefs.tabIcons)
        for (i, h) in ["github.com", "news.example", "mail.example", "start.example"].enumerated() {
            let t = Samesame.Tab(url: URL(string: "https://\(h)/"), title: h, lazy: true)
            t.kind = i == 0 ? .favorite : .today
            b.add(t, select: false)
        }
        b.importBookmarks([.init(folder: "Bookmarks", title: "Yves Klein", url: URL(string: "https://klein.example")!), .init(folder: "Chrome Bookmarks", title: "News", url: URL(string: "https://n.example")!),
                           .init(folder: "Work", title: "Board", url: URL(string: "https://w.example")!)])
        b.selectedID = b.tabs.first { $0.title == "start.example" }?.id
        b.commandBar = .newTab
        try await snap("field", CGSize(width: 900, height: 560), dark: true, BrowserView())
        b.commandBar = nil
        try await snap("bar", CGSize(width: 900, height: 560), dark: false, BrowserView())
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["SNAP"] != nil)) func lineAndLinkCard() async throws {
        defer { b.askLine = false; b.linkPreview = nil; b.chat.items = [] }
        let t = Samesame.Tab(url: URL(string: "https://github.com/a/b"), title: "a/b: a small library", lazy: true)
        b.add(t, select: true)
        b.askLine = true
        try await snap("line-empty", CGSize(width: 900, height: 420), dark: true, BrowserView())
        b.chat.items = [.init(role: .user, text: "What is this for?"), .init(role: .assistant, text: "It reads feeds: **RSS** and Atom, from a file or an address.")]
        try await snap("line-answer", CGSize(width: 900, height: 420), dark: false, BrowserView())
        b.askLine = false
        let p = LinkPreview(url: URL(string: "https://news.example/water")!)
        p.title = "New water meters from January"
        p.text = "The city replaces the meters in every building, starting with the centre. The work is free for those who live there."
        (p.asked, p.done) = (true, true)
        b.linkPreview = p
        try await snap("line-link", CGSize(width: 900, height: 420), dark: true, BrowserView())
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["SNAP"] != nil)) func foldersCardsAndRoutines() async throws {
        defer { Routines.all = []; Routines.skills = []; b.folders = []; b.textResult = nil; b.chatOpen = false }
        let titles = ["Introducing image controls", "Release notes for 26.4", "A very long headline that has to be cut somewhere"]
        b.folders = [Folder(name: "WebKit", feed: URL(string: "https://webkit.example/feed"), items: titles.enumerated().map { FeedItem(id: $1, title: $1, url: URL(string: "https://webkit.example/\($0)")!, read: $0 == 1) }), Folder(name: "Work")]
        let session = ChatSession()
        session.items = [.init(role: .user, text: "x"), .init(role: .assistant, text: "The meeting moves to Thursday at ten. Please bring the numbers for November.")]
        let t = Samesame.Tab(url: nil)
        b.add(t, select: true)
        b.textResult = TextResult(command: TextCommands.standard[0], session: session, tab: t, editable: true)
        Routines.skills = [Skill(name: "prices", prompt: "Compare prices and delivery")]
        try await snap("panels-dark", CGSize(width: 1000, height: 600), dark: true, BrowserView())
        try await snap("panels-light", CGSize(width: 1000, height: 600), dark: false, BrowserView())
        Routines.all = [Routine(prompt: "Tell me what's new in my live folders", days: [2, 3, 4, 5, 6]), Routine(prompt: "Weekly summary", hour: 18, minute: 30, days: [6], on: false)]
        b.settingsSection = .routines
        try await snap("routines", CGSize(width: 1000, height: 600), dark: true, SettingsView())
        b.settingsSection = .ai
        try await snap("agent", CGSize(width: 1000, height: 600), dark: false, SettingsView())
    }
}

/// Names the code uses as keys too: the compiler can't list these for scripts/words.sh.
@MainActor @Test func russianWords() throws {
    let file = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Resources/ru.lproj/Localizable.strings")
    let words = try #require(NSDictionary(contentsOf: file) as? [String: String])
    let names = SettingsView.Section.allCases.flatMap { [$0.rawValue, $0.keywords] } + Command.allCases.map(\.title) + Command.groups
        + Paint.presets.map(\.name).filter { $0 != "Blue" } + ReaderStyle.presets.map(\.name) + ["Tasks", "At Work", "Earlier", "camera", "microphone", "camera and microphone", "Low", "Medium", "High", "Max", "Auto"]
    for n in names { #expect(words[n] != nil, "\(n)") }
    // The same values in the same order, or a sentence would crash or lie.
    for (en, ru) in words { #expect(en.matches(of: /%(lld|lf|@)/).map(\.output.0) == ru.matches(of: /%(lld|lf|@)/).map(\.output.0), "\(en)") }
}

@MainActor @Test func sidebarFollowsItsEdge() {
    #expect(Look.width(230, dragged: 60.4, right: false) == 290 && Look.width(230, dragged: 60, right: true) == 180)
    #expect(Look.width(230, dragged: 900, right: false) == 480 && Look.width(230, dragged: -900, right: true) == 480)
}
