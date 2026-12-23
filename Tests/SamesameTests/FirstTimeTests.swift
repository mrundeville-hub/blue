import SwiftUI
import Testing
import WebKit
@testable import Samesame

/// Names made to look like a site the user goes to, and ordinary ones that merely look close.
@Test func namesTakenForOthers() {
    let goes = ["paypal.com", "github.com", "google.com", "facebook.com", "amazon.com", "microsoft.com", "instagram.com", "sberbank.ru", "steamcommunity.com", "canvas.com", "ebay.com", "vk.com", "x.com", "apple.com",
                "booking.com", "сбербанк.рф", "mail.ru", "login.com", "modern.com", "yandex-team.ru"].map { FirstTime.Site($0) }
    for (host, usual) in [
        "paypa1.com": "paypal.com", "www.paypai.com": "paypal.com", "paypa1.net": "paypal.com", "p\u{430}ypal.com": "paypal.com", "xn--pypal-4ve.com": "paypal.com", "g00gle.com": "google.com", "amaz0n.com": "amazon.com",
        "rnicrosoft.com": "microsoft.com", "lnstagram.com": "instagram.com", "instagrarn.com": "instagram.com", "eb\u{430}y.com": "ebay.com", "app1e.com": "apple.com", "páypal.com": "paypal.com", "facebооk.com": "facebook.com",
        "сбербaнк.рф": "сбербанк.рф", // one Latin letter
        "gihtub.com": "github.com", "githb.com": "github.com", "gogle.com": "google.com", "paypa.com": "paypal.com", "facebok.com": "facebook.com", "amazzon.com": "amazon.com", "paypall.com": "paypal.com", "pay-pal.com": "paypal.com",
        "steamcomunity.com": "steamcommunity.com", "steamcommuntiy.com": "steamcommunity.com",
        "paypal-login.com": "paypal.com", "login-paypal.net": "paypal.com", "secure-paypa1-help.com": "paypal.com", "paypal-com.top": "paypal.com", "paypallogin.com": "paypal.com", "secureapple.com": "apple.com", "my-yandex-team.ru": "yandex-team.ru",
        "paypal.com.example.net": "paypal.com", "www.paypal.com.example.net": "paypal.com", "login.vk.com.example.net": "vk.com", "x.com.example.net": "x.com", "paypal.com-login.net": "paypal.com",
        "paypal.pages.dev": "paypal.com", "paypal-login.web.app": "paypal.com", "g00gle.github.io": "google.com",
    ] { #expect(FirstTime.mistaken(host, for: goes)?.domain == usual, "\(host)") }
    for host in [
        "gitlab.com", "github.io", "bitbucket.org", "paypal.com", "www.paypal.com", "accounts.google.com", // others, and the very sites
        "google.de", "amazon.co.uk", "amazon.com.br", "www.amazon.com.tr", "ebay.com.au", "paypal.me", "github.dev", // the same name elsewhere
        "canva.com", "modem.com", "cooking.com", "applebees.com", "gmail.com", "email.ru", "facetime.com", "aypal.com", "amazing.com", "steampowered.com", "githubcopilot.com",
        "ok.ru", "vc.ru", "vk.ru", "xx.com", "ebey.com", "mall.ru", "my-login.com", "login-id.com", "сбер.рф", // short names, and words sites share
        "paypal.okta.com", "google.zendesk.com", "example.net", "localhost", "", "com",
    ] { #expect(FirstTime.mistaken(host, for: goes) == nil, "\(host): \(FirstTime.mistaken(host, for: goes)?.domain ?? "")") }
    // Well known both, and the user knows only one.
    #expect(FirstTime.mistaken("github.com", for: [.init("gitlab.com")]) == nil && FirstTime.mistaken("figma.com", for: [.init("sigma.com")]) == nil && FirstTime.mistaken("vimeo.com", for: [.init("venmo.com")]) == nil)
    // Their own pages on a hosting, once they go to one of them; the name elsewhere, once they go there.
    #expect(FirstTime.mistaken("shopify-git-two.vercel.app", for: [.init("shopify.com")]) != nil)
    #expect(FirstTime.mistaken("shopify-git-two.vercel.app", for: [.init("shopify.com"), .init("shopify-git-one.vercel.app")]) == nil)
    #expect(FirstTime.mistaken("flickr.com", for: [.init("flicker.com"), .init("flickr.net")]) == nil)
}

@MainActor extension AgentReachTests {
    /// Three visits a month ago make a site usual; the visit under way doesn't make one known.
    private func been(_ b: Browser, _ sites: [String], days: Double = 30, count: Int = 3) {
        b.historyStore.merge(sites.map { Visit(url: URL(string: "https://\($0)/")!, title: "", count: count, last: .now - days * 86400) })
    }

    @Test func whereTheUserHasBeen() {
        let hosts = Passwords.hosts
        defer { Passwords.hosts = hosts; FirstTime.fine = [] }
        been(b, ["www.paypal.com", "google.com", "gogle.com"])
        been(b, ["github.com"], count: 1)
        #expect(b.mistaken("paypa1.com")?.domain == "paypal.com")
        b.historyStore.record(URL(string: "https://paypa1.com/")!, title: "Welcome") // its first page, a moment ago
        #expect(b.mistaken("login.paypa1.com")?.domain == "paypal.com")
        #expect(b.mistaken("gogle.com") == nil) // been there
        #expect(b.mistaken("githb.com") == nil) // once isn't usually
        #expect(b.mistaken("paypal.lan") == nil && b.mistaken("192.168.1.1") == nil)
        // Not the other way round after three looks at the false one.
        for _ in 0..<5 { b.historyStore.record(URL(string: "https://faceb00k.com/")!, title: "") }
        #expect(b.mistaken("facebook.com") == nil)
        // A saved password says as much as many visits, and a site with one is known.
        Passwords.hosts = { ["github.com", "login.paypa1.com"] }
        #expect(b.mistaken("githb.com")?.domain == "github.com" && b.mistaken("paypa1.com") == nil)
        Passwords.hosts = { [] }
        FirstTime.fine = ["paypa1.com"] // closed there
        #expect(b.mistaken("paypa1.com") == nil)
        // Numbers of rows set free by clearing go to new pages.
        FirstTime.fine = []
        b.historyStore.clear()
        been(b, ["paypal.com"])
        b.historyStore.record(URL(string: "https://paypa1.com/")!, title: "")
        #expect(b.mistaken("paypa1.com") != nil)
    }

    @Test func saidAtThePasswordField() async throws {
        defer { FirstTime.fine = [] }
        been(b, ["paypal.com"])
        let form = "<body style='margin:0;height:3000px'><form style='position:absolute;left:40px;top:100px'><input id=u type=email><br><input id=p type=password style='width:200px;height:20px'></form>"
        let t = try await load(form, "http://paypa1.com/login")
        _ = try await t.webView.evaluateJavaScript("u.focus()")
        try await Task.sleep(for: .milliseconds(200))
        #expect(t.firstTime == nil) // nobody looks at an agent's page
        let w = FrontWindow(t.webView)
        defer { w.close() }
        w.setContentSize(NSSize(width: 700, height: 500))
        _ = try await t.webView.evaluateJavaScript("u.blur(); u.focus()")
        #expect(try await until { t.firstTime != nil })
        let card = try #require(t.firstTime)
        #expect(card.superview === t.webView && card.frame.width > 250 && card.frame.height > 40)
        #expect(card.frame.minX >= 240 && card.frame.midY > 100 && card.frame.midY < 150 && card.frame.maxX <= 700)
        #expect(t.webView.hitTest(t.webView.convert(CGPoint(x: card.frame.maxX - 22, y: card.frame.midY), to: t.webView.superview))?.isDescendant(of: card) == true) // it can be closed
        _ = try await t.webView.evaluateJavaScript("scrollTo(0, 60)")
        #expect(try await until { card.frame.midY < 90 }) // it goes along
        #expect(try await t.webView.evaluateJavaScript("document.body.innerText.includes('usually')") as? Bool == false)
        _ = try await t.webView.evaluateJavaScript("p.remove()")
        #expect(try await until { t.firstTime == nil }) // and goes with it
        #expect(FirstTime.Site("paypa1.com").domain != FirstTime.Site("paypal.com").domain) // what passwords are offered by
        // Another page, another site.
        let before = t.commits
        t.webView.loadHTMLString(form, baseURL: URL(string: "https://example.com/"))
        #expect(try await until { t.commits > before && t.firstTime == nil && !t.webView.isLoading })
        _ = try await t.webView.evaluateJavaScript("p.focus()")
        try await Task.sleep(for: .milliseconds(200))
        #expect(t.firstTime == nil)
    }
}
