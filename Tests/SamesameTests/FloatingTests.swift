import AppKit
import Testing
import WebKit
@testable import Samesame

@Test func floatRests() {
    let s = CGRect(x: 0, y: 0, width: 1500, height: 900), f = CGRect(x: 600, y: 600, width: 400, height: 225)
    #expect(FloatingVideo.rest(f, speed: .zero, in: s).corner == "right top" && FloatingVideo.rest(f, speed: .zero, in: s).tuck == nil)
    #expect(FloatingVideo.rest(f, speed: CGVector(dx: -900, dy: -3000), in: s).corner == "left bottom") // thrown there
    #expect(FloatingVideo.rest(f, speed: CGVector(dx: -6000, dy: 0), in: s).tuck == .left)
    #expect(FloatingVideo.rest(f.offsetBy(dx: 720, dy: 0), speed: .zero, in: s).tuck == .right) // more than half of it past the edge
    #expect(FloatingVideo.place(f.size, corner: "left top", in: s) == CGRect(x: 16, y: 659, width: 400, height: 225))
    #expect(FloatControls.clock(3723) == "1:02:03" && FloatControls.clock(65) == "1:05")
}

@Test func colourOfTheTop() throws {
    func picture(_ draw: (CGContext) -> Void) throws -> CGImage {
        let c = try #require(CGContext(data: nil, width: 400, height: 16, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        draw(c)
        return try #require(c.makeImage())
    }
    let bar = try picture { c in
        c.setFillColor(CGColor(srgbRed: 0.2, green: 0, blue: 0.2, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 400, height: 16))
        c.setFillColor(.white); c.fill(CGRect(x: 0, y: 12, width: 400, height: 4)); c.fill(CGRect(x: 20, y: 0, width: 60, height: 16)) // a progress line and a logo
    }
    let color = try #require(Tab.main(bar))
    #expect(abs(color.redComponent - 0.2) < 0.01 && color.greenComponent < 0.01)
    #expect(Tab.main(try picture { c in for x in 0..<400 { c.setFillColor(CGColor(srgbRed: Double(x) / 400, green: 1 - Double(x) / 400, blue: 0, alpha: 1)); c.fill(CGRect(x: x, y: 0, width: 1, height: 16)) } }) == nil) // a rainbow has none
}

