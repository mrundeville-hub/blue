import SwiftUI
import WebKit

// "You usually go to paypal.com. This is paypa1.com": said at the password field of a site nobody has been to from here, when its name
// is made to look like one the user does go to. All of it is worked out on this Mac, from the history, bookmarks and names of sites with a
// saved password. Rare on purpose: a warning people are used to is no warning.

enum FirstTime {
    struct Site: Equatable {
        /// "paypal.co.uk": "paypal" and "co.uk".
        let domain: String, name: String, ending: String
        /// The name as the eye takes it.
        let looks: String
        /// Anyone can have a name under it at once: pages.dev, github.io. Not co.uk or com.br.
        let hosting: Bool

        init(_ host: String) { self.init(domain: registrable(host)) }
        init(domain: String) {
            self.domain = domain
            let end = domain.firstIndex(of: ".") ?? domain.endIndex
            let own = domain.hasPrefix("xn--") ? URLComponents(string: "https://" + domain)?.host ?? domain : domain
            name = String(own.prefix { $0 != "." }).lowercased()
            ending = String(domain[end...].dropFirst())
            looks = FirstTime.looks(name)
            let parts = ending.split(separator: ".")
            hosting = parts.count > 1 && (parts.last!.count > 2 && !parts.last!.hasPrefix("xn--") || parts[parts.count - 2].count > 4)
        }
    }

    /// Letters drawn alike become one: "раypа1" and "paypal" are the same, "rn" is "m".
    static func looks(_ name: String) -> String {
        var out: [UInt8] = []
        for c in (name.utf8.allSatisfy { $0 < 128 } ? name : String(name.folding(options: .diacriticInsensitive, locale: nil).map { alike[$0] ?? $0 })).utf8 {
            switch (out.last, c) {
            case (UInt8(ascii: "r"), UInt8(ascii: "n")): out[out.count - 1] = UInt8(ascii: "m")
            case (UInt8(ascii: "v"), UInt8(ascii: "v")): out[out.count - 1] = UInt8(ascii: "w")
            case (_, UInt8(ascii: "0")): out.append(UInt8(ascii: "o"))
            case (_, UInt8(ascii: "1")), (_, UInt8(ascii: "i")): out.append(UInt8(ascii: "l"))
            default: out.append(c)
            }
        }
        return String(decoding: out, as: UTF8.self)
    }
    private static let alike = Dictionary(uniqueKeysWithValues: zip("аɑαеοоσрρсϲуγхχкκмтτнпгвьіїιıјѕԛԝѡһԁӏłνѵոօսɡցøđ",
                                                                    "aaaeoooppccyyxxkkmtthnrbbiiiijsqwwhdllvvnouggod"))

    /// What pretenders put beside a name, with or without a hyphen.
    private static let extras = ["login", "signin", "secure", "security", "verify", "verification", "support", "account", "accounts", "auth", "update", "wallet", "help", "service", "official", "id", "my"]

    /// Which of `known` (the most visited first) `host` could be taken for. Whoever calls knows that the user hasn't been there.
    static func mistaken(_ host: String, for known: [Site]) -> Site? {
        let host = host.lowercased(), new = Site(host)
        guard !new.ending.isEmpty, !known.contains(where: { $0.domain == new.domain }) else { return nil }
        // paypal.com.example.net, paypal.com-login.net. But amazon.com.br is what is registered there.
        let before = "." + host.dropLast(new.domain.count), whole = "." + host
        if let k = known.first(where: { before.contains("." + $0.domain + ".") || whole.contains("." + $0.domain + "-") }) { return k }
        // Under other endings a name is mostly the same company abroad, or another one with as good a right to it.
        guard new.hosting || !known.contains(where: { $0.name == new.name }) else { return nil }
        let without = Set(extras.flatMap { [new.name.hasPrefix($0) ? String(new.name.dropFirst($0.count)) : "", new.name.hasSuffix($0) ? String(new.name.dropLast($0.count)) : ""] })
        let odd = new.name.contains { "01".contains($0) || !$0.isASCII }
        return known.first { k in
            guard k.name.count >= 4, !k.hosting, !extras.contains(k.name) else { return false }
            // Their own pages on such a hosting, once the user goes to one.
            func own() -> Bool { new.hosting && known.contains { $0.ending == new.ending && has($0.looks, k.looks) } }
            if k.looks == new.looks { return (odd || new.hosting || k.looks.count >= 6) && !own() } // "modem" is a word, and so is "modern"
            if k.name.count >= 5, has(new.looks, k.looks) || without.contains(k.name) { return !own() }
            return k.name.count >= 6 && k.ending == new.ending && (slipped(new.name, k.name) || new.name.replacingOccurrences(of: "-", with: "") == k.name)
        }
    }

