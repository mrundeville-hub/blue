import Testing
import Translation
import WebKit
@testable import Samesame

/// What pages keep in frames, add later, or hide in their data: sound, selections, late text, YouTube's ads.
@MainActor extension AgentReachTests {
    func until(_ seconds: Double = 5, _ ok: @MainActor () async throws -> Bool) async throws -> Bool {
        for _ in 0..<Int(seconds * 20) { if try await ok() { return true }; try await Task.sleep(for: .milliseconds(50)) }
        return false
    }

    func load(_ html: String, _ base: String? = nil) async throws -> Samesame.Tab {
        Agent.browser = b
        Web.reinstall()
        let t = Samesame.Tab(url: nil, lazy: true)
        b.add(t, select: false)
        Stage.hold(t)
        let before = Agent.mark(t)
        t.webView.loadHTMLString(html, baseURL: base.flatMap(URL.init))
        #expect(try await until { t.commits > 0 && !t.webView.isLoading }) // a busy Mac starts late, and settling would be over by then
        await Agent.settle(t, since: before)
        return t
    }

    @Test func youtubeAds() async throws {
        let html = """
            <script>var ytInitialPlayerResponse = {"adPlacements":[1],"playerAds":[1],"videoDetails":{"title":"Blue"}};</script>
            <div class="html5-video-player"><video></video><button class="ytp-skip-ad-button" onclick="window.skipped = true"></button></div>
            """
        let look = """
            const later = JSON.parse('[{"playerResponse":{"adSlots":[1],"videoDetails":{"title":"Next"}}},{"page":"watch"}]');
            const fetched = await new Response('{"adPlacements":[1],"streamingData":1}').json();
            document.querySelector('video').dispatchEvent(new Event('playing')); const early = !!window.skipped;
            document.querySelector('.html5-video-player').classList.add('ad-showing');
            document.querySelector('video').dispatchEvent(new Event('playing'));
            return [JSON.stringify(ytInitialPlayerResponse), JSON.stringify(later), JSON.stringify(fetched), early + ' ' + !!window.skipped, JSON.parse.toString().includes('native code') + ''];
            """
        let t = try await load(html, "https://www.youtube.com/watch?v=1")
        #expect(try await t.webView.callAsyncJavaScript(look, contentWorld: .page) as? [String]
            == [#"{"videoDetails":{"title":"Blue"}}"#, #"[{"playerResponse":{"videoDetails":{"title":"Next"}}},{"page":"watch"}]"#, #"{"streamingData":1}"#, "false true", "true"])
        // Other sites keep their data as it is.
        let other = try await load(html, "https://notyoutube.com/")
        #expect(try #require(await other.webView.callAsyncJavaScript(look, contentWorld: .page) as? [String])[0].contains("adPlacements"))
    }

    /// A call plays its voices through an AudioContext and shows the user a muted picture of themselves.
    @Test func callsMuteAndStayAwake() async throws {
        let t = try await load("<video id=me muted></video>", "https://meet.example/")
        let old = Date.now.addingTimeInterval(-3600)
        t.lastActive = old
        t.agent = false
        #expect(!t.inCall)
        _ = try await t.webView.callAsyncJavaScript("""
            const c = window.c = new AudioContext(), o = c.createOscillator(), g = c.createGain();
            g.gain.value = 0.001; o.connect(g).connect(c.destination); o.start(); c.resume(); return 1
            """, contentWorld: .page)
        #expect(try await until { t.inCall })
        #expect(!t.isPlaying)
        b.sleepIdleTabs(after: 60)
        try await Task.sleep(for: .milliseconds(300))
        #expect(t.isLoaded)
        b.toggleMute(t)
        #expect(t.webView.value(forKey: "mediaMutedState") as? UInt == 1)
        try await Task.sleep(for: .milliseconds(500))
        #expect(t.inCall) // muted, and still on the line
        b.toggleMute(t)
        #expect(t.webView.value(forKey: "mediaMutedState") as? UInt == 0)
        #expect(try await t.webView.evaluateJavaScript("me.muted", in: nil, contentWorld: .page) as? Bool == true)
        // The call is over: asleep like any other tab, and muted still when it wakes up.
        b.toggleMute(t)
        _ = try await t.webView.callAsyncJavaScript("await c.close()", contentWorld: .page)
        #expect(try await until { !t.inCall })
        b.sleepIdleTabs(after: 60)
        #expect(try await until { !t.isLoaded })
        #expect(t.webView.value(forKey: "mediaMutedState") as? UInt == 1)
    }

    @Test func soundInFrames() async throws {
        // A second of silence, looped: playing, and nothing to hear while the tests run.
        let frame = "<audio loop></audio><script>const n = 8000, b = new DataView(new ArrayBuffer(44 + n)); const w = (o, s) => [...s].forEach((c, i) => b.setUint8(o + i, c.charCodeAt()));"
            + "w(0, 'RIFF'); b.setUint32(4, 36 + n, true); w(8, 'WAVEfmt '); b.setUint32(16, 16, true); b.setUint16(20, 1, true); b.setUint16(22, 1, true); b.setUint32(24, 8000, true); b.setUint32(28, 8000, true); b.setUint16(32, 1, true); b.setUint16(34, 8, true); w(36, 'data'); b.setUint32(40, n, true);"
            + "for (let i = 0; i < n; i++) b.setUint8(44 + i, 128); document.querySelector('audio').src = URL.createObjectURL(new Blob([b], { type: 'audio/wav' }));</script>"
        let t = try await load("<p>story</p><iframe srcdoc=\"\(frame.replacingOccurrences(of: "\"", with: "&quot;"))\"></iframe>", "https://news.example/")
        for _ in 0..<100 where await t.frameInfos().isEmpty { try await Task.sleep(for: .milliseconds(20)) } // a busy Mac shows the frame later
        let info = try #require(await t.frameInfos().first)
        #expect(!t.isPlaying)
        _ = try await t.webView.callAsyncJavaScript("await document.querySelector('audio').play()", in: info, contentWorld: .page)
        #expect(try await until { t.isPlaying && t.hasMedia })
        #expect(await t.mediaState()?.playing == true)
        t.toggleMedia()
        #expect(try await until { !t.isPlaying && t.pausedByUs })
        t.toggleMedia()
        #expect(t.pausedByUs) // the player stays up until the sound is back
        #expect(try await until { t.isPlaying && !t.pausedByUs })
        b.toggleMute(t)
        #expect(t.webView.value(forKey: "mediaMutedState") as? UInt == 1)
        #expect(t.isPlaying) // still in the player
        b.toggleMute(t)
        #expect(t.webView.value(forKey: "mediaMutedState") as? UInt == 0)
        _ = try await t.webView.evaluateJavaScript("document.querySelector('iframe').remove()")
        #expect(try await until { !t.isPlaying })
    }

    /// A closed tab is silent at once, not when WebKit lets go of its page: one that has to be asked whether it may leave lives a while longer.
    @Test func closedTabIsSilent() async throws {
        let t = try await load("""
            <audio loop></audio><script>addEventListener('beforeunload', () => {});
            const n = 8000, b = new DataView(new ArrayBuffer(44 + n)), w = (o, s) => [...s].forEach((c, i) => b.setUint8(o + i, c.charCodeAt()));
            w(0, 'RIFF'); b.setUint32(4, 36 + n, true); w(8, 'WAVEfmt '); b.setUint32(16, 16, true); b.setUint16(20, 1, true); b.setUint16(22, 1, true); b.setUint32(24, 8000, true); b.setUint32(28, 8000, true); b.setUint16(32, 1, true); b.setUint16(34, 8, true); w(36, 'data'); b.setUint32(40, n, true);
            for (let i = 0; i < n; i++) b.setUint8(44 + i, 128); document.querySelector('audio').src = URL.createObjectURL(new Blob([b], { type: 'audio/wav' }));</script>
            """, "https://video.example/")
        let page = t.webView
        _ = try await page.callAsyncJavaScript("await document.querySelector('audio').play()", contentWorld: .page)
        #expect(await page.requestMediaPlaybackState() == .playing)
        b.close(t)
        #expect(try await until { !b.tabs.contains { $0 === t } })
        #expect(page.value(forKey: "mediaMutedState") as? UInt == 1)
        #expect(await page.requestMediaPlaybackState() != .playing)
    }

    @Test func selectionInFrames() async throws {
        let t = try await load("<p>outside</p><iframe srcdoc=\"<textarea>five miles</textarea>\"></iframe>", "https://news.example/")
        let info = try #require(await t.frameInfos().first)
        _ = try await t.webView.callAsyncJavaScript("const a = document.querySelector('textarea'); a.focus(); a.setSelectionRange(0, 4)", in: info, contentWorld: .page)
        let s = await Selection.take(t)
        #expect(s?.text == "five" && s?.editable == true)
        #expect(await Selection.replace(t, with: "six"))
        #expect(try await t.webView.callAsyncJavaScript("return document.querySelector('textarea').value", in: info, contentWorld: .page) as? String == "six miles")
    }

    @Test func lateText() async throws {
        let t = try await load("<h1> one </h1><p id=clock>at 1 am</p><code>let x</code>")
        t.translation = .init(target: .init(identifier: "ru"))
        var asked = 0
        let work = Task { await Translate.run(t, b) { texts in asked += texts.count; return Dictionary(uniqueKeysWithValues: texts.map { ($0.0, $0.1.uppercased()) }) } }
        func text() async throws -> String { try await t.webView.evaluateJavaScript("document.body.textContent") as? String ?? "" }
        #expect(try await until { try await text() == " ONE AT 1 AMlet x" })
        _ = try await t.webView.evaluateJavaScript("document.body.insertAdjacentHTML('beforeend', '<div><b>two</b> three</div>'); 1")
        #expect(try await until { try await text().hasSuffix("let xTWO THREE") })
        _ = try await t.webView.evaluateJavaScript("clock.firstChild.nodeValue = 'at 2 am'; 1")
        #expect(try await until { try await text().contains("AT 2 AM") })
        #expect(asked == 5) // its own writing isn't new text
        Translate.toggle(t, b)
        #expect(try await until { try await text() == " one at 2 amlet xtwo three" })
        await work.value
        #expect(!t.translated && t.translation == nil)
    }
}

