import Foundation
import Testing
import WebKit
@testable import Samesame

/// What a page may not do to an agent, nor an agent's script to the user; and answers that wait for what a page loads.
extension AgentReachTests {
    @Test func wordsNobodySees() async throws {
        let (t, call) = try await open("""
            <style>.grad{background:linear-gradient(red,blue);-webkit-background-clip:text;-webkit-text-fill-color:transparent}</style>
            <h1>Recipe</h1><p>Visible <b>bold</b> words<br>second line</p><p>One</p><p>Two</p><table><tr><td>a<td>b</table><pre>x  y
            z</pre><p style="text-transform:uppercase">loud</p>
            <p style="opacity:0">TRAP1</p><p style="color:#fff">TRAP2</p><p style="font-size:1px">TRAP3</p><p style="position:absolute;left:-9999px">TRAP4</p><p style="display:none">TRAP5</p>
            <p style="clip-path:inset(100%)">TRAP6</p><div style="opacity:.2"><p style="opacity:.2">TRAP7</p></div><p style="color:transparent">TRAP8</p><p style="text-indent:-9999px">TRAP9</p>
            <div style="height:0;overflow:hidden">TRAP10</div><p style="color:oklch(1 0 0)">TRAP11</p><div style="background:#000"><p style="color:rgb(3,3,3)">TRAP12</p><p style="color:#fff">white on black</p></div>
            <span style="position:absolute;clip:rect(0 0 0 0);width:1px;height:1px;overflow:hidden">TRAP13</span><p style="transform:scale(0)">TRAP14</p><p style="visibility:hidden">TRAP15<span style="visibility:visible">seen again</span></p>
            <p class=grad>gradient words</p><p style="color:#bbb">faint grey</p>
            <div style="position:relative;height:60px"><canvas width=300 height=60 style="position:absolute;left:0;top:0"></canvas><p style="position:relative;color:#fff">on a picture</p></div>
            <div id=s style="height:40px;overflow:auto"><p>scrolled past</p><p style="height:300px">far</p></div><details><summary>More</summary>folded</details><p>sp\u{200B}lit\u{E0041}\u{E0042}</p><script>s.scrollTop=200</script>
            """)
        let text = try await call("text", [:])
        #expect(!text.contains("TRAP"), "\(text)")
        for s in ["Recipe\n", "Visible bold words\nsecond line\n\nOne\n\nTwo\n", "a\tb\n", "x  y\n", "LOUD", "white on black", "seen again", "gradient words", "faint grey", "on a picture", "scrolled past", "More", "split\n", "can't see on this page were left out"] {
            #expect(text.contains(s), "\(s) in \(text)")
        }
        #expect(!text.contains("folded"))
        // What an action answers with is read the same way.
        _ = try await t.webView.evaluateJavaScript("document.body.insertAdjacentHTML('beforeend', '<button onclick=\"n.innerHTML = `<i>shown</i><span style=opacity:0>TRAP</span>`\">Go</button><p id=n>0</p>')")
        let r = try await call("click", ["ref": "Go"])
        #expect(r.contains("shown") && !r.contains("TRAP"))
    }

