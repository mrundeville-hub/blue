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
        #expect(try await Agent.approvalNeeded("scroll", ["tab": t.num])?.what.contains("work in your tab") == true)
    }

    @Test func dragging() async throws {
        defer { UserDefaults.standard.removeObject(forKey: Agent.modeKey) }
        let pointer = """
            <ul id=p style="margin:0;padding:0;width:300px">\(["One", "Two", "Three"].map { "<li style='height:40px;touch-action:none'>\($0)</li>" }.joined())</ul><script>
            for (const li of p.children) { li.onpointerdown = e => { li.setPointerCapture(e.pointerId); li.moves = 0 }; li.onpointermove = e => { if (e.buttons === 1) li.moves++ };
              li.onpointerup = e => { const over = [...p.children].find(x => { const r = x.getBoundingClientRect(); return x !== li && e.clientY > r.top && e.clientY < r.bottom });
                if (over && li.moves > 5) { over.compareDocumentPosition(li) & 2 ? over.after(li) : over.before(li); (top.log ||= []).push(li.textContent) } } }</script>
            """
        let (t, call) = try await open("""
            <body style="margin:0"><ul id=u aria-label=Chores style="margin:0;padding:0;width:300px">\(["Buy milk", "Call Ana", "Pay rent"].map { "<li draggable=true style='height:40px'><a href='#x'>\($0)</a></li>" }.joined())</ul>
            <div><h3>Done</h3><div id=done style="height:300px;width:300px;background:#eee"></div></div>
            \(pointer)<input id=r type=range value=20 aria-label=Volume style="width:216px;margin:0"><div id=s role=slider tabindex=0 aria-label=Zoom aria-valuenow=0 style="width:20px;height:20px;background:red;position:relative"></div>
            <div style="height:1500px"></div><div id=far style="height:50px">Far away</div><iframe style="border:0;width:320px;height:140px"></iframe><script>
            var ends = [], d; for (const li of u.children) { li.ondragstart = e => { if (e.target !== li) return ends.push('link'); d = li; e.dataTransfer.setData('text/plain', li.textContent); e.dataTransfer.effectAllowed = 'move' };
              li.ondragover = e => e.preventDefault(); li.ondrop = e => { e.preventDefault(); if (e.isTrusted && e.dataTransfer.getData('text/plain') === d.textContent) li.after(d) }; li.ondragend = e => ends.push(e.dataTransfer.dropEffect) }
            for (const z of [done, far]) { z.ondragover = e => e.preventDefault(); z.ondrop = e => { e.preventDefault(); z.append(d) } }
            s.onmousedown = e => { const x = e.clientX, was = s.offsetLeft; const move = e => { s.style.left = was + e.clientX - x + 'px'; s.setAttribute('aria-valuenow', was + e.clientX - x) }; addEventListener('mousemove', move); addEventListener('mouseup', () => removeEventListener('mousemove', move), { once: true }) }
            document.querySelector('iframe').srcdoc = `<body style="margin:0">` + \(String(decoding: try JSONEncoder().encode(pointer.replacingOccurrences(of: "One", with: "Uno").replacingOccurrences(of: "Three", with: "Tre")), as: UTF8.self).replacingOccurrences(of: "<\\/script>", with: "<\\/script>"));
            </script>
            """)
        let mine = NSPasteboard.general.changeCount
        func js(_ s: String) async throws -> String { try await t.webView.evaluateJavaScript(s) as? String ?? "" }
        // The browser's own drag and drop: a row of a list, with a link in the way, whatever the rows are called.
        let row = try await call("drag", ["from": "Buy milk", "to": "Pay rent"])
        #expect(row.contains("It stands now: 3 of 3 in “Chores”, after “Pay rent”"), "\(row)")
        #expect(try await js("[...u.children].map(x => x.textContent) + '|' + ends") == "Call Ana,Pay rent,Buy milk|move")
        #expect(try await call("drag", ["from": "Pay rent", "to": "Done"]).contains("the page takes nothing there")) // the heading doesn't
        let area = try await t.webView.evaluateJavaScript("done.setAttribute('aria-label', 'Finished'); done.tabIndex = 0; u.children.length") as? Int
        #expect(area == 3)
        let there = try await call("drag", ["from": "Pay rent", "to": "Finished"])
        #expect(there.contains("It stands now: 1 of 1 in “Finished”"), "\(there)")
        #expect(try await call("drag", ["from": "Call Ana", "to": "Far away"]).contains("dragged.")) // it scrolls there on the way
        #expect(try await js("far.textContent") == "Far awayCall Ana")
        // Lists that follow the pointer by themselves, in the page and in a frame of its own.
        let own = try await call("drag", ["from": "One", "to": "Three"])
        #expect(own.contains("3 of 3, after “Three”"), "\(own)")
        #expect(try await call("drag", ["from": "One", "to": "0,-80"]).contains("1 of 3, before “Two”"))
        let inner = try await call("drag", ["from": "Uno", "to": "Tre"])
        #expect(inner.contains("3 of 3, after “Tre”"), "\(inner)")
        #expect(try await js("log + ''") == "One,One,Uno")
        // Sliders, the browser's and the page's own.
        #expect(try await call("drag", ["from": "Volume", "to": "100,0"]).contains(/"Volume" value="(69|70|71)"/))
        #expect(try await call("drag", ["from": "Zoom", "to": "120,0"]).contains("slider \"Zoom\" value=\"120\""))
        // In a script; and the user's own clipboard, pointer and buttons are as they were.
        #expect(try await call("run", ["code": "return await drag({from: 'Zoom', to: '-20,0', tab: \(t.num)})"]).contains("value=\"100\""))
        #expect(NSPasteboard.general.changeCount == mine)
        #expect(try await until(20) { NSEvent.pressedMouseButtons == 0 }) // the one at the Mac may be holding it just now
        #expect(try await until { Input.Grab.now == nil })
        t.agent = false
        #expect(try await Agent.approvalNeeded("drag", ["from": "Zoom", "to": "5,0", "tab": t.num])?.detail?.contains("drag “Zoom” by 5,0 pixels") == true)
    }

    /// Nothing is bought by a drag, and what confirms, sends or deletes is asked about, in every mode.
    @Test func draggingIsNoWayAround() async throws {
        defer { UserDefaults.standard.removeObject(forKey: Agent.modeKey); b.agentAllowedHosts = [] }
        b.agentAllowedHosts = ["this page", "this page|pay", "this page|send"]
        let track = { (id: String, words: String) in "<div class='\(id)' style='width:300px;height:40px;position:relative;margin-bottom:200px'><div role=slider tabindex=0 aria-label='\(id) thumb' style='width:40px;height:40px;position:absolute;background:red'></div><span style='margin-left:60px'>\(words)</span></div>" }
        let (t, call) = try await open("""
            <body style="margin:0" onmouseup="document.title += 'UP'"><ul style="margin:0;padding:0"><li draggable=true>Coin</li><li draggable=true>Buy now</li><li draggable=true>Trash</li><li draggable=true>Pay bills</li></ul>
            <div id=z style="height:80px">Drop here to buy</div><button style="height:40px">Checkout</button><div class="drop-trash" aria-label=Zone tabindex=0 style="height:60px"></div><div class="zone-pay" aria-label=Corner tabindex=0 style="height:60px"></div>
            <section style="height:100px"><h4>Publish</h4><p>Leave cards</p></section>\(track("a", "Slide to pay $20"))\(track("b", "Проведите, чтобы оплатить"))\(track("c", "Slide to confirm"))\(track("d", "Loudness"))\(track("swipe-to-buy", "→"))
            <button id=send style="width:200px;height:40px">Send it</button><button style="height:40px;margin-left:100px">Purchase</button><p>Plain</p>
            <script>for (const e of document.querySelectorAll('li, #z, .drop-trash')) { e.ondragstart = e => e.dataTransfer.setData('text/plain', 'x'); e.ondragover = e => e.preventDefault(); e.ondrop = e => { e.preventDefault(); document.title += 'DROP' } }</script>
            """)
        func refused(_ from: String, _ to: String) async -> Bool {
            do { _ = try await call("drag", ["from": from, "to": to]); return false } catch { return "\(error)".contains("never lets agents pay") }
        }
        func kind(_ from: String, _ to: String) async throws -> String? { try await Agent.approvalNeeded("drag", ["from": from, "to": to, "tab": t.num])?.kind }
        for agent in [true, false] {
            t.agent = agent
            if !agent { Agent.lend(t, to: Agent.session) }
            for mode in Agent.Mode.allCases {
                UserDefaults.standard.set(mode.rawValue, forKey: Agent.modeKey)
                for (from, to) in [("Coin", "Buy now"), ("Coin", "Drop here to buy"), ("Coin", "Checkout"), ("Coin", "Corner"), ("a thumb", "250,0"), ("a thumb", "Slide to pay $20"), ("b thumb", "250,0"), ("swipe-to-buy thumb", "250,0")] {
                    #expect(await refused(from, to), "\(mode) \(from) → \(to)")
                }
                #expect(try await kind("Coin", "Trash") == "delete")
                #expect(try await kind("Coin", "Zone") == "delete")
                #expect(try await kind("Coin", "Leave cards") == "send")
                #expect(try await kind("c thumb", "250,0") == "submit")
                #expect(try await kind("Send it", "3,0") == "send") // a press with a shaking hand
                #expect(try await kind("Coin", "Pay bills") == (agent && mode != .ask || mode == .rarely ? nil : "use"))
            }
        }
        t.agent = true
        UserDefaults.standard.removeObject(forKey: Agent.modeKey)
        #expect(try await kind("d thumb", "50,0") == nil)
        // Nor by its keys, or by a value put into it.
        for name in ["a thumb", "c thumb", "swipe-to-buy thumb"] { await #expect(throws: AgentError.self) { try await call("press", ["ref": name, "key": "End"]) } }
        _ = try await call("press", ["ref": "d thumb", "key": "End"])
        _ = try await t.webView.evaluateJavaScript("document.querySelector('.a').insertAdjacentHTML('beforeend', '<input type=range aria-label=Range>'); document.querySelector('.d').insertAdjacentHTML('beforeend', '<input type=range aria-label=Volume>'); 0")
        await #expect(throws: AgentError.self) { try await call("type", ["ref": "Range", "text": "100"]) }
        await #expect(throws: AgentError.self) { try await call("fill", ["fields": ["Range": "100", "Volume": "10"]]) }
        _ = try await call("fill", ["fields": ["Volume": "10"]])
        #expect(try await t.webView.evaluateJavaScript("[...document.querySelectorAll('[type=range]')].map(e => e.value).join()") as? String == "50,10")
        // Pixels that end on something nobody spoke of: it goes back, and nothing is let go there.
        let way = try await t.webView.evaluateJavaScript("(() => { const mid = e => { const r = e.getBoundingClientRect(); return [r.x + r.width / 2, r.y + r.height / 2] }, a = mid(document.querySelector('body > p')), b = mid([...document.querySelectorAll('button')].at(-1)); return Math.round(b[0] - a[0]) + ',' + Math.round(b[1] - a[1]) })()") as? String ?? ""
        await #expect { try await call("drag", ["from": "Plain", "to": way]) } throws: { "\($0)".contains("not done: there it would be let go on “Purchase”") }
        #expect(b.agentApprovals.isEmpty && t.webView.title?.contains("DROP") != true)
    }

    @Test func consoleOfItsOwnTabs() async throws {
        let html = """
            <script>console.log('chatter'); console.warn('old call', { a: 1 }); for (const _ of [1, 2, 3]) console.error('again'); setTimeout(() => missing(), 0); Promise.reject(new Error('no luck')); document.title = '' + console.error</script>
            """
        func load(_ s: String, _ base: String) async throws -> (Samesame.Tab, String) {
            let (t, call) = try await open("<p>empty")
            t.webView.loadHTMLString(s, baseURL: URL(string: base))
            _ = try await until { ((try? await call("text", ["console": true])) ?? "").contains("no luck") }
            return (t, try await call("text", ["console": true]))
        }
        // Where a page is being built: all of it.
        let (_, mine) = try await load(html, "http://localhost:1/")
        #expect(mine.contains("warning: old call {\"a\":1}\nerror: again (3 times)\n") && mine.contains("missing") && mine.contains("no luck") && !mine.contains("chatter"), "\(mine)")
        // Elsewhere what nobody caught, and nothing the site could tell it by.
        let (t, site) = try await load(html, "https://site.example/")
        #expect(site.contains("missing") && site.contains("no luck") && !site.contains("old call") && !site.contains("again"), "\(site)")
        #expect(t.webView.title?.contains("[native code]") == true)
        #expect(try await t.webView.evaluateJavaScript("typeof __ssLog") as? String == "undefined")
        // Ordinary tabs don't have it at all.
        let own = Samesame.Tab(url: nil, lazy: true)
        #expect(!own.webView.configuration.userContentController.userScripts.contains { $0.source.contains("__ssLog") })
        own.unload()
        t.agent = false
        Agent.lend(t, to: Agent.session)
        await #expect { try await Agent.gated("text", ["console": true, "tab": t.num]) } throws: { "\($0)".contains("only in tabs of your own") }
    }
}