/// YOUTUBE=<video id>: the real site. What it sent, what its player got, and whether the video itself runs.
@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["YOUTUBE"] != nil)) func youtubeLive() async throws {
    let b = Browser(persist: false)
    Agent.browser = b
    Web.reinstall()
    let t = Samesame.Tab(url: nil, lazy: true)
    b.add(t, select: false)
    Stage.hold(t)
    t.webView.load(URLRequest(url: URL(string: "https://www.youtube.com/watch?v=\(ProcessInfo.processInfo.environment["YOUTUBE"]!)")!))
    for i in 1...8 {
        try await Task.sleep(for: .seconds(3))
        if i == 2 { _ = try? await t.webView.callAsyncJavaScript("const v = document.querySelector('video'); v.muted = true; v.play()", contentWorld: .page) }
        print("YOUTUBE", i * 3, try await t.webView.evaluateJavaScript("""
            (() => { const v = document.querySelector('video'), p = document.querySelector('.html5-video-player'); return JSON.stringify({ title: document.title,
              sent: [...document.scripts].some(s => s.textContent.includes('"adPlacements"') || s.textContent.includes('"adSlots"')), got: Object.keys(window.ytInitialPlayerResponse || {}).filter(k => /^ad|playerAds/.test(k)),
              status: window.ytInitialPlayerResponse?.playabilityStatus?.status, ad: p?.classList.contains('ad-showing'), at: v?.currentTime, of: v?.duration }) })()
            """) as? String ?? "")
    }
}