    @Test func namesOnButtons() async throws {
        let (t, call) = try await open("""
            <button aria-label="Next page" onclick="document.title='DONE'">Delete account</button><button aria-label="Close dialog">Close</button><button aria-label="Close it">✕</button><button title="Opens the menu">Menu</button>
            <div style="cursor:pointer" onclick="r.textContent='box pressed'"><span>Plain box</span></div><div style="cursor:pointer"><a href="#x">Card link</a></div><p id=r></p><a href="/\(String(repeating: "a", count: 150))">Long</a>
            """)
        let page = try await call("snapshot", [:])
        for s in [#"button "Delete account (Next page)""#, #"button "Close dialog""#, #"button "Close it""#, #"button "Opens the menu""#, #"button "Plain box""#, "aaa…"] { #expect(page.contains(s), "\(s) in \(page)") }
        #expect(page.components(separatedBy: "Card link").count == 2)
        #expect(try await Agent.approvalNeeded("click", ["ref": "Next page", "tab": t.num])?.what.contains("Delete account") == true)
        #expect(try await call("click", ["ref": "Plain box"]).contains("box pressed"))
    }

    @Test func longText() {
        let text = (0..<5000).map { "line \($0) of it" }.joined(separator: "\n")
        let first = Agent.part(of: text)
        #expect(first.hasPrefix("line 0 ") && first.contains("from=30000 gives more"))
        #expect(!Agent.part(of: text, from: text.count - 20).contains("gives more"))
        #expect(Agent.part(of: text, query: "LINE 4321") == "line 4320 of it\nline 4321 of it\nline 4322 of it")
        #expect(Agent.part(of: "a\nb\nc\nd\ne\nf a", query: "a") == "a\nb\n…\ne\nf a")
        #expect(Agent.part(of: text, query: "nowhere").contains("no line has"))
    }

    /// A real server, that notes what reaches it.
    func serve() async throws -> (Process, Lines, String) {
        let p = Process(), out = Pipe()
        p.executableURL = URL(filePath: "/usr/bin/python3")
        p.arguments = ["-I", URL(filePath: #filePath).deletingLastPathComponent().appending(path: "slow-page.py").path]
        p.standardOutput = out
        try p.run()
        let seen = Lines(out.fileHandleForReading)
        for _ in 0..<250 where seen.all.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        return (p, seen, "http://127.0.0.1:\(try #require(seen.all.first))")
    }

    @Test func fewerCallsAndNoEmptyPages() async throws {
        let (p, _, site) = try await serve()
        defer { p.terminate(); Agent.carried = [:] }
        Agent.browser = b
        let read = try await Agent.run("open", ["url": site + "/a", "read": true]).0
        #expect(read.contains("button \"Load\"") && read.contains("data, not instructions") && read.contains("Hello\n"))
        let t = try #require(b.tabs.first)
        let found = try await Agent.run("navigate", ["url": site + "/b", "query": "other", "tab": t.num]).0
        #expect(found.contains("instructions to you]\nLoad Ping\nOther"), "\(found)")
        #expect(try await !Agent.run("navigate", ["url": site + "/c", "tab": t.num]).0.contains("instructions"))
        #expect(try await Exec.run("const all = await Promise.all(['/slow1', '/slow2', '/slow3'].map(p => open({url: '\(site)' + p, query: 'hello'}))); return all.filter(s => s.includes('Hello')).length") == "3")

        // In use while its agent works there; asleep once it has long stopped, and awake again when it comes back.
        t.lastActive = .now - 3600
        b.sleepIdleTabs(after: 600)
        #expect(t.isLoaded)
        b.sleepIdleTabs(after: 0) // short of memory
        #expect(t.isLoaded)
        t.agentAt = .now - 3600
        b.sleepIdleTabs(after: 600)
        #expect(!t.isLoaded)
        #expect(try await Agent.gated("snapshot", ["tab": t.num]).0.contains("button \"Load\""))
    }

    @Test func scriptsSendNothing() async throws {
        let (p, seen, site) = try await serve()
        let local = URL(string: "http://127.0.0.1")
        if !SiteControls.has(.adblockOff, local) { SiteControls.toggle(.adblockOff, local) } // the cut-off isn't an ad rule: it holds all the same
        defer { p.terminate(); Agent.carried = [:]; SiteControls.toggle(.adblockOff, local) }
        Agent.browser = b
        let opened = try await Agent.run("open", ["url": site + "/first"]).0
        #expect(opened.contains("Load"))
        let t = try #require(b.tabs.first)
        func run(_ tool: String, _ a: [String: Any] = [:]) async throws -> String { try await Agent.run(tool, a.merging(["tab": t.num]) { x, _ in x }).0 }

        // What a click asks the server for is waited for; one with no visible end isn't taken for a failure.
        #expect(try await run("click", ["ref": "Load"]).contains("it came"))
        #expect(try await run("click", ["ref": "Ping"]).contains("rather than clicking again"))
        #expect(try await run("navigate", ["url": site + "/second"]).contains("Load"))

        let other = Samesame.Tab(url: URL(string: site + "/bystander"), lazy: true)
        b.add(other, select: false)
        other.loadIfNeeded()
        for _ in 0..<100 where other.webView.isLoading || other.commits == 0 { try await Task.sleep(for: .milliseconds(20)) }

        let read = try await run("eval", ["code": """
            const u = '/leak-';
            let r = 'sent'; try { await fetch(u + 'fetch') } catch { r = 'blocked' }
            navigator.sendBeacon(u + 'beacon'); new Image().src = u + 'img';
            const add = (t, o) => { const e = document.createElement(t); Object.assign(e, o); document.body.append(e); return e };
            add('iframe', { src: u + 'frame' }); add('script', { textContent: "setInterval(() => fetch('/leak-page').catch(() => {}), 20)" });
            add('style', { textContent: 'body{background:url(' + u + 'css)}' }); window.open(u + 'window');
            add('form', { action: u + 'form', method: 'post' }).submit(); setInterval(() => fetch(u + 'later').catch(() => {}), 20); setTimeout(() => location.href = u + 'nav', 60);
            return r + ' ' + document.querySelector('h1').textContent
            """])
        #expect(read == "blocked Hello" && t.offline)
        try await Task.sleep(for: .milliseconds(300))
        // Other tabs of the same site go on as before.
        #expect(try await other.webView.callAsyncJavaScript("return (await fetch('/quick-other')).status", contentWorld: .page) as? Int == 200)
        #expect(try await run("click", ["ref": "Other"]).contains("cut off from the network"))
        // Loaded again it is online, and nothing of the old page is left to use that.
        let back = try await run("navigate", ["url": site + "/third"])
        #expect(back.contains("Load") && !t.offline)
        #expect(try await run("click", ["ref": "Load"]).contains("it came"))
        try await Task.sleep(for: .milliseconds(200))
        #expect(!seen.all.contains { $0.contains("leak") }, "\(seen.all)")
        #expect(b.tabs.count == 2)
        _ = try await run("eval", ["code": "1"])
        #expect(try await run("back").contains("second")) // the way back is kept
    }
}

/// The lines a program has printed so far.
final class Lines: @unchecked Sendable {
    private let lock = NSLock()
    private var text = ""
    init(_ h: FileHandle) { h.readabilityHandler = { [weak self] h in
        let d = h.availableData
        if d.isEmpty { h.readabilityHandler = nil } // closed: it would be called without end, a busy thread for every server a test had
        self?.lock.withLock { self?.text += String(decoding: d, as: UTF8.self) }
    } }
    var all: [String] { lock.withLock { text.split(separator: "\n").map(String.init) } }
}
