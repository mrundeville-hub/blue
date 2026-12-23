import AppKit
import Foundation
import Testing
import WebKit
@testable import Samesame

/// Scrolling and dragging: what comes of it is told, and neither gets past the rules a click has.
extension AgentReachTests {
    @Test func scrollingTellsWhatCameIntoView() async throws {
        defer { Agent.carried = [:]; Agent.forget("looker") }
        // A list that grows when its end is near, a box of its own, and a chat that begins at its end.
        let (t, call) = try await open("""
            <body style="margin:0"><header style="position:fixed;top:0;height:30px;background:#fff"><button>Menu</button> Shop</header><ul id=l style="margin:0;padding:30px 0"></ul>
            <div id=box tabindex=0 style="position:fixed;right:0;top:100px;width:200px;height:200px;overflow:auto;background:#fff"><button>Oldest</button><p style="height:900px">start of the box</p><p>end of the box</p></div>
            <div id=chat style="position:fixed;right:0;top:400px;width:200px;height:200px;overflow:auto;background:#fff;display:flex;flex-direction:column-reverse"><p style="flex:none">newest word</p><p style="flex:none;height:900px"></p><p style="flex:none">first word</p></div>
            <script>let n = 0; const more = () => { for (let i = 0; i < 20; i++) l.insertAdjacentHTML('beforeend', `<li style="height:100px;margin-right:220px">Thing ${++n} <a href="/t${n}">Open ${n}</a> <i>5 $</i><span style="opacity:0">hidden order</span></li>`) }; more();
            onscroll = () => { if (n < 60 && scrollY + innerHeight > document.body.scrollHeight - 300) setTimeout(more, 150) }</script>
            """)
        let one = try await call("scroll", [:])
        #expect(one.hasPrefix("scrolled, now ") && one.contains("% down.") && one.contains("] link \"Open 12\"") && one.contains("Thing 12") && one.contains("5 $"), "\(one)")
        #expect(!one.contains("Open 3\"") && !one.contains("Menu") && !one.contains("Shop") && !one.contains("hidden order") && !one.contains("Oldest")) // seen before, or not to be seen
        // To the end without an end: every thing is told once.
        var said = one
        for _ in 0..<12 where !said.hasSuffix("Nothing new came into view.") { said += try await call("scroll", ["to": "down"]) }
        #expect((12...60).allSatisfy { said.components(separatedBy: "\"Open \($0)\"").count == 2 }, "\(said)")
        #expect(said.contains("didn't move: at the end."))
        #expect(try await call("scroll", ["to": "top"]).contains("at the top. "))
        #expect(try await call("scroll", ["to": "Thing 44"]).contains("Open 44"))
        // Only the box moves.
        let y = try await t.webView.evaluateJavaScript("scrollY") as? Double
        let inner = try await call("scroll", ["to": "bottom", "ref": "Oldest"])
        #expect(inner.contains("at the end. ") && inner.contains("end of the box") && !inner.contains("Thing"), "\(inner)")
        #expect(try await call("scroll", ["to": "up", "ref": "newest word"]).contains("% down. "))
        #expect(try await call("scroll", ["to": "top", "ref": "newest word"]).contains("first word"))
        #expect(try await t.webView.evaluateJavaScript("scrollY") as? Double == y)
        // In a script, and for a program that only looks.
        Agent.programs["looker"] = .init(name: "X", path: "", by: "M", level: .look)
        #expect(try await Agent.$program.withValue("looker") { try await call("run", ["code": "await scroll({to: 'bottom', tab: \(t.num)})"]) }.hasPrefix("scroll bottom → Came into view:"))
        // The user's own tab is read, so it is asked about.
        t.agent = false
        #expect(try await Agent.approvalNeeded("scroll", ["tab": t.num])?.what.contains("read your tab") == true)
    }
}
