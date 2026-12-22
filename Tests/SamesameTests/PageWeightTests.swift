import Foundation
import Testing
import WebKit
@testable import Samesame

/// The light version of a site.
@MainActor @Suite(.serialized) struct PageWeightTests {
    @Test func oneSiteManyAddresses() {
        for (address, site) in [("https://www.youtube.com/watch?v=1", "youtube.com"), ("https://m.youtube.com/", "youtube.com"), ("https://music.youtube.com/", "music.youtube.com"), ("https://m.com/", "m.com")] {
            #expect(PageWeight.site(URL(string: address)) == site)
        }
        #expect(PageWeight.full(URL(string: "https://m.youtube.com/watch?v=1")!).absoluteString == "https://www.youtube.com/watch?v=1")
        #expect(PageWeight.full(URL(string: "https://www.reddit.com/r/a")!).absoluteString == "https://www.reddit.com/r/a")
    }

    /// The site is told it's a phone, the page too; off again, neither.
    @Test func phoneOnlyWhereAsked() async throws {
        let p = Process(), out = Pipe()
        p.executableURL = URL(filePath: "/usr/bin/python3")
        p.arguments = ["-I", URL(filePath: #filePath).deletingLastPathComponent().appending(path: "slow-page.py").path]
        p.standardOutput = out
        try p.run()
        defer { p.terminate(); UserDefaults.standard.removeObject(forKey: "siteLight") }
        let lines = Lines(out.fileHandleForReading)
        for _ in 0..<250 where lines.all.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        let b = Browser(persist: false), t = Tab(url: URL(string: "http://127.0.0.1:\(try #require(lines.all.first))/agent")!)
        b.add(t, select: true)
        func agent(_ phone: Bool) async -> Bool {
            for _ in 0..<200 {
                let s = try? await t.webView.evaluateJavaScript("document.readyState == 'complete' && document.body?.dataset.agent ? document.body.dataset.agent + navigator.userAgent : ''") as? String
                if let s, !s.isEmpty, s.contains("iPhone") == phone { return s.components(separatedBy: "iPhone;").count == (phone ? 3 : 1) }
                try? await Task.sleep(for: .milliseconds(20))
            }
            return false
        }
        #expect(await agent(false))
        PageWeight.toggle(t)
        #expect(PageWeight.isLight(t.url))
        #expect(await agent(true))
        PageWeight.toggle(t)
        #expect(!PageWeight.isLight(t.url))
        #expect(await agent(false))
        #expect(try #require(PageWeight.bytes(t.webView)) > 1_000_000)
    }
}