    /// "paypal" is a word of "my-paypal-login".
    private static func has(_ name: String, _ word: String) -> Bool { name == word || name.contains("-") && ("-" + name + "-").contains("-" + word + "-") }

    /// Two neighbours swapped, a letter left out, or one doubled. Not the first one left out, nor a last "s": those make other words (canvas, canva).
    /// Nor one letter for another: github and gitlab are that close.
    static func slipped(_ new: String, _ known: String) -> Bool {
        let a = Array(new), b = Array(known), i = zip(a, b).prefix { $0 == $1 }.count
        switch a.count - b.count {
        case 0: return i + 1 < a.count && a[i] == b[i + 1] && a[i + 1] == b[i] && a[(i + 2)...] == b[(i + 2)...]
        case -1: return i > 0 && !(i == b.count - 1 && b[i] == "s") && a[i...] == b[(i + 1)...]
        case 1: return i > 0 && a[i] == a[i - 1] && a[(i + 1)...] == b[i...]
        default: return false
        }
    }

    /// Those the user closed it on.
    @MainActor static var fine: Set<String> = []
}

extension Browser {
    /// The site the user goes to that `host` could be taken for, if they haven't been to `host` before today.
    func mistaken(_ host: String) -> FirstTime.Site? {
        let new = registrable(host)
        guard !Agent.isLocal(host), !FirstTime.fine.contains(new) else { return nil }
        let past = historyStore.hosts().filter(\.before)
        guard !past.contains(where: { $0.host == new || $0.host.hasSuffix("." + new) }) else { return nil }
        var visits: [String: Int] = [:]
        for h in past { visits[registrable(h.host), default: 0] += h.count }
        visits = visits.filter { $0.value > 2 } // once or twice isn't "usually"
        for host in bookmarks.compactMap({ $0.url.host() }) + Passwords.hosts() { visits[registrable(host), default: 0] += 1000 }
        guard visits[new] == nil else { return nil }
        return FirstTime.mistaken(host, for: visits.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map { FirstTime.Site(domain: $0.key) })
    }
}

extension Tab {
    /// The user went into a sign-in form; `place` is its password field on the page, nil in a frame. True when there is something to say.
    func atSignIn(_ place: CGRect?) -> Bool {
        closeFirstTime()
        guard let host = webView.url?.host(), let usual = browser?.mistaken(host) else { return false }
        let this = registrable(host)
        let card = NSHostingView(rootView: FirstTimeCard(usual: usual.domain, this: this) { [weak self] in
            FirstTime.fine.insert(this)
            self?.closeFirstTime()
        })
        card.setFrameSize(card.fittingSize)
        card.sizingOptions = []
        webView.addSubview(card)
        firstTime = card
        moveFirstTime(place)
        NSAccessibility.post(element: card, notification: .announcementRequested, userInfo: [.announcement: L("You usually go to \(usual.domain). This is \(this)."), .priority: NSAccessibilityPriorityLevel.high.rawValue])
        return true
    }

    /// Beside the field: right of it, else left, else under it. Always in sight.
    func moveFirstTime(_ place: CGRect?) {
        guard let card = firstTime else { return }
        let size = card.frame.size, all = webView.bounds, z = webView.pageZoom
        var at = CGPoint(x: (all.width - size.width) / 2, y: 8)
        if let p = place?.applying(.init(scaleX: z, y: z)) {
            at = p.maxX + 12 + size.width <= all.width - 8 ? CGPoint(x: p.maxX + 12, y: p.midY - size.height / 2)
                : p.minX - 12 - size.width >= 8 ? CGPoint(x: p.minX - 12 - size.width, y: p.midY - size.height / 2) : CGPoint(x: p.midX - size.width / 2, y: p.maxY + 8)
        }
        card.setFrameOrigin(CGPoint(x: max(8, min(at.x, all.width - size.width - 8)), y: max(8, min(at.y, all.height - size.height - 8))))
    }

    func closeFirstTime() { firstTime?.removeFromSuperview(); firstTime = nil }
}

/// Lies over the page, out of its reach: the page neither sees it nor can cover it.
struct FirstTimeCard: View {
    let usual: String, this: String
    let close: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            Icon("warning-fill", size: 16).foregroundStyle(.orange).padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                Text("You usually go to **\(usual)**.")
                Text("This is **\(this)**.")
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button(action: close) { Icon("x", size: 11) }.buttonStyle(Lit(side: 22)).help("Close").accessibilityLabel("Close")
        }
        .font(.system(size: 13))
        .padding(.leading, 12).padding([.trailing, .vertical], 9)
        .frame(width: 320)
        .panel(.rect(cornerRadius: 12))
        .padding(6)
    }
}
