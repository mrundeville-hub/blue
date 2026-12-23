import AppKit
import Testing
@testable import Samesame

@MainActor extension AgentReachTests {
    /// The item and the link it would send. Nothing is added to the list of whoever runs this.
    @Test func sendsCleanLinkToPhone() {
        let service = ReadingList.add
        defer { ReadingList.add = service }
        var sent: [URL] = []
        ReadingList.add = { url, _ in sent.append(url); return true }
        let t = Samesame.Tab(url: nil, lazy: true)
        t.url = URL(string: "https://shop.example/lamp?utm_source=mail&id=7")
        b.add(t, select: true)
        func press() { CommandBar.commands(b, matching: "iphone").first?.action?() }
        #expect(sent.isEmpty)
        press()
        #expect(sent.map(\.absoluteString) == ["https://shop.example/lamp?id=7"])
        #expect(b.toast?.contains("Safari") == true) // where it stands, too
        for other in ["samesame://settings", "file:///etc/hosts"] { t.url = URL(string: other); press() }
        #expect(sent.count == 1)
        #expect(NSSharingService(named: .addToSafariReadingList)?.canPerform(withItems: sent) == true)
    }
}
