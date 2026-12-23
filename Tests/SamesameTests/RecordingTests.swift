import AppKit
import Testing
import WebKit
@testable import Samesame

@MainActor extension AgentReachTests {
    /// A page in front of nobody that may record, from WebKit's made-up microphone, camera and screen: the Mac's own are never touched.
    func recorder() async throws -> (Samesame.Tab, FrontWindow) {
        let t = Samesame.Tab(url: nil, lazy: true), p = t.webView.configuration.preferences
        try #require(p.responds(to: Selector(("_setMockCaptureDevicesEnabled:"))))
        p.setValue(true, forKey: "mockCaptureDevicesEnabled")
        p.setValue(false, forKey: "mockCaptureDevicesPromptEnabled")
        try #require(p.value(forKey: "mockCaptureDevicesEnabled") as? Bool == true)
        // Nor does macOS's own picker come up: the made-up screen is the answer.
        let picked = Selector(("_setIndexOfGetDisplayMediaDeviceSelectedForTesting:"))
        try #require(t.webView.responds(to: picked))
        t.webView.perform(picked, with: 0 as NSNumber)
        b.add(t, select: true)
        let w = FrontWindow(t.webView)
        t.webView.loadHTMLString("<title>Call</title>", baseURL: URL(string: "https://meet.example/"))
        #expect(try await until(10) { t.title == "Call" && !t.webView.isLoading })
        return (t, w)
    }

    func record(_ t: Samesame.Tab, _ what: String) async throws {
        NSAlert.answer = { $0.buttons.count == 3 ? .alertSecondButtonReturn : .alertFirstButtonReturn } // the whole screen
        let got = try await t.webView.callAsyncJavaScript("try { window.line = await navigator.mediaDevices.\(what); return 'yes' } catch (e) { return e.name + e.message }", contentWorld: .page) as? String
        try #require(got == "yes")
    }

    @Test func tabShowsWhatItRecords() async throws {
        let (t, w) = try await recorder()
        defer { w.close(); NSAlert.answer = nil }
        #expect(!t.isRecording && t.recordingNow == nil)
        try await record(t, "getUserMedia({ audio: true, video: true })")
        #expect(try await until { t.microphone == .active && t.camera == .active })
        // The mark holds back the microphone alone, and gives it back.
        t.toggleRecording()
        #expect(try await until { t.microphone == .muted && t.camera == .active })
        #expect(try await t.webView.callAsyncJavaScript("return line.getAudioTracks()[0].muted + ' ' + line.getVideoTracks()[0].muted", contentWorld: .page) as? String == "true false")
        // Muting the tab's sound leaves that as it is.
        b.toggleMute(t)
        #expect(try await until { t.camera == .active })
        #expect(t.microphone == .muted)
        b.toggleMute(t)
        try await Task.sleep(for: .milliseconds(200))
        #expect(t.microphone == .muted && t.camera == .active)
        t.toggleRecording()
        #expect(try await until { t.microphone == .active })
        _ = try await t.webView.evaluateJavaScript("line.getTracks().forEach(t => t.stop())", in: nil, contentWorld: .page)
        #expect(try await until { !t.isRecording })
        // Only the camera: then the mark is about it. A page put away records nothing.
        try await record(t, "getUserMedia({ video: true })")
        #expect(try await until { t.camera == .active && t.microphone == .none })
        t.toggleRecording()
        #expect(try await until { t.camera == .muted })
        t.unload()
        #expect(!t.isRecording)
    }

    @Test func mutesASite() async throws {
        let key = SiteControls.Switch.muted.rawValue, was = UserDefaults.standard.object(forKey: key)
        defer { UserDefaults.standard.set(was, forKey: key); SiteControls.mutedInPrivate = [:] }
        UserDefaults.standard.removeObject(forKey: key)
        func silent(_ t: Samesame.Tab) -> Bool { t.webView.value(forKey: "mediaMutedState") as? UInt == 1 }
        func open(_ t: Samesame.Tab, _ address: String) async throws {
            let before = t.commits
            t.webView.loadHTMLString("<p>x</p>", baseURL: URL(string: address))
            #expect(try await until { t.commits > before && !t.webView.isLoading })
        }
        let one = try await load("<p>x</p>", "https://loud.example/1"), two = try await load("<p>x</p>", "https://www.loud.example/2"), other = try await load("<p>x</p>", "https://calm.example/")
        b.toggleSiteMute(one)
        #expect(silent(one) && silent(two) && !silent(other))
        // A page that comes to the site later, one that leaves it, and a tab opened next time.
        try await open(other, "https://loud.example/3")
        try await open(two, "https://calm.example/")
        #expect(silent(other) && !silent(two))
        #expect(silent(try await load("<p>x</p>", "https://loud.example/4")))
        // One tab's own muting is another thing: it outlasts the site's.
        b.toggleMute(one)
        b.toggleSiteMute(other)
        #expect(silent(one) && !silent(other) && SiteControls.hosts(.muted).isEmpty)
        b.toggleMute(one)
        #expect(!silent(one))
        // From a private tab nothing is kept.
        let secret = Samesame.Tab(url: nil, lazy: true, isPrivate: true)
        b.add(secret, select: false)
        try await open(secret, "https://loud.example/")
        b.toggleSiteMute(secret)
        #expect(silent(secret) && !silent(one) && SiteControls.hosts(.muted).isEmpty)
        b.shut(secret)
        #expect(SiteControls.mutedInPrivate.isEmpty)
    }
}
