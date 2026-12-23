import Foundation
import WebKit

/// A one-time code out of a notification a page showed (webmail, a messenger): one more source for Autofill, beside the site's authenticator.
/// In memory only, for five minutes or until it is used. Agents never hear of it.
struct MailCode: Equatable {
    let code: String, from: String, date: Date
    /// Sites the message names by address; `bound` says so in as many words ("@github.com #123456").
    var domains: Set<String> = [], bound = false
    /// Sites the user goes to that it names by name, and all of its words.
    var known: [FirstTime.Site] = [], words: Set<String> = []

    static let life = 300.0
    @MainActor private(set) static var all: [MailCode] = []

    // MARK: What it says

    private static let word = #"(?<!\p{L})(?:passcode|codes?|otp|pin|код[а-я]{0,2}|одноразов\p{L}* парол\p{L}*)(?!\p{L})"#
    private static let otherCodes = #"(?:promo|discount|coupon|voucher|gift|zip|postal|area|qr|bar|source|error|country|dress|tracking|product|referral|invite)[ -]?code|(?:промо|штрих|qr)-?код|% off|скидк|код\p{L}? (?:товара|заказа|ошибки|страны|города|скидки|домофона|подъезда)"#
    private static let number = #"(?<![\p{L}\d@_#№+$€£₽*•.-])(?<!\d[.,:/ -])(?:[A-Z]{1,2}-)?(\d{4,8}|\d{3}[ -]\d{3}|(?=[A-Z]*\d)(?=\d*[A-Z])[A-Z\d]{6,8})(?![\p{L}\d_@-])(?![.,:/ ]\d)(?!\s?(?:₽|руб|%|€|\$|usd|eur))"#

    private static func has(_ text: some StringProtocol, _ pattern: String) -> Bool { text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil }

    /// The code in a message that brings one, in English or Russian; nil for prices, orders, dates and every other number.
    static func find(in text: String) -> String? {
        guard !has(text, otherCodes) else { return nil }
        for m in (try? NSRegularExpression(pattern: number))?.matches(in: text, range: NSRange(text.startIndex..., in: text)) ?? [] {
            guard let whole = Range(m.range, in: text), let own = Range(m.range(at: 1), in: text) else { continue }
            let code = text[own].filter { $0 != " " && $0 != "-" }, before = text[..<whole.lowerBound].suffix(60), after = text[whole.upperBound...].prefix(60)
            if has(before, #"(?:order|заказ\p{L}*|ending in|ends in|card|карт\p{L}*|account|сч[её]т\p{L}*|invoice|phone|тел\p{L}*\.?|call|ticket|№|\bno\.?)\s*[:#*]*\s*$"#) { continue }
            if code.count == 4, code.hasPrefix("19") || code.hasPrefix("20"), !has(before, word + #"[^\p{L}\d]{0,4}(?:(?:is|это)[^\p{L}\d]{0,3})?$"#) { continue } // a year
            if has(before, word + #"[\s\S]{0,45}$"#) || has(after, #"^\s*(?:is|это|ваш|your|[-–—:])(?!\p{L})[^.!?\n]{0,45}"# + word)
                || has(before, #"(?:use|enter|введите|используйте|укажите)\s*$"#), has(text, word) || has(after, #"^\s*(?:to|для|чтобы) (?:verify|sign|log|confirm|подтвер|вход|войти)"#) { return code }
        }
        return nil
    }

    /// Words sites are named by and messages are written with.
    private static let ordinary = Set(FirstTime.extras + ["code", "codes", "mail", "email", "your", "this", "here", "confirm", "sign", "hello", "never", "please", "enter", "someone"])

    @MainActor init?(title: String, body: String, from host: String, sites: () -> [FirstTime.Site]) {
        let text = title + "\n" + body
        (from, date) = (host, .now)
        if let m = text.firstMatch(of: /@([A-Za-z0-9.-]+\.[A-Za-z]{2,}) #([A-Za-z0-9]{4,10})\b/) {
            (code, domains, bound) = (String(m.2), [registrable(String(m.1))], true)
            return
        }
        guard let found = Self.find(in: text) else { return nil }
        code = found
        // Addresses of senders count, "sent to me@example.com" doesn't.
        for m in text.lowercased().matches(of: /([a-z0-9._+-]+@)?((?:[\p{L}0-9-]+\.)+\p{L}{2,})/) {
            if let user = m.1, user.firstMatch(of: /no.?reply|notif|support|secur|account|verif|info|team|auth|login|service/) == nil { continue }
            if isPublicSuffix(String(m.2.split(separator: ".").last!)) == true { domains.insert(registrable(String(m.2))) }
        }
        let all = text.split { !$0.isLetter && !$0.isNumber && $0 != "-" }
        words = Set(all.map { $0.lowercased() })
        let names = Set(all.filter { $0.contains(where: \.isUppercase) }.map { $0.lowercased() }).subtracting(Self.ordinary)
        known = names.isEmpty ? [] : sites().filter { $0.name.count > 3 && names.contains($0.name) }
    }

    /// Whether `host` may have it. True: the message is about this site. Nil: it names none.
    func fits(_ host: String) -> Bool? {
        let site = FirstTime.Site(host)
        if domains.contains(site.domain) || known.contains(where: { $0.domain == site.domain }) { return true }
        // Named without an address, and not after a site of that name the user goes to.
        if !bound, site.name.count > 2, !Self.ordinary.contains(site.name), words.contains(site.name), !known.contains(where: { $0.name == site.name }) { return true }
        return domains.isEmpty && known.isEmpty ? nil : false
    }

    // MARK: From a notification to a field

    /// Codes can come: some site may show notifications, and forms are filled in.
    @MainActor static var expected: Bool { SitePermissions.all.contains { $0.value && $0.key.hasSuffix("|" + Notify.kind) } }

    @MainActor static func heard(_ title: String, _ body: String, from host: String, in tab: Tab) {
        guard Prefs.on(Autofill.on), !tab.isPrivate, !tab.agent, let browser = tab.browser,
              let new = MailCode(title: title, body: body, from: host, sites: { Set(browser.historyStore.hosts().filter(\.before).map { registrable($0.host) }).map { FirstTime.Site(domain: $0) } }) else { return }
        all = [new] + all.filter { $0.code != new.code }.prefix(4)
        Task {
            try? await Task.sleep(for: .seconds(life))
            all.removeAll { $0.date.timeIntervalSinceNow <= -life }
        }
        // Whoever already stands in the field wouldn't think of clicking it.
        let front = browser.store.front
        guard let open = front.selected, open.isLoaded, let site = open.webView.url?.host(), !offers(for: site, in: open).isEmpty else { return }
        Task {
            guard (try? await open.webView.evaluateJavaScript("window.__ssAf?.() === true", contentWorld: .defaultClient)) as? Bool == true else { return }
            front.show(L("Click the field for the code from \(host)"))
        }
    }

    /// Those `host` may have, the ones about it first. None on a page an agent works on, nor on one that looks like another site.
    @MainActor static func offers(for host: String, in tab: Tab) -> [MailCode] {
        let fresh = all.filter { $0.date.timeIntervalSinceNow > -life }
        guard !fresh.isEmpty, !tab.agent, tab.browser?.mistaken(host) == nil else { return [] }
        return fresh.filter { $0.fits(host) == true } + fresh.filter { $0.fits(host) == nil }
    }

    @MainActor func use() -> String {
        Self.all.removeAll { $0 == self }
        return code
    }
}