extension AgentReachTests {
    /// FLOAT=/path/to/video.mp4: a real video in the real window, and back.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["FLOAT"] != nil)) func floatingLive() async throws {
        Web.install(boosts: [:]) // tells what plays; tests go without
        defer { Web.use([WKUserScript]()) }
        let data = try Data(contentsOf: URL(filePath: ProcessInfo.processInfo.environment["FLOAT"]!)).base64EncodedString()
        let (t, _) = try await open("""
            <body style='margin:0'><video id=v muted src='data:video/mp4;base64,\(data)' style='width:100%'></video><script>
            const k = v.addTextTrack('subtitles', 'English', 'en'); k.mode = 'disabled'; k.addCue(new VTTCue(0, 90, 'Words under the picture')); window.ev = [];
            for (const e of ['enterpictureinpicture', 'leavepictureinpicture', 'pause']) v.addEventListener(e, x => ev.push(e));</script>
            """)
        let float = FloatingVideo.shared
        func js(_ s: String) async throws -> String { "\(try await t.webView.evaluateJavaScript("String(\(s))") ?? "")" }
        func until(_ what: () async throws -> Bool) async throws -> Bool { for _ in 0..<60 { if try await what() { return true }; try await Task.sleep(for: .milliseconds(50)) }; return false }
        func shot(_ name: String) throws {
            guard let n = float.panel?.windowNumber else { return }
            let p = Process()
            p.executableURL = URL(filePath: "/usr/sbin/screencapture")
            p.arguments = ["-x", "-o", "-l\(n)", "/tmp/snap-float-\(name).png"]
            try p.run()
            p.waitUntilExit()
        }
        _ = try await js("v.play() && 1")
        #expect(try await until { try await js("v.currentTime > 0.3") == "true" })
        t.pictureInPicture(true)
        #expect(try await until { float.tab === t && float.isOpen })
        #expect(try await until { try await js("ev[0] === 'enterpictureinpicture' && document.pictureInPictureElement === v") == "true" })
        try await Task.sleep(for: .milliseconds(500))
        try shot("plain")
        float.send("captions")
        float.send("rate", 1.5)
        float.hover = true
        #expect(try await until { float.state.rate == 1.5 && float.state.captionsOn })
        try await Task.sleep(for: .milliseconds(400))
        try shot("controls")
        // The pointer: a button, a double click, a drag let go of in the middle.
        let panel = try #require(float.panel)
        func mouse(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat, clicks: Int = 1) async throws {
            panel.sendEvent(try #require(NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)))
            try await Task.sleep(for: .milliseconds(20))
        }
        let (w, h) = (panel.frame.width, panel.frame.height), home = panel.frame
        try await mouse(.leftMouseDown, w / 2, h / 2)
        try await mouse(.leftMouseUp, w / 2, h / 2)
        #expect(try await until { try await js("v.paused") == "true" })
        for n in [1, 2] { try await mouse(.leftMouseDown, 60, h / 2, clicks: n); try await mouse(.leftMouseUp, 60, h / 2, clicks: n) }
        #expect(try await until { try await js("v.paused") == "false" })
        panel.setFrameOrigin(CGPoint(x: home.minX - 80, y: home.minY + 60))
        try await mouse(.leftMouseDown, 60, h / 2)
        for x in [70, 90, 110] { try await mouse(.leftMouseDragged, CGFloat(x), h / 2) }
        try await mouse(.leftMouseUp, 110, h / 2)
        #expect(try await until { panel.frame == home })
        float.faster(1)
        float.send("seek", 40)
        #expect(try await until { float.state.rate == 1.75 && float.state.time >= 40 })
        float.hover = false
        float.tuck()
        #expect(try await until { float.panel?.frame.width == 26 })
        try shot("tucked")
        #expect(try await js("v.paused") == "false")
        float.untuck()
        #expect(try await until { (float.panel?.frame.width ?? 0) > 200 })
        try await Task.sleep(for: .milliseconds(200))
        try shot("again")
        float.toTab()
        #expect(try await until { !float.isOpen })
        try await Task.sleep(for: .milliseconds(300))
        #expect(try await js("v.paused + ev.filter(e => e !== 'pause').join() + v.webkitPresentationMode") == "falseenterpictureinpicture,leavepictureinpictureinline") // still playing
        t.pictureInPicture(true)
        #expect(try await until { float.tab === t })
        float.stop()
        #expect(try await until { !float.isOpen })
        #expect(try await js("v.paused") == "true")
        _ = try await js("v.play() && 1")
        t.pictureInPicture(true)
        #expect(try await until { float.tab === t })
        t.webView.loadHTMLString("gone", baseURL: nil)
        #expect(try await until { !float.isOpen })
    }

    /// FLOATURL=https://www.youtube.com/watch?v=…: a site's own player, with its own subtitles.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["FLOATURL"] != nil)) func floatingSite() async throws {
        Web.install(boosts: [:])
        defer { Web.use([WKUserScript]()) }
        let (t, _) = try await open("")
        let float = FloatingVideo.shared
        t.load(try #require(URL(string: ProcessInfo.processInfo.environment["FLOATURL"]!)))
        for _ in 0..<40 {
            try await Task.sleep(for: .milliseconds(500))
            _ = try? await t.webView.evaluateJavaScript("(() => { const v = document.querySelector('video'); v.muted = true; v.play(); })()")
            if (try? await t.webView.evaluateJavaScript("document.querySelector('video').currentTime > 1") as? Bool) == true { break }
        }
        t.pictureInPicture(true)
        for _ in 0..<60 where float.tab == nil { try await Task.sleep(for: .milliseconds(50)) }
        #expect(float.tab === t)
        if !float.state.captionsOn { float.send("captions") }
        float.send("seek", 30)
        float.send("rate", 1.25)
        for _ in 0..<50 where float.state.time < 32 { try await Task.sleep(for: .milliseconds(100)) }
        print("FLOAT", float.state, float.panel?.frame ?? .zero)
        float.hover = true
        try await Task.sleep(for: .milliseconds(500))
        let p = Process()
        p.executableURL = URL(filePath: "/usr/sbin/screencapture")
        p.arguments = ["-x", "-o", "-l\(float.panel?.windowNumber ?? 0)", "/tmp/snap-float-site.png"]
        try p.run()
        p.waitUntilExit()
        float.stop()
        for _ in 0..<60 where float.isOpen { try await Task.sleep(for: .milliseconds(50)) }
        #expect(!float.isOpen)
    }
}
