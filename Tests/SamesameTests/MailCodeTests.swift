import Testing
import UserNotifications
import WebKit
@testable import Samesame

@Test func codesInMessages() {
    for (text, code) in [
        "GitHub\n[GitHub] Please verify your device. Verification code: 482913": "482913", "Google\n482913 is your Google verification code": "482913", "Google\nG-482913 is your Google verification code.": "482913",
        "Slack\nSlack confirmation code: 482-913": "482913", "Bank\nYour one-time passcode is 4829. It expires in 10 minutes.": "4829", "Shop\nUse 482913 to verify your email": "482913",
        "Steam\nYour login code\n\nX7K2QD": "X7K2QD", "Bank\nCode for card ending in 4242: 883311": "883311", "Order 7777123. Your code: 482913": "482913", "Your code is 2024": "2024", "123456 is your code. Questions? Call 8005550": "123456",
        "Госуслуги\nКод подтверждения: 482913. Никому его не сообщайте": "482913", "Сбер\n482913 — ваш код для входа": "482913", "Банк\nНикому не говорите код! Ваш код 4829 для карты *1234": "4829", "Введите 482 913 в поле. Это код для входа": "482913",
        "Одноразовый пароль 48291": "48291", "Банк\nКод 482913. Покупка на 5000 руб.": "482913",
    ] { #expect(MailCode.find(in: text) == code, "\(text)") }
    for text in [
        "Ann\nSee you at 18:30 on 12.05.2025", "Shop\nOrder 482913 has shipped", "Shop\nYour promo code SAVE20: 1500 off", "Use code 482913 for a discount code", "Zip code 94107 is needed", "Fix error code 5003", "Код товара 482913", "Промокод 482913 на скидку",
        "Your code review from 2024 is ready", "The code costs $4500", "Код за 5000 руб.", "Room 482913", "Use code 482913 to get 20% off", "My number is +7 999 123 4567, code later", "Заказ 482913 готов, код домофона 1234", "decode 482913", "",
    ] { #expect(MailCode.find(in: text) == nil, "\(text): \(MailCode.find(in: text) ?? "")") }
}

@MainActor @Test func codesKnowTheirSite() throws {
    let goes = ["github.com", "paypal.com", "amazon.com"].map { FirstTime.Site($0) }
    func fits(_ title: String, _ body: String, _ host: String) throws -> Bool? { try #require(MailCode(title: title, body: body, from: "mail.example", sites: { goes })).fits(host) }
    #expect(try fits("GitHub", "Your code is 482913", "github.com") == true)
    #expect(try fits("GitHub", "Your code is 482913", "gitlab.com") == false)
    #expect(try fits("PayPal", "Your code is 482913", "paypal.top") == false) // the name, but not the site they go to
    #expect(try fits("Figma", "Your code is 482913", "www.figma.com") == true) // not been there: told by the name
    #expect(try fits("noreply@figma.com", "Your code is 482913", "evil.example") == false)
    #expect(try fits("noreply@figma.com", "Your code is 482913", "accounts.figma.com") == true)
    #expect(try fits("Sign in", "Your code 482913 was sent to me@acme.com", "shop.example") == nil) // names nobody
    #expect(try fits("GitHub", "Secure your account: code 482913", "secure.com") == false) // an ordinary word is no name
    #expect(try fits("x", "482913 is your code.\n\n@github.com #482913", "github.com") == true)
    #expect(try fits("Figma", "482913 is your code.\n\n@github.com #482913", "figma.com") == false)
}

/// The field gets it, box by box where there is one for each digit; asked again when there was nothing yet.
@MainActor @Test func codesGoIntoTheirFields() async throws {
    var answer: Any? = false, asked = 0
    let page = try await Page(Autofill.script, "ssAutofill", """
        <form><input id=c name=code placeholder="Код из письма"><input id=n name=nick></form><form>\((0..<6).map { "<input id=b\($0) name=otp-\($0) maxlength=1>" }.joined())</form>
        """) { _ in asked += 1; return answer }
    func click(_ id: String) async throws { try await page.run("document.getElementById('\(id)').dispatchEvent(new MouseEvent('mousedown', { bubbles: true }))") }
    try await click("c")
    answer = ["one-time-code": "482913"]
    #expect(try await page.js("window.__ssAf()") as? Bool == false)
    try await page.run("c.focus()")
    #expect(try await page.js("window.__ssAf()") as? Bool == true)
    try await click("c")
    #expect(asked == 2)
    #expect(try await page.js("c.value + n.value") as? String == "482913")
    let boxes = try await Page(Autofill.script, "ssAutofill", "<form>\((0..<6).map { "<input id=b\($0) name=otp-\($0) maxlength=1>" }.joined())</form>") { _ in answer }
    try await boxes.run("b0.dispatchEvent(new MouseEvent('mousedown', { bubbles: true }))")
    #expect(try await boxes.js("[...document.querySelectorAll('input')].map(i => i.value).join(',')") as? String == "4,8,2,9,1,3")
}

@MainActor extension AgentReachTests {
    @Test func codesFromNotifications() async throws {
        let before = SitePermissions.all, deliver = Notify.deliver
        defer { UserDefaults.standard.set(before, forKey: Prefs.sitePermissions); Web.reinstall(); Notify.deliver = deliver; MailCode.all.forEach { _ = $0.use() } }
        Notify.deliver = { _ in }
        SitePermissions.set("mail.example|notifications", true)
        #expect(Autofill.active)
        b.historyStore.merge([Visit(url: URL(string: "https://github.com/")!, title: "", count: 9, last: .now - 9e6)])
        let mail = try await load("<title>Mail</title>", "https://mail.example/")
        func comes(_ title: String, _ body: String) async throws { _ = try await mail.webView.evaluateJavaScript("new Notification('\(title)', { body: '\(body)' }); 1", contentWorld: .page) }
        func offers(_ host: String, _ t: Samesame.Tab) -> [String] { Autofill.offer("code", host: host, in: t).map(\.title) }

        try await comes("Ann", "Lunch at 1230?")
        try await comes("GitHub", "Your code is 482913")
        #expect(try await until { !MailCode.all.isEmpty })
        try await comes("Shop", "Your code is 771100")
        #expect(try await until { MailCode.all.count == 2 })
        let page = Samesame.Tab(url: nil, lazy: true)
        b.add(page, select: false)
        #expect(offers("github.com", page) == ["Code 482913 from mail.example", "Code 771100 from mail.example"]) // its own first
        #expect(offers("bank.example", page) == ["Code 771100 from mail.example"])
        #expect(offers("githud.com", page).count == 1 && offers("g1thub.com", page).isEmpty)
        // Nothing for agents, and what Blue put into a field they see as dots.
        page.agent = true
        #expect(offers("github.com", page).isEmpty)
        page.agent = false
        #expect(Autofill.offer("code", host: "github.com", in: page)[0].fields() == ["one-time-code": "482913"])
        #expect(offers("github.com", page).count == 1) // used once
        let (t, call) = try await open("<input id=c name=nick aria-label=Nick><p id=p></p>")
        _ = try await t.webView.evaluateJavaScript("c.__ssCode = true; c.value = '482913'; p.textContent = 'You typed 482913'; 1", contentWorld: .defaultClient)
        let seen = try await call("snapshot", [:]) + call("text", [:])
        #expect(seen.contains("Nick") && !seen.contains("482913"))
        // Not from an agent's page, nor from a private one.
        mail.agent = true
        try await comes("GitHub", "Your code is 111222")
        mail.agent = false
        let secret = Samesame.Tab(url: nil, isPrivate: true)
        b.add(secret, select: false)
        MailCode.heard("GitHub", "Your code is 111333", from: "mail.example", in: secret)
        #expect(!MailCode.all.contains { $0.code.hasPrefix("111") })
    }
}
