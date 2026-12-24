import CryptoKit
import Security
import SwiftUI
import WebKit

/// Addresses, cards and one-time codes, kept as one item in the login Keychain. A click into a field that wants one
/// offers it, like passwords; cards and codes ask for Touch ID. The security code of a card is never kept.
struct Person: Codable, Identifiable, Equatable {
    var id = UUID()
    var name = "", email = "", phone = "", company = "", street = "", more = "", city = "", region = "", zip = "", country = ""
    var isEmpty: Bool { fields.values.allSatisfy(\.isEmpty) }

    /// By the names the page side uses (HTML's autocomplete tokens).
    var fields: [String: String] {
        let parts = name.split(separator: " ", maxSplits: 1).map(String.init)
        return ["name": name, "given-name": parts.first ?? "", "family-name": parts.count > 1 ? parts[1] : "", "email": email, "tel": phone, "organization": company,
                "street-address": more.isEmpty ? street : street + ", " + more, "address-line1": street, "address-line2": more,
                "address-level2": city, "address-level1": region, "postal-code": zip, "country": country]
    }
}

struct Card: Codable, Identifiable, Equatable {
    var id = UUID()
    var name = "", number = "", month = "", year = ""
    var digits: String { number.filter(\.isNumber) }
    var last4: String { String(digits.suffix(4)) }
    var fields: [String: String] {
        let m = month.count == 1 ? "0" + month : month, y = year.count == 2 ? "20" + year : year
        return ["cc-name": name, "cc-number": digits, "cc-exp": "\(m)/\(y.suffix(2))", "cc-exp-month": m, "cc-exp-year": y]
    }
    /// The check digit every card number has.
    static func isValid(_ digits: String) -> Bool {
        guard (12...19).contains(digits.count), digits.allSatisfy({ $0.isASCII && $0.isNumber }) else { return false }
        return digits.reversed().enumerated().reduce(0) { sum, d in
            let n = d.element.wholeNumberValue! * (d.offset % 2 == 1 ? 2 : 1)
            return sum + (n > 9 ? n - 9 : n)
        } % 10 == 0
    }
}

/// A site's authenticator (TOTP, RFC 6238).
struct CodeSource: Codable, Identifiable, Equatable {
    var id = UUID()
    var host: String, user = "", secret: String
    var digits = 6, period = 30, algorithm = "SHA1"

    /// An otpauth:// link (what the QR code says), or just the secret, for `host`.
    init?(_ text: String, host: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        (self.host, secret) = (host, t)
        if let c = URLComponents(string: t), c.scheme == "otpauth" {
            let q = Dictionary((c.queryItems ?? []).map { ($0.name.lowercased(), $0.value ?? "") }) { a, _ in a }
            guard c.host == "totp", let s = q["secret"] else { return nil }
            secret = s
            digits = q["digits"].flatMap(Int.init) ?? 6
            period = q["period"].flatMap(Int.init) ?? 30
            algorithm = q["algorithm"]?.uppercased() ?? "SHA1"
            user = c.path.split(separator: ":").last.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "/ ")) } ?? ""
        }
        guard (6...8).contains(digits), (10...300).contains(period), ["SHA1", "SHA256", "SHA512"].contains(algorithm), !(Self.base32(secret) ?? Data()).isEmpty else { return nil }
    }

    static func base32(_ s: String) -> Data? {
        let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")
        var bits = 0, held = 0, out = Data()
        for c in s.uppercased() where c != " " && c != "-" && c != "=" {
            guard let v = letters.firstIndex(of: c) else { return nil }
            bits = (bits << 5 | v) & 0xFFFF
            held += 5
            if held >= 8 { held -= 8; out.append(UInt8(bits >> held & 0xFF)) }
        }
        return out
    }

    func code(at now: Date = .now) -> String {
        guard let secret = Self.base32(secret) else { return "" }
        let key = SymmetricKey(data: secret), step = withUnsafeBytes(of: UInt64(now.timeIntervalSince1970 / Double(period)).bigEndian) { Data($0) }
        let mac: [UInt8] = switch algorithm {
        case "SHA256": Array(HMAC<SHA256>.authenticationCode(for: step, using: key))
        case "SHA512": Array(HMAC<SHA512>.authenticationCode(for: step, using: key))
        default: Array(HMAC<Insecure.SHA1>.authenticationCode(for: step, using: key))
        }
        let at = Int(mac.last! & 0xF)
        let n = mac[at..<at + 4].reduce(0) { $0 << 8 | UInt32($1) } & 0x7FFF_FFFF
        let s = String(n % UInt32(pow(10, Double(digits))))
        return String(repeating: "0", count: digits - s.count) + s
    }
}

