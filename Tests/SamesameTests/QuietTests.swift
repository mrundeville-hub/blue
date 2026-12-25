import AppKit
import Testing
@testable import Samesame

extension AgentReachTests {
    @Test func aQuietBlueClosesOnlyWithNothingToDo() async {
        let later = Date.now + Quiet.idle + 60
        #expect(!Quiet.isDone(b) && Quiet.isDone(b, now: later))
        await Quiet.call { #expect(!Quiet.isDone(b, now: later)) } // a long call is under way
        b.agentsWorking = true
        #expect(!Quiet.isDone(b, now: later))
        b.agentsWorking = false
        let question = Task { await b.ask("May I?", host: "a.example", always: false) }
        for _ in 0..<100 where b.agentApprovals.isEmpty { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(!Quiet.isDone(b, now: later))
        b.agentApproval?.answer(.deny)
        _ = await question.value
        #expect(Quiet.isDone(b, now: later))
    }

    @Test func aListOfTabsLoadsNone() async throws {
        Agent.browser = b
        let own = Samesame.Tab(url: URL(string: "http://127.0.0.1:9/"), title: "Mine", lazy: true)
        b.tabs.append(own)
        own.browser = b
        b.selectedID = own.id
        own.unload()
        #expect(!own.isLoaded)
        #expect(try await Agent.gated("tabs", [:]).0.contains("Mine") && !own.isLoaded)
    }
}
