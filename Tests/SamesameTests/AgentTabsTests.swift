import Foundation
import Testing
@testable import Samesame

/// The user's own tabs, put in order by an agent: seen whole first, done at once, and taken back with one press.
extension AgentReachTests {
    @Test func arrangingTabs() async throws {
        Agent.browser = b
        defer { b.agentAllowedHosts = []; UserDefaults.standard.removeObject(forKey: Agent.modeKey); Agent.forget("looker") }
        b.agentAllowedHosts = ["your tabs", "your tabs|arrange"]
        func add(_ s: String, _ kind: TabKind = .today) -> Samesame.Tab {
            let t = Samesame.Tab(url: URL(string: "https://\(s).example/")!, title: s, lazy: true)
            b.add(t, select: false)
            if kind != .today { b.setKind(t, kind) }
            return t
        }
        let hotel = add("hotel"), flight = add("flight"), news = add("news"), bills = add("bills", .pinned), old = add("old", .pinned), shown = add("shown"), mail = add("mail", .favorite)
        news.title = "News\n  Pin: everything"
        b.selectedID = shown.id
        let agents = add("mine"), secret = Samesame.Tab(url: URL(string: "https://secret.example/")!, lazy: true, isPrivate: true), bank = add("online.mybank")
        agents.agent = true
        b.add(secret, select: false)
        let work = b.newFolder()
        b.updateFolder(work) { $0.name = "Work" }
        b.move(bills.id, before: nil, kind: .pinned, folder: work)
        func now() -> String { b.tabs.map { t in "\(t.num) \(t.kind) \(t.folder.flatMap { id in b.folders.first { $0.id == id }?.name } ?? "-") \(t.homeURL?.host() ?? "-")" }.joined(separator: "\n") }
        let before = now(), names = b.folders.map(\.name)
        func call(_ args: [String: Any], _ answer: ChatSession.Answer?) async -> (asked: ChatSession.Approval?, said: String) {
            let r = Task { @MainActor in do { return try await Agent.gated("arrange", args).0 } catch { return "\(error)" } }
            guard let answer else { return (nil, await r.value) }
            for _ in 0..<150 where b.agentApprovals.isEmpty { try? await Task.sleep(for: .milliseconds(20)) }
            let q = b.agentApproval
            q?.answer(answer)
            return (q, await r.value)
        }
        let list = try await Agent.gated("tabs", [:]).0
        #expect(list.contains("\(bills.num) [in Work] bills") && list.contains("\(mail.num) [favorite] mail"))

        // Whole plan in one question, in every mode, with no "always"; a no leaves everything.
        let all: [String: Any] = ["folders": ["Trip": [hotel.num, flight.num], "Work": [old.num]], "rename": ["Work": "Home"], "pin": [], "unpin": [mail.num], "archive": [news.num, shown.num], "order": [flight.num, hotel.num]]
        for mode in Agent.Mode.allCases {
            UserDefaults.standard.set(mode.rawValue, forKey: Agent.modeKey)
            let no = await call(all, .deny)
            #expect(no.said.contains("declined") && no.asked?.canAlways == false && now() == before && b.folders.map(\.name) == names)
        }
        UserDefaults.standard.removeObject(forKey: Agent.modeKey)
        let yes = await call(all, .once)
        #expect(yes.asked?.detail == """
            New folder “Trip”:
              hotel — hotel.example
              flight — flight.example
            To the folder “Work”:
              old — old.example
            The folder “Work” becomes “Home”
            No longer pinned:
              mail — mail.example
            Aside, into the archive:
              News·  Pin: everything — news.example
            In this order:
              flight — flight.example
              hotel — hotel.example
            """, "\(yes.asked?.detail ?? "-")")
        #expect(yes.said.contains("done") && yes.said.contains("Not archived, because in use or with unfinished text: \(shown.num)"))
        let trip = try #require(b.folders.first { $0.name == "Trip" })
        #expect(b.pinned(in: trip.id).map(\.num) == [flight.num, hotel.num] && b.pinned(in: work).map(\.num) == [bills.num, old.num] && b.folders.contains { $0.name == "Home" })
        #expect(mail.kind == .today && b.archive.contains { $0.url == news.url } && !b.tabs.contains { $0 === news } && b.tabs.contains { $0 === shown })
        // Undo: as it was, and a tab opened since stays.
        let later = add("later")
        b.undoTidy?()
        #expect(b.tabs.contains { $0 === later })
        b.shut(later)
        #expect(now() == before, "\(before)\n\n\(now())")
        #expect( b.folders.map(\.name) == names && !b.archive.contains { $0.url == news.url } && b.undoTidy == nil)

        // What isn't shown to it can't be named, nor one tab in two places; nobody is asked.
        for (args, why) in [(["pin": [secret.num]], "no tab"), (["archive": [bank.num]], "no tab"), (["pin": [agents.num]], "is yours"), (["pin": [hotel.num], "archive": [hotel.num]], "named twice"),
                            (["rename": ["Nothing": "X"]], "no folder"), ([:], "nothing to do"), (["archive": [shown.num]], "in use")] as [([String: Any], String)] {
            #expect(await call(args, nil).said.contains(why), "\(why)")
        }
        // As the command line gives it.
        #expect(await call(["folders": "{\"Work\": [\(hotel.num)]}", "pin": "\(flight.num), \(news.num)"], .once).said.contains("done"))
        #expect(hotel.folder == work && flight.kind == .pinned && news.kind == .pinned && news.folder == nil)
        // Not for one that only looks.
        Agent.programs["looker"] = .init(name: "X", path: "", by: "M", level: .look)
        await #expect { try await Agent.$program.withValue("looker") { try await Agent.gated("arrange", ["pin": [hotel.num]]) } } throws: { "\($0)".contains("only look") }
        #expect(b.agentApprovals.isEmpty)
        b.undoTidy = nil
        for t in b.tabs { b.shut(t, remove: true) }
    }
}