@MainActor
enum Autofill {
    struct Wallet: Codable, Equatable { var people: [Person] = [], cards: [Card] = [], codes: [CodeSource] = [] }
    static let on = "fillForms"

    private static let item: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "app.samesame.autofill", kSecAttrAccount: "wallet"]

    /// Read once, then kept: every page load asks whether there's anything to offer.
    static var wallet: Wallet = load() {
        didSet {
            guard wallet != oldValue, Bundle.main.bundleIdentifier == "app.samesame.browser" else { return } // not from tests
            guard !locked, let new = try? JSONEncoder().encode(wallet) else { wallet = oldValue; return }
            let data = [kSecValueData: new] as [CFString: Any]
            if SecItemUpdate(item as CFDictionary, data as CFDictionary) == errSecItemNotFound { SecItemAdd(item.merging(data) { $1 } as CFDictionary, nil) }
            Web.reinstall()
        }
    }

    private static func load() -> Wallet {
        guard Bundle.main.bundleIdentifier == "app.samesame.browser" else { return Wallet() }
        var out: CFTypeRef?
        let status = SecItemCopyMatching(item.merging([kSecReturnData: true]) { $1 } as CFDictionary, &out)
        let (wallet, locked) = open(status, out as? Data) { data in
            // Beside it, under the data's own mark, so the same isn't put aside twice.
            let mark = SHA256.hash(data: data).prefix(8).map { String(format: "%02x", $0) }.joined()
            let made = SecItemAdd(item.merging([kSecAttrAccount: "wallet.damaged." + mark, kSecValueData: data]) { $1 } as CFDictionary, nil)
            return made == errSecSuccess || made == errSecDuplicateItem
        }
        self.locked = locked
        return wallet
    }

    /// The Keychain has a wallet that couldn't be read, or put aside where it is damaged: nothing is written over it until the next start.
    private(set) static var locked = false

    static func open(_ status: OSStatus, _ data: Data?, setAside: (Data) -> Bool) -> (Wallet, locked: Bool) {
        struct Loose: Decodable { let people: [Maybe<Person>]?, cards: [Maybe<Card>]?, codes: [Maybe<CodeSource>]? }
        guard status == errSecSuccess, let data else { return (Wallet(), status != errSecItemNotFound) }
        guard let l = try? JSONDecoder().decode(Loose.self, from: data) else { return (Wallet(), !setAside(data)) }
        let w = Wallet(people: l.people?.compactMap(\.value) ?? [], cards: l.cards?.compactMap(\.value) ?? [], codes: l.codes?.compactMap(\.value) ?? [])
        let whole = w.people.count == l.people?.count ?? 0 && w.cards.count == l.cards?.count ?? 0 && w.codes.count == l.codes?.count ?? 0
        return (w, !whole && !setAside(data))
    }

    static let lockedText = L("Blue couldn't read them from the Keychain, so changes here aren't kept. Quit Blue and open it again.")

    static var active: Bool { Prefs.on(on) && (wallet != Wallet() || MailCode.expected) }

    static func codes(for host: String) -> [CodeSource] { wallet.codes.filter { registrable($0.host) == registrable(host) } }

    typealias Offer = (title: String, icon: String, locked: Bool, fields: @MainActor () -> [String: String])
    /// What the page may have once the user picked it from the menu.
    static func offer(_ kind: String, host: String, in tab: Tab? = nil) -> [Offer] {
        switch kind {
        case "person": wallet.people.map { p in ([p.name, p.street.isEmpty ? p.email : p.street].filter { !$0.isEmpty }.joined(separator: " · "), "user-circle", false, { p.fields }) }
        case "card": wallet.cards.map { c in ("•••• \(c.last4) · \(c.month)/\(c.year.suffix(2))", "key", true, { c.fields }) }
        case "code": codes(for: host).map { c in (L("Code for \(c.user.isEmpty ? c.host : c.user)"), "key", true, { ["one-time-code": c.code()] }) }
            + (tab.map { MailCode.offers(for: host, in: $0) } ?? []).map { c -> Offer in (L("Code \(c.code) from \(c.from)"), "key", false, { ["one-time-code": c.use()] }) }
        default: []
        }
    }

    /// Which field is which: the page's own autocomplete words first, then names and labels in English and Russian.
    /// Only fields the user can see are filled, or could by scrolling, and only in the form they clicked.
    /// ponytail: told by styles and by what lies on top. A page out to deceive can still draw a field in its own colour, or mask it: telling that takes a picture.
    static let script = WKUserScript(source: #"""
    (() => {
      if (window.__ssAf) return; window.__ssAf = true;
      const known = ['name','given-name','family-name','email','tel','organization','street-address','address-line1','address-line2','address-level2','address-level1','postal-code','country','country-name',
                     'cc-name','cc-number','cc-exp','cc-exp-month','cc-exp-year','one-time-code'];
      const guess = [
        ['one-time-code', /one.?time|\b(otp|totp|2fa|mfa)\b|verification.?code|auth.*code|^(enter )?(the )?(\d.digit )?code$|(email|sms|login|sign.?in|confirm\w*).?code|^код$|код (подтверждения|из (приложения|письма|смс|sms))/i],
        ['cc-number', /card.?(num|no\b)|cc.?num|номер карты/i], ['cc-name', /(name|holder).*card|card.*(name|holder)|cc.?name|владелец карты|имя на карте/i],
        ['cc-exp-month', /exp.*(month|mm)|(month|mm).*exp|cc.?month/i], ['cc-exp-year', /exp.*(year|yy)|cc.?year/i], ['cc-exp', /expir|exp.?date|срок действия|мм ?\/ ?гг|mm ?\/ ?yy/i],
        ['email', /e.?mail|почт/i], ['tel', /phone|mobile|\btel\b|телефон/i], ['postal-code', /zip|post.?(al)?.?code|индекс/i],
        ['given-name', /first.?name|given.?name|^имя$/i], ['family-name', /last.?name|sur.?name|family.?name|фамилия/i], ['organization', /company|organi[sz]ation|компания|организация/i],
        ['address-line2', /address.?(line)?.?2|apartment|\bapt\b|suite|квартира/i], ['address-line1', /address.?(line)?.?1|street|улица|^адрес/i], ['street-address', /address|адрес/i],
        ['address-level2', /city|town|город/i], ['address-level1', /state|province|region|область|регион/i], ['country', /country|страна/i], ['name', /full.?name|your.?name|^name$|фио|полное имя/i]];
      const usable = f => (f instanceof HTMLInputElement && /^(text|email|tel|number|search|)$/.test(f.getAttribute('type') || '') || f instanceof HTMLSelectElement || f instanceof HTMLTextAreaElement)
        && !f.disabled && !f.readOnly;
      const paints = e => e.matches('img, video, canvas, iframe, svg *') || [null, '::before', '::after'].some(part => {
        const s = getComputedStyle(e, part), c = s.backgroundColor, a = /^rgba|\//.test(c) ? parseFloat(c.split(/[,\/]/).pop()) : 1;
        return !(part && s.content === 'none') && +s.opacity > 0.3 && (a > 0.3 || s.backgroundImage !== 'none');
      });
      // Not covered by anything painted at one of three points. It is brought to the middle for that, away from bars that stay on top, and back before the page is drawn again.
      const open = f => {
        const back = [], view = document.scrollingElement;
        const bring = (box, top, height) => { back.push([box, box.scrollTop]); box.scrollTo({ top: box.scrollTop + f.getBoundingClientRect().top - top - height / 2, behavior: 'instant' }); };
        for (let p = f.parentElement; p; p = p.parentElement) if (p !== view && p !== document.body && /auto|scroll/.test(getComputedStyle(p).overflowY) && p.scrollHeight > p.clientHeight) bring(p, p.getBoundingClientRect().top, p.clientHeight);
        if (view) bring(view, 0, innerHeight);
        const r = f.getBoundingClientRect();
        const ok = [0.5, 0.15, 0.85].some(x => {
          const all = document.elementsFromPoint(r.left + r.width * x, r.top + r.height / 2), i = all.indexOf(f);
          return i >= 0 && !all.slice(0, i).some(paints);
        });
        for (const [box, top] of back.reverse()) box.scrollTo({ top, behavior: 'instant' });
        return ok;
      };
      const seen = f => {
        const r = f.getBoundingClientRect();
        if (r.width <= 8 || r.height <= 8 || !f.checkVisibility({ visibilityProperty: true })) return false;
        let there = 1;
        for (let p = f; p; p = p.parentElement) { const s = getComputedStyle(p); there *= /opacity\(0(\.0\d*)?%?\)/.test(s.filter) ? 0 : +s.opacity; }
        return there > 0.1 && open(f);
      };
      // While looking: covers that let clicks through are covers too.
      const look = new CSSStyleSheet(); look.replaceSync(':not(#a#b#c#d) { pointer-events: auto !important }');
      const seenOf = list => { document.adoptedStyleSheets = [...document.adoptedStyleSheets, look]; try { return list.filter(seen); } finally { document.adoptedStyleSheets = document.adoptedStyleSheets.filter(s => s !== look); } };
      const what = f => {
        const words = (f.autocomplete || '').toLowerCase().split(/\s+/), w = words.find(x => known.includes(x));
        if (w) return w === 'country-name' ? 'country' : w;
        const label = [f.name, f.id, f.placeholder, f.getAttribute('aria-label'), f.labels && f.labels[0] && f.labels[0].textContent].filter(Boolean).map(s => s.trim().replace(/[*:]\s*$/, ''));
        const g = guess.find(([, re]) => label.some(s => s.length < 80 && re.test(s.replace(/[_-]/g, ' ')) || re.test(s)));
        return g ? g[0] : f.type === 'email' || f.type === 'tel' ? f.type : null;
      };
      const kind = w => !w ? null : w === 'one-time-code' ? 'code' : w.startsWith('cc-') ? 'card' : 'person';
      const set = (f, v) => {
        if (f instanceof HTMLSelectElement) {
          const o = [...f.options].find(o => [o.value, o.textContent.trim()].some(t => t.toLowerCase() === v.toLowerCase() || /^\d+$/.test(v) && /^\d+$/.test(t) && (+t === +v || +t === +v % 100)));
          if (!o) return; f.value = o.value;
        } else {
          const proto = f instanceof HTMLTextAreaElement ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
          Object.getOwnPropertyDescriptor(proto, 'value').set.call(f, v);
        }
        f.dispatchEvent(new Event('input', { bubbles: true })); f.dispatchEvent(new Event('change', { bubbles: true }));
      };
      // Whether the user stands in an empty field for a code.
      window.__ssAf = () => { const f = document.activeElement; return usable(f) && !f.value && what(f) === 'one-time-code'; };
      const offered = new Set();
      document.addEventListener('mousedown', async e => {
        const f = e.target;
        if (!e.isTrusted || !usable(f) || f.value && !(f instanceof HTMLSelectElement)) return;
        const k = kind(what(f)), form = f.form || document;
        if (!k || offered.has(k) || k === 'person' && form.querySelector('input[type=password]')) return;
        offered.add(k);
        const fields = await window.webkit.messageHandlers.ssAutofill.postMessage(k);
        if (fields === false) offered.delete(k); // nothing yet: a code may still come
        if (!fields) return;
        const wanted = [...form.querySelectorAll('input, select, textarea')].filter(g => usable(g) && kind(what(g)) === k && fields[what(g)] && (g === f || !g.value || g instanceof HTMLSelectElement));
        // All looked at before the first is filled: the page hears of each and could move things.
        const list = seenOf(wanted).map(g => [g, what(g)]), boxes = k === 'code' && list.length > 1 && list.every(([g]) => g.maxLength === 1);
        list.forEach(([g, w], i) => { if (k === 'code') g.__ssCode = true; set(g, boxes ? fields[w][i] || '' : fields[w]); }); // agents see dots there
      }, true);
    })();
    """#, injectionTime: .atDocumentEnd, forMainFrameOnly: false, in: .defaultClient)
}

final class AutofillHandler: NSObject, WKScriptMessageHandlerWithReply {
    @MainActor
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) async -> (Any?, String?) {
        let origin = message.frameInfo.securityOrigin
        guard let kind = message.body as? String, let webView = message.webView, let window = webView.window,
              origin.protocol == "https" || origin.host == "localhost", !Stage.holds(webView) else { return (nil, nil) }
        let offers = Autofill.offer(kind, host: origin.host, in: (webView as? FocusWebView)?.tab)
        guard !offers.isEmpty else { return (kind == "code" ? false : nil, nil) }
        var picked: Int?
        let menu = NSMenu()
        // A frame from another site says so: a shop's card form is often its bank's.
        if let site = webView.url?.host(), registrable(site) != registrable(origin.host) { menu.addItem(.sectionHeader(title: L("For \(origin.host)"))) }
        for (i, o) in offers.enumerated() {
            let item = MenuAction.item(o.title) { picked = i }
            item.image = Icon.sized(o.icon, 14)
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: window.mouseLocationOutsideOfEventStream, in: window.contentView)
        guard let picked else { return (nil, nil) }
        if offers[picked].locked, !(await Passwords.unlock()) { return (nil, nil) }
        return (offers[picked].fields(), nil)
    }
}

struct AutofillSettings: View {
    @AppStorage(Autofill.on) private var fill = true
    @State private var wallet = Autofill.wallet
    @State private var open: UUID?
    @State private var unlocked = false

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $fill) { Named(L("Fill in forms"), L("A click into an empty field of a form lists what fits; the whole form is filled from the one you pick.")) }
                    .onChange(of: fill) { Web.reinstall() }
            } footer: {
                Text("Kept in this Mac's Keychain. Cards ask for Touch ID, and their security code is never kept. Agents see none of it.").font(.caption).foregroundStyle(.secondary)
            }
            if Autofill.locked { Text(Autofill.lockedText).foregroundStyle(.orange) }
            Section("You and Your Addresses") {
                ForEach($wallet.people) { $p in
                    Removable(remove: { wallet.people.removeAll { $0.id == p.id } }) {
                        Text(p.name.isEmpty ? L("New address") : p.name)
                        Text([p.street, p.city].filter { !$0.isEmpty }.joined(separator: ", ")).foregroundStyle(.secondary).lineLimit(1)
                        Spacer()
                        Button(open == p.id ? "Done" : "Edit") { open = open == p.id ? nil : p.id }
                    }
                    if open == p.id {
                        TextField("Full name", text: $p.name)
                        TextField("Email", text: $p.email)
                        TextField("Phone", text: $p.phone)
                        TextField("Company", text: $p.company)
                        TextField("Street and house", text: $p.street)
                        TextField("Apartment", text: $p.more)
                        TextField("City", text: $p.city)
                        TextField("State or region", text: $p.region)
                        TextField("ZIP or postal code", text: $p.zip)
                        TextField("Country", text: $p.country)
                    }
                }
                Button("Add Address") { let p = Person(); wallet.people.append(p); open = p.id }
            }
            Section("Cards") {
                ForEach($wallet.cards) { $c in
                    Removable(remove: { wallet.cards.removeAll { $0.id == c.id } }) {
                        Text(c.last4.isEmpty ? "New card" : "•••• \(c.last4)").monospacedDigit()
                        Text(c.name).foregroundStyle(.secondary)
                        Spacer()
                        Button(open == c.id ? "Done" : "Edit") {
                            if open == c.id { open = nil } else { Task { if await Passwords.unlock() { open = c.id } } }
                        }
                    }
                    if open == c.id {
                        TextField("Number", text: $c.number)
                        if c.digits.count >= 12, !Card.isValid(c.digits) { Text("This number has a typo in it.").font(.callout).foregroundStyle(.orange) }
                        TextField("Name on the card", text: $c.name)
                        TextField("Month", text: $c.month, prompt: Text("08").foregroundStyle(.tertiary))
                        TextField("Year", text: $c.year, prompt: Text("2029").foregroundStyle(.tertiary))
                    }
                }
                Button("Add Card") { let c = Card(); wallet.cards.append(c); open = c.id }
            }
        }
        .formStyle(.grouped)
        .onChange(of: open) { if open == nil { save() } }
        .onChange(of: wallet) { if open == nil { save() } }
        .onDisappear(perform: save)
    }

    private func save() {
        // Codes are edited on the Passwords page.
        Autofill.wallet = .init(people: wallet.people.filter { !$0.isEmpty }, cards: wallet.cards.filter { !$0.digits.isEmpty }, codes: Autofill.wallet.codes)
    }
}

/// On the Passwords page: authenticator codes, live.
struct CodesSection: View {
    @Environment(Browser.self) private var browser
    @State private var codes = Autofill.wallet.codes
    @State private var shown = false
    @State private var site = ""
    @State private var secret = ""
    @State private var problem = false
    @State private var importing = false

    var body: some View {
        Section {
            if !codes.isEmpty, !shown {
                LabeledContent("\(codes.count) saved") { Button("Show") { Task { shown = await Passwords.unlock() } } }
            }
            if shown {
                TimelineView(.periodic(from: .now, by: 1)) { t in
                    VStack(spacing: 10) {
                        ForEach(codes) { c in
                            Removable(remove: { set(codes.filter { $0.id != c.id }) }) {
                                Text(c.host)
                                Text(c.user).foregroundStyle(.secondary).lineLimit(1)
                                Spacer()
                                Text("\(c.period - Int(t.date.timeIntervalSince1970) % c.period) s").font(.caption).foregroundStyle(.tertiary).monospacedDigit()
                                Text(c.code(at: t.date)).font(.body.monospaced()).textSelection(.enabled)
                            }
                        }
                    }
                }
            }
            HStack {
                TextField("Site", text: $site, prompt: Text("github.com").foregroundStyle(.tertiary)).labelsHidden().frame(width: 130)
                TextField("Key", text: $secret, prompt: Text("Setup key, or an otpauth:// link").foregroundStyle(.tertiary)).labelsHidden().onSubmit(add)
                Button("Add", action: add).disabled(site.isEmpty || secret.isEmpty)
            }
            LabeledContent("From Google Authenticator") { Button("Import…") { importing = true } }
                .sheet(isPresented: $importing) { CodeImport(saved: codes) { set(codes + $0) } }
            if Autofill.locked { Text(Autofill.lockedText).font(.callout).foregroundStyle(.orange) }
            if problem { Text("That isn't a setup key. Sites show it beside the QR code, as “enter this key by hand”.").font(.callout).foregroundStyle(.orange) }
        } header: { Text("One-Time Codes") } footer: {
            Text("The six digits sites ask for after the password. Blue puts them in when you click the field.").font(.caption).foregroundStyle(.secondary)
        }
    }

    private func add() {
        guard let c = CodeSource(secret, host: Self.host(site)) else { problem = true; return }
        set(codes + [c])
        (site, secret, problem) = ("", "", false)
    }

    static func host(_ site: String) -> String {
        let site = site.trimmingCharacters(in: .whitespaces)
        return (URL(string: site.contains("://") ? site : "https://" + site)?.host() ?? site).replacingOccurrences(of: "www.", with: "")
    }

    private func set(_ new: [CodeSource]) {
        codes = new
        Autofill.wallet.codes = new
    }
}
