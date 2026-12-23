import SwiftUI
import Testing
import UserNotifications
import WebKit
@testable import Samesame

@MainActor extension AgentReachTests {
    /// What somebody who looks at the screen gets to see.
    func look(_ view: some View) throws -> Data? {
        let host = NSHostingView(rootView: view.environment(b).frame(width: 700, height: 420).background(.white))
        host.appearance = NSAppearance(named: .aqua)
        host.frame = CGRect(x: 0, y: 0, width: 700, height: 420)
        host.layoutSubtreeIfNeeded()
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        return rep.tiffRepresentation
    }

    func notified(_ title: String, _ body: String) -> UNNotificationContent {
        let c = UNMutableNotificationContent()
        (c.title, c.subtitle, c.body) = (title, "chat.example", body)
        return Notify.request("x", c).content
    }

    /// The page that shares says so to WebKit, and everything comes back when it ends, however it ends.
    @Test func sharingTheScreenHidesPrivateThings() async throws {
        Agent.browser = b
        var (t, w) = try await recorder()
        defer { w.close(); NSAlert.answer = nil }
        let other = Samesame.Tab(url: URL(string: "https://clinic.example/"), title: "Test results", lazy: true)
        b.add(other, select: false)
        #expect(!b.hidesPrivate)
        for end in ["stop", "put away", "close"] {
            try await record(t, "getDisplayMedia({ video: true })")
            #expect(try await until { t.sharesScreen })
            #expect(b.hidesPrivate && b.hides(other) && !b.hides(t))
            #expect(notified("Anna", "The test is positive").body.contains("positive") == false)
            switch end {
            case "stop": _ = try await t.webView.evaluateJavaScript("line.getTracks().forEach(t => t.stop())", in: nil, contentWorld: .page)
            case "put away":
                t.unload()
                #expect(!b.hidesPrivate)
                b.shut(t)
                w.close()
                (t, w) = try await recorder()
            default: b.shut(t)
            }
            #expect(try await until { !b.hidesPrivate })
            #expect(!b.hides(other) && notified("Anna", "Lunch?").body == "Lunch?")
        }
    }

    /// Hidden is what looks the same whatever stands there.
    @Test func hiddenByHand() async throws {
        Agent.browser = b
        let here = Samesame.Tab(url: URL(string: "https://slides.example/"), title: "Slides", lazy: true), other = Samesame.Tab(url: URL(string: "https://clinic.example/"), title: "", lazy: true)
        for t in [here, other] { b.tabs.append(t); t.browser = b }
        b.folders = [Folder(name: "")]
        b.selectedID = here.id
        b.commandBar = .newTab
        let task = ChatSession()
        task.unseen = true
        b.tasks = [task]
        let secrets: [(String, AnyView, (String) -> Void)] = [
            ("tab", AnyView(Sidebar()), { other.title = $0 }), ("folder", AnyView(Sidebar()), { [b] in b.folders[0].name = $0 }), ("task", AnyView(Sidebar()), { task.items = [.init(role: .user, text: $0)] }),
            ("tab on top", AnyView(TopTabs()), { other.title = $0 }), ("suggestion", AnyView(CommandBar()), { other.title = $0 }), ("chat", AnyView(ChatView()), { [b] in b.chat.items = [.init(role: .user, text: $0)] }),
        ]
        func readable() throws -> [String] {
            try secrets.filter { _, view, tell in tell("Lunch"); let one = try look(view); tell("Test results"); return try look(view) != one }.map(\.0)
        }
        let open = try readable()
        #expect(open == secrets.map(\.0))
        CommandBar.commands(b, matching: "hide private").first?.action?()
        #expect(b.hidesPrivate && b.hides(other) && !b.hides(here))
        #expect(try readable() == [])
        // The page on screen keeps its name. Of an agent's question only that there is one.
        here.title = "Slides"
        let quiet = try look(Sidebar())
        here.title = "Plans"
        #expect(try look(Sidebar()) != quiet)
        func ask(_ what: String) throws -> Data? {
            b.agentApprovals = [.init(agent: "Codex", session: "x", text: what, host: "mail.example", canAlways: false, detail: nil, answer: { _ in })]
            return try look(BrowserView())
        }
        let none = try look(BrowserView()), letter = try ask("Send the letter")
        #expect(try letter != none && letter == ask("Delete the letter"))
        #expect(notified("Anna", "The test is positive").title == "Blue")
        CommandBar.commands(b, matching: "show private").first?.action?()
        #expect(!b.hidesPrivate && !Browser(persist: false).hidesPrivate)
        let again = try readable()
        #expect(again == open)
    }
}
