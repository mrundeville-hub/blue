import Foundation
import Testing
@testable import Samesame

/// A made-up Arc folder: two profiles, favorites, spaces, a folder in a folder, a split view, a Little Arc window.
private func arcFolder() throws -> URL {
    let arc = FileManager.default.temporaryDirectory.appending(path: "arc-\(UUID().uuidString)/Arc")
    func file(_ path: String, _ text: String) throws {
        let url = arc.appending(path: path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }
    var items: [Any] = []
    func item(_ id: String, _ parent: String?, _ data: [String: Any], _ children: [String] = [], title: String? = nil) {
        items += [id, ["id": id, "parentID": parent as Any? ?? NSNull(), "title": title as Any? ?? NSNull(), "childrenIds": children, "data": data]]
    }
    func tab(_ id: String, _ parent: String, _ url: String, _ saved: String, title: String? = nil) {
        item(id, parent, ["tab": ["savedURL": url, "savedTitle": saved]], title: title)
    }
    item("top", nil, ["itemContainer": [:]], ["f1"])
    tab("f1", "top", "https://mail.example/", "Inbox (3)", title: "Mail")
    item("p1", nil, ["itemContainer": [:]], ["t1", "d1", "t0", "gone"])
    tab("t1", "p1", "https://a.example/", "A")
    item("d1", "p1", ["list": [:]], ["t2", "s1", "d2", "d3", "p1"], title: "Work") // p1: a circle
    tab("t2", "d1", "https://b.example/", "B")
    item("s1", "d1", ["splitView": [:]], ["t3", "t4"])
    tab("t3", "s1", "https://c.example/", "C")
    tab("t4", "s1", "https://d.example/", "D")
    item("d2", "d1", ["list": [:]], ["t5"], title: "Deep")
    tab("t5", "d2", "https://e.example/", "E")
    item("d3", "d1", ["list": [:]], [], title: "Empty")
    tab("t0", "p1", "arc://welcome", "Not a page")
    item("p2", nil, ["itemContainer": [:]]) // lists nothing: found through parentID
    tab("t6", "p2", "https://f.example/", "F")
    item("p3", nil, ["itemContainer": [:]], ["t7"])
    tab("t7", "p3", "https://g.example/", "G")
    item("u1", nil, ["itemContainer": [:]], ["t8"])
    tab("t8", "u1", "https://today.example/", "Today")
    let main: [String: Any] = ["global": [:]], second: [String: Any] = ["custom": ["_0": ["directoryBasename": "Profile 1"]]]
    let spaces: [Any] = ["1", ["id": "1", "title": "Home", "profile": ["default": [:]], "containerIDs": ["unpinned", "u1", "pinned", "p1"]],
                         "2", ["id": "2", "profile": ["default": [:]], "newContainerIDs": [["pinned": [:]], "p2"]],
                         "3", ["id": "3", "title": "Job", "profile": second, "containerIDs": ["pinned", "p3"]]]
    let json: [String: Any] = ["version": 1, "sidebar": ["containers": [
        ["littleBrowser": ["_0": "x"]], ["items": [], "spaces": []],
        main, ["items": items, "spaces": spaces, "topAppsContainerIDs": [["default": [:]], "top"]],
    ]]]
    try file("StorableSidebar.json", String(decoding: JSONSerialization.data(withJSONObject: json), as: UTF8.self))
    try file("User Data/Default/History", "")
    for (name, match, on) in [("one", "*://*.www.video.example/*", true), ("off", "*://off.example/*", false), ("all", "<all_urls>", true)] {
        try file("boosts/\(name)/manifest.json", #"{"content_scripts":[{"matches":["\#(match)"],"css":["styles.css"],"js":["content.js"]}]}"#)
        try file("boosts/\(name)/styles.css", "p { color: red }\n")
        try file("boosts/\(name)/content.js", "")
        try file("boosts/\(name)/boost.config.json", #"{"extensionEnabled":\#(on)}"#)
    }
    return arc
}

@MainActor @Test func arcSidebar() throws {
    let arc = try arcFolder()
    defer { try? FileManager.default.removeItem(at: arc.deletingLastPathComponent()) }
    func source(_ profile: String) -> Importer.Source { .init(name: "Arc", dir: arc.appending(path: "User Data/\(profile)"), kind: .chromium) }
    #expect(Importer.parts(source("Default")).isSuperset(of: [.sidebar, .boosts, .history]))
    let chrome = Importer.Source(name: "Chrome", dir: arc.deletingLastPathComponent().appending(path: "Google/Chrome/Default"), kind: .chromium)
    #expect(Importer.parts(chrome).isDisjoint(with: [.sidebar, .boosts]))

    let r = try Importer.read(source("Default"), [.sidebar, .boosts])
    func url(_ s: String) -> URL { URL(string: "https://\(s).example/")! }
    #expect(r.sidebar.favorites == [.tab(url("mail"), title: "Inbox (3)", name: "Mail")])
    #expect(r.sidebar.spaces.map(\.name) == ["Home", L("Space \(2)")])
    #expect(r.sidebar.spaces[0].rows == [
        .tab(url("a"), title: "A", name: nil),
        .folder("Work", [.tab(url("b"), title: "B", name: nil), .tab(url("c"), title: "C", name: nil), .tab(url("d"), title: "D", name: nil),
                         .folder("Deep", [.tab(url("e"), title: "E", name: nil)])]),
    ])
    #expect(r.sidebar.spaces[1].rows == [.tab(url("f"), title: "F", name: nil)])
    #expect(r.boosts == ["video.example": Boost(css: "p { color: red }")])

    let b = Browser(persist: false)
    #expect(b.importSidebar(r.sidebar) == 7)
    #expect(b.favorites.map(\.displayTitle) == ["Mail"] && b.today.isEmpty)
    let home = try #require(b.folders.first { $0.name == "Home" }), work = try #require(b.folders.first { $0.name == "Work" })
    #expect(b.subfolders(of: nil).count == 2 && work.parent == home.id && !work.open)
    #expect(b.pinned(in: work.id).map(\.title) == ["B", "C", "D"] && b.pinned.allSatisfy { !$0.isLoaded && $0.homeURL == $0.url })
    #expect(b.importSidebar(r.sidebar) == 0 && b.folders.count == 4) // again: nothing new, no empty folders

    // The other profile has one space: no folder around it.
    let other = Browser(persist: false)
    other.importSidebar(try Importer.read(source("Profile 1"), [.sidebar]).sidebar)
    #expect(other.folders.isEmpty && other.pinned.map(\.title) == ["G"] && other.favorites.isEmpty)

    for bad in ["{}", "[1]", #"{"sidebar":{"containers":"no"}}"#, "nonsense"] {
        #expect(throws: (any Error).self) { try ArcSidebar.read(Data(bad.utf8), profile: "Default") }
    }
    #expect(ArcSidebar.host("https://a.b.example:8080/x*") == "a.b.example" && ArcSidebar.host("file:///*") == nil && ArcSidebar.host("*://*/*") == nil)
}

@MainActor extension AgentReachTests {
    /// Words typed and not sent keep a tab awake and out of the archive; a search or a sent form doesn't.
    @Test func unfinishedTextStays() async throws {
        let html = """
            <form onsubmit="event.preventDefault()"><textarea id=note></textarea><button id=send>Send</button></form>
            <input id=lookup type=search><div id=rich contenteditable></div>
            """
        func type(_ id: String, _ t: Samesame.Tab) async throws {
            _ = try await t.webView.evaluateJavaScript("\(id).focus(); document.execCommand('insertText', false, 'five miles')")
        }
        func page() async throws -> Samesame.Tab {
            let t = try await load(html, "https://forum.example/")
            #expect(try await until { try await t.webView.evaluateJavaScript("!!document.getElementById('rich')") as? Bool == true })
            t.lastActive = .distantPast
            return t
        }
        for id in ["note", "rich"] {
            let t = try await page()
            try await type(id, t)
            #expect(try await until { !t.typed.isEmpty })
            #expect(await t.hasUnfinishedText())
            b.sleepIdleTabs(after: 60)
            b.archiveStale(after: 60)
            #expect(try await until { !t.isAskedForText })
            #expect(t.isLoaded && b.tabs.contains { $0 === t })
            // Sent, or wiped: free to go.
            _ = try await t.webView.evaluateJavaScript(id == "note" ? "send.click()" : "rich.textContent = ''")
            b.sleepIdleTabs(after: 60)
            #expect(try await until { !t.isLoaded })
            #expect(t.typed.isEmpty)
            b.archiveStale(after: 60)
            #expect(!b.tabs.contains { $0 === t })
        }
        let t = try await page()
        try await type("lookup", t)
        #expect(try await t.webView.evaluateJavaScript("lookup.value") as? String == "five miles")
        #expect(await !t.hasUnfinishedText())
        b.sleepIdleTabs(after: 60)
        #expect(try await until { !t.isLoaded })
    }

    /// "Clear" and closing a second window ask the pages too.
    @Test func clearingKeepsUnfinishedText() async throws {
        func page(_ typed: String) async throws -> Samesame.Tab {
            let t = try await load("<textarea id=note></textarea>", "https://forum.example/\(typed)")
            if !typed.isEmpty {
                _ = try await t.webView.evaluateJavaScript("note.focus(); document.execCommand('insertText', false, '\(typed)')")
                #expect(try await until { !t.typed.isEmpty })
            }
            return t
        }
        let plain = try await page(""), wiped = try await page("wiped"), kept = try await page("kept")
        _ = try await wiped.webView.evaluateJavaScript("note.value = ''")
        b.selectedID = wiped.id
        b.clearToday()
        #expect(!b.tabs.contains { $0 === plain } && b.tabs.contains { $0 === wiped }) // at once where nobody typed
        #expect(try await until { !b.tabs.contains { $0 === wiped } && b.toast != nil })
        #expect(b.tabs.map(\.id) == [kept.id] && kept.isLoaded && b.selectedID == kept.id && b.archive.count == 2)

        b.newWindow(with: kept)
        let w = b.store.windows[1], other = try await page("")
        w.take(over: other)
        #expect(kept.windowID == w.id && other.windowID == w.id)
        b.toast = nil
        w.windowClosed()
        #expect(try await until { b.toast != nil })
        #expect(b.today.map(\.id) == [kept.id] && kept.isLoaded && kept.browser === b && b.store.closed.count == 1)
        _ = try await kept.webView.evaluateJavaScript("note.value = ''")
        b.newWindow(with: kept)
        b.store.windows[1].windowClosed()
        #expect(try await until { b.tabs.isEmpty && b.store.closed.count == 2 })
    }
}
