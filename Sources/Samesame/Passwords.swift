import CryptoKit
import LocalAuthentication
import Security
import SwiftUI
import WebKit

/// Saved passwords in the login Keychain (internet-password items marked as Blue's).
/// Signing in offers to save what was typed, once it has worked; clicking into a login field offers to fill it after
/// Touch ID / the Mac password. Chrome and Safari CSV exports can be imported (Settings → Passwords).
@MainActor
enum Passwords {
    struct Login: Hashable, Identifiable {
        let host: String
        let user: String
        var id: String { host + "\u{0}" + user }
    }

    private static let mark = "samesame password"
    static let neverKey = "passwordsNever"
    static var never: [String] { UserDefaults.standard.stringArray(forKey: neverKey) ?? [] }

    // MARK: Keychain

    static func all() -> [Login] {
        let query: [CFString: Any] = [kSecClass: kSecClassInternetPassword, kSecAttrDescription: mark,
                                      kSecMatchLimit: kSecMatchLimitAll, kSecReturnAttributes: true]
        var out: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess, let items = out as? [[CFString: Any]] else { return [] }
        return items.compactMap { item in
            (item[kSecAttrServer] as? String).map { Login(host: $0, user: item[kSecAttrAccount] as? String ?? "") }
        }.sorted { ($0.host, $0.user) < ($1.host, $1.user) }
    }

    /// Only the names of the sites; not the keychain in tests.
    static var hosts: @MainActor () -> [String] = { Bundle.main.bundleIdentifier == "app.samesame.browser" ? all().map(\.host) : [] }

    private static func key(_ login: Login) -> [CFString: Any] {
        [kSecClass: kSecClassInternetPassword, kSecAttrDescription: mark, kSecAttrServer: login.host, kSecAttrAccount: login.user]
    }

    static func password(_ login: Login) -> String? {
        var query = key(login)
        query[kSecReturnData] = true
        var out: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func save(_ login: Login, _ password: String) {
        let data = Data(password.utf8)
        if SecItemUpdate(key(login) as CFDictionary, [kSecValueData: data] as CFDictionary) == errSecItemNotFound {
            var item = key(login)
            item[kSecValueData] = data
            SecItemAdd(item as CFDictionary, nil)
        }
    }

    static func delete(_ login: Login) { SecItemDelete(key(login) as CFDictionary) }

    /// Logins for this host or its siblings (accounts.google.com fills on mail.google.com).
    static func logins(for host: String) -> [Login] {
        let domain = registrable(host)
        return all().filter { registrable($0.host) == domain }.sorted { ($0.host == host ? 0 : 1) < ($1.host == host ? 0 : 1) }
    }

    // MARK: Unlock

    private static var unlockedUntil = Date.distantPast

    /// Touch ID / Mac password; stays unlocked for 5 minutes.
    static func unlock() async -> Bool {
        if unlockedUntil > .now { return true }
        let ok = (try? await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: L("fill your saved password"))) ?? false
        if ok { unlockedUntil = .now.addingTimeInterval(300) }
        return ok
    }

    static func allowsFill() async -> Bool { if Prefs.on(Prefs.unlockPasswords) { await unlock() } else { true } }

    // MARK: Offer to save

    /// What was typed into a sign-in form. In memory only, for as long as signing in takes.
    final class Attempt {
        let login: Login, password: String
        init(_ login: Login, _ password: String) { (self.login, self.password) = (login, password) }
    }

    /// What is saved already. Tests answer here instead of the keychain.
    static var saved: @MainActor (Login) -> String? = password

    // MARK: Checkup (Settings → Passwords)

    enum Trouble: String { case leaked = "Found in a leak", reused = "Used on other sites too", weak = "Easy to guess" }

    static func isWeak(_ p: String) -> Bool {
        let kinds = [CharacterSet.lowercaseLetters, .uppercaseLetters, .decimalDigits].filter { p.rangeOfCharacter(from: $0) != nil }.count
            + (p.rangeOfCharacter(from: .alphanumerics.inverted) != nil ? 1 : 0)
        return p.count < 8 || p.count < 12 && kinds < 3 || Set(p).count < 5
    }

    /// Weak and reused ones are found here on the Mac.
    static func troubles(_ all: [(Login, String)]) -> [Login: Trouble] {
        var sites: [String: Set<String>] = [:]
        for (l, p) in all { sites[p, default: []].insert(registrable(l.host)) }
        return all.reduce(into: [:]) { out, e in
            if sites[e.1]!.count > 1 { out[e.0] = .reused } else if isWeak(e.1) { out[e.0] = .weak }
        }
    }

    /// Have I Been Pwned's range search: it gets the first five characters of the password's SHA-1, never the password
    /// or the site, and answers with every leaked hash that starts so. nil = no answer.
    static func isLeaked(_ password: String) async -> Bool? {
        let hash = Insecure.SHA1.hash(data: Data(password.utf8)).map { String(format: "%02X", $0) }.joined()
        var r = URLRequest(url: URL(string: "https://api.pwnedpasswords.com/range/" + hash.prefix(5))!)
        r.setValue("true", forHTTPHeaderField: "Add-Padding") // the answer's size says nothing either
        guard let (data, response) = try? await URLSession(configuration: .ephemeral).data(for: r), (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return leaked(hash, in: String(decoding: data, as: UTF8.self))
    }

    static func leaked(_ hash: String, in answer: String) -> Bool {
        answer.split(whereSeparator: \.isNewline).contains { $0.hasPrefix(hash.dropFirst(5) + ":") && !$0.hasSuffix(":0") } // ":0" is padding
    }

    // MARK: Page side

    static let script = WKUserScript(source: """
    (() => {
      if (window.__ssPw) return; window.__ssPw = true;
      const post = m => window.webkit.messageHandlers.ssPassword.postMessage(m);
      const visible = i => i.getClientRects().length > 0;
      // "Show password" makes it a text field: one that was a password field stays one for us.
      const known = new WeakSet(), secret = i => i.type === 'password' || known.has(i) || i.type === 'text' && /(current|new)-password/.test(i.autocomplete);
      const passwordIn = root => {
        for (const i of document.querySelectorAll('input[type=password]')) known.add(i);
        return [...root.querySelectorAll('input')].find(i => secret(i) && visible(i));
      };
      const userFor = pw => [...(pw.form || document).querySelectorAll('input')]
        .filter(i => /^(text|email|tel|)$/.test(i.type) && !secret(i) && visible(i) && (i.compareDocumentPosition(pw) & Node.DOCUMENT_POSITION_FOLLOWING))
        .pop() || null;
      // Two-step logins (email first, password on the next page): remember what was typed as the user.
      document.addEventListener('change', e => {
        const i = e.target;
        if (i instanceof HTMLInputElement && /^(text|email)$/.test(i.type) && /user|login|mail|account|identifier/i.test(i.name + i.id + i.autocomplete))
          sessionStorage.setItem('__ssUser', i.value);
      }, true);
      const typed = root => {
        const pw = passwordIn(root); if (!pw || !pw.value) return null;
        const u = userFor(pw);
        return { pw, as: pw.type, user: u ? u.value : (sessionStorage.getItem('__ssUser') || ''), pass: pw.value };
      };
      // Blue holds the pair and asks once the sign-in is over: another page came, or here the form went away.
      let waits = 0;
      const stop = () => { clearInterval(waits); waits = 0; };
      const hold = t => {
        if (!t) return;
        post({ type: 'typed', user: t.user, pass: t.pass });
        stop();
        let looks = 0, gone = 0;
        waits = setInterval(() => {
          gone = passwordIn(document) ? 0 : gone + 1;
          if (gone > 1) { stop(); post({ type: 'gone' }); } else if (++looks > 100) stop();
        }, 500);
      };
      if (window !== top) addEventListener('pagehide', () => { if (waits) post({ type: 'gone' }); });
      // Going into a sign-in form: Blue may have something to say beside it (FirstTime.swift). It never hears of it here.
      let told = false;
      const place = pw => { const r = pw.getBoundingClientRect(); return window === top && visible(pw) ? [r.x, r.y, r.width, r.height] : []; };
      const enters = async f => {
        const pw = f instanceof HTMLInputElement && !told && passwordIn(f.form || document);
        if (!pw || f !== pw && f !== userFor(pw)) return;
        const shown = await post({ type: 'signin', at: place(pw) });
        if (shown == null || told) return;
        told = true;
        if (!shown || window !== top) return;
        // While it is shown it stays by the field, wherever the page moves that, and goes when the field does.
        let due = 0, was = '';
        const follow = async () => { due = 0; const at = place(pw); if (`${at}` !== was) { was = `${at}`; if (!await post({ type: 'moved', at })) over(); } };
        const soon = () => { due ||= requestAnimationFrame(follow); }, clock = setInterval(follow, 500);
        const over = () => { clearInterval(clock); removeEventListener('scroll', soon, true); };
        addEventListener('scroll', soon, { capture: true, passive: true });
      };
      document.addEventListener('focusin', e => { passwordIn(document); enters(e.target); }, true);
      enters(document.activeElement);
      document.addEventListener('input', e => { if (waits && e.target instanceof HTMLInputElement && secret(e.target)) { stop(); post({ type: 'wrong' }); } }, true);
      document.addEventListener('submit', e => hold(typed(e.target)), true);
      document.addEventListener('keydown', e => { if (e.key === 'Enter' && e.target instanceof HTMLInputElement) hold(typed(e.target.form || document)); }, true);
      document.addEventListener('click', e => {
        const b = e.target.closest && e.target.closest('button, input[type=submit], [role=button]'), t = typed(b && b.form || document);
        // Once the page has had the click: a button that shows or hides the password signs nobody in.
        if (b && t) setTimeout(() => { if (t.pw.type === t.as) hold(t); });
      }, true);
      const set = (el, v) => {
        if (!el) return;
        Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(el, v);
        el.dispatchEvent(new Event('input', { bubbles: true })); el.dispatchEvent(new Event('change', { bubbles: true }));
      };
      let offered = false;
      document.addEventListener('mousedown', async e => {
        const f = e.target;
        if (offered || !(f instanceof HTMLInputElement)) return;
        const pw = f.type === 'password' ? f : passwordIn(f.form || document); if (!pw) return;
        const u = userFor(pw); if (f !== pw && f !== u) return;
        offered = true;
        const c = await post({ type: 'fill' });
        if (c) { set(u, c.user); set(pw, c.pass); }
      }, true);
    })();
    """, injectionTime: .atDocumentEnd, forMainFrameOnly: false, in: .defaultClient)

    // MARK: Import

    /// Chrome (name,url,username,password) and Safari (Title,URL,Username,Password) CSV exports.
    static func importCSV(_ text: String) -> Int {
        let rows = csv(text)
        guard let header = rows.first?.map({ $0.lowercased() }),
              let u = header.firstIndex(of: "url"), let n = header.firstIndex(of: "username"), let p = header.firstIndex(of: "password")
        else { return 0 }
        var count = 0
        for row in rows.dropFirst() where row.count > max(u, n, p) {
            guard let host = URL(string: row[u])?.host(), !row[p].isEmpty else { continue }
            save(Login(host: host, user: row[n]), row[p])
            count += 1
        }
        return count
    }

    /// RFC 4180: quoted fields with "" escapes and newlines inside quotes.
    static func csv(_ text: String) -> [[String]] {
        var rows: [[String]] = [], row: [String] = [], field = "", quoted = false
        var chars = text.makeIterator()
        while let c = chars.next() {
            if quoted {
                if c == "\"" {
                    if let next = chars.next() {
                        if next == "\"" { field.append("\"") } else {
                            quoted = false
                            if next == "," { row.append(field); field = "" } else if next == "\n" || next == "\r\n" { row.append(field); rows.append(row); row = []; field = "" } else { field.append(next) }
                        }
                    } else { quoted = false }
                } else { field.append(c) }
            } else if c == "\"" { quoted = true }
            else if c == "," { row.append(field); field = "" }
            else if c == "\n" || c == "\r\n" { row.append(field); rows.append(row); row = []; field = "" }
            else { field.append(c) }
        }
        if !field.isEmpty || !row.isEmpty { row.append(field); rows.append(row) }
        return rows
    }
}

extension Tab {
    /// The page or the form that asked for the password is gone. If the site asks for it again, it was the wrong one.
    func signedIn() async {
        guard let attempt = signIn else { return }
        try? await Task.sleep(for: .milliseconds(700)) // the next page draws itself
        let asks = "[...document.querySelectorAll('input[type=password]')].some(i => i.getClientRects().length > 0 && getComputedStyle(i).visibility !== 'hidden')"
        let site = registrable(attempt.login.host)
        for frame in [nil] + (await frameInfos()).filter({ registrable($0.securityOrigin.host) == site }).map(Optional.some) {
            guard signIn === attempt, isLoaded else { return }
            if (try? await webView.evaluateJavaScript(asks, in: frame, contentWorld: .defaultClient)) as? Bool == true { signIn = nil; return }
        }
        guard signIn === attempt else { return }
        await offerToSave(in: webView.window)
    }

    func offerToSave(in window: NSWindow?) async {
        guard let attempt = signIn else { return }
        signIn = nil
        let login = attempt.login, exists = Passwords.saved(login) != nil
        let alert = NSAlert()
        alert.messageText = exists ? L("Update the saved password for \(login.host)?") : L("Save password for \(login.host)?")
        alert.informativeText = login.user
        alert.addButton(withTitle: exists ? L("Update") : L("Save"))
        alert.addButton(withTitle: L("Not Now"))
        if !exists { alert.addButton(withTitle: L("Never for This Site")) }
        switch await alert.ask(in: window) {
        case .alertFirstButtonReturn: Passwords.save(login, attempt.password)
        case .alertThirdButtonReturn: UserDefaults.standard.set(Passwords.never + [login.host], forKey: Passwords.neverKey)
        default: break
        }
    }
}

/// What was typed and fill requests from `Passwords.script`.
final class PasswordHandler: NSObject, WKScriptMessageHandlerWithReply {
    @MainActor
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) async -> (Any?, String?) {
        guard let m = message.body as? [String: Any], let webView = message.webView, let tab = (webView as? FocusWebView)?.tab else { return (nil, nil) }
        let at = (m["at"] as? [Double]).flatMap { $0.count == 4 ? CGRect(x: $0[0], y: $0[1], width: $0[2], height: $0[3]) : nil }
        switch m["type"] as? String {
        case "signin": return Stage.holds(webView) ? (nil, nil) : (tab.atSignIn(at), nil)
        case "moved":
            if at == nil { tab.closeFirstTime() } else { tab.moveFirstTime(at) }
            return (tab.firstTime != nil, nil)
        case "gone": tab.closeFirstTime() // signed in
        default: break
        }
        guard let host = message.frameInfo.securityOrigin.host.nilIfEmpty,
              message.frameInfo.securityOrigin.protocol == "https" || host == "localhost",
              webView.configuration.websiteDataStore.isPersistent, // private tabs: nothing saved
              !Stage.holds(webView) else { return (nil, nil) } // an agent's click in the background; `sign_in` is its way
        switch m["type"] as? String {
        case "typed":
            guard Prefs.on(Prefs.offerPasswords), let pass = m["pass"] as? String, !Passwords.never.contains(host) else { return (nil, nil) }
            let login = Passwords.Login(host: host, user: m["user"] as? String ?? "")
            guard Passwords.saved(login) != pass else { return (nil, nil) }
            let attempt = Passwords.Attempt(login, pass)
            tab.signIn = attempt
            Task { [weak tab] in
                try? await Task.sleep(for: .seconds(60))
                if tab?.signIn === attempt { tab?.signIn = nil }
            }
            return (nil, nil)
        case "wrong": // typed again
            tab.signIn = nil
            return (nil, nil)
        case "gone":
            await tab.signedIn()
            return (nil, nil)
        case "fill":
            let logins = Prefs.on(Prefs.fillPasswords) ? Passwords.logins(for: host) : []
            guard !logins.isEmpty, let window = webView.window else { return (nil, nil) }
            // A menu at the pointer, like Safari's AutoFill list.
            let picker = MenuPicker()
            let menu = NSMenu()
            for login in logins {
                let item = NSMenuItem(title: login.user.isEmpty ? "(no username) · \(login.host)" : "\(login.user) · \(login.host)",
                                      action: #selector(MenuPicker.pick(_:)), keyEquivalent: "")
                item.image = Icon.sized("key", 14)
                item.target = picker
                item.representedObject = login
                menu.addItem(item)
            }
            menu.popUp(positioning: nil, at: window.mouseLocationOutsideOfEventStream, in: window.contentView)
            guard let login = picker.picked, await Passwords.allowsFill(), let pass = Passwords.password(login) else { return (nil, nil) }
            return (["user": login.user, "pass": pass], nil)
        default:
            return (nil, nil)
        }
    }
}

private final class MenuPicker: NSObject {
    var picked: Passwords.Login?
    @objc func pick(_ item: NSMenuItem) { picked = item.representedObject as? Passwords.Login }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

struct PasswordsSettings: View {
    @Environment(Browser.self) private var browser
    @State private var logins = Passwords.all()
    @State private var query = ""
    @State private var revealed: [Passwords.Login: String] = [:]
    @AppStorage(Prefs.offerPasswords) private var offer = true
    @AppStorage(Prefs.fillPasswords) private var fill = true
    @AppStorage(Prefs.unlockPasswords) private var unlock = true
    @State private var troubles: [Passwords.Login: Passwords.Trouble]?
    @State private var checking: String?

    var body: some View {
        Form {
            Section {
                Toggle("Offer to save passwords", isOn: $offer)
                Toggle(isOn: $fill) { Named(L("Fill in passwords"), L("A click in a sign-in field lists what's saved for the site.")) }
                Toggle(isOn: Binding(get: { unlock }, set: { on in
                    if on { unlock = true } else { Task { if await Passwords.unlock() { unlock = false } } }
                })) { Named(L("Ask for Touch ID first"), L("Or the Mac's password; once in five minutes.")) }
            }
            Section {
                LabeledContent {
                    Button(checking ?? L("Check")) { check() }.disabled(checking != nil || logins.isEmpty)
                } label: {
                    Named(L("Password checkup"), troubles.map { $0.isEmpty ? L("No weak, reused or leaked ones.") : L("\($0.count) to change.") }
                          ?? L("Weak and reused ones are found on this Mac. For leaks, Have I Been Pwned gets five characters of each password's hash, never the password or the site."))
                }
                ForEach((troubles ?? [:]).sorted { ($0.value.rawValue, $0.key.host) < ($1.value.rawValue, $1.key.host) }, id: \.key) { login, trouble in
                    HStack {
                        Text(login.host)
                        Text(login.user).foregroundStyle(.secondary).lineLimit(1)
                        Spacer()
                        Text(named(trouble.rawValue)).foregroundStyle(trouble == .leaked ? .red : .orange)
                    }
                }
            }
            CodesSection()
            if logins.count > 8 { Section { TextField("Search", text: $query, prompt: Text("Search saved passwords").foregroundStyle(.tertiary)).labelsHidden() } }
            Section("Saved passwords") {
                let shown = query.isEmpty ? logins : logins.filter { $0.host.localizedCaseInsensitiveContains(query) || $0.user.localizedCaseInsensitiveContains(query) }
                if shown.isEmpty { Text("Passwords you save on login pages appear here.").foregroundStyle(.secondary) }
                ForEach(shown) { login in
                    HStack {
                        Text(login.host)
                        Text(login.user).foregroundStyle(.secondary)
                        Spacer()
                        if let pass = revealed[login] {
                            Text(pass).textSelection(.enabled).font(.body.monospaced())
                        }
                        Button(revealed[login] == nil ? "Show" : "Hide") {
                            if revealed[login] != nil { revealed[login] = nil; return }
                            Task { if await Passwords.unlock() { revealed[login] = Passwords.password(login) } }
                        }
                        Button { Passwords.delete(login); logins = Passwords.all() } label: { Icon("trash", size: 14) }
                            .buttonStyle(.plain).tip(L("Delete"))
                    }
                }
            }
            if !Passwords.never.isEmpty {
                Section("Never saved") {
                    ForEach(Passwords.never, id: \.self) { host in
                        HStack {
                            Text(host)
                            Spacer()
                            Button { UserDefaults.standard.set(Passwords.never.filter { $0 != host }, forKey: Passwords.neverKey); logins = Passwords.all() } label: { Icon("trash", size: 14) }
                                .buttonStyle(.plain).tip(L("Forget"))
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func check() {
        Task {
            guard await Passwords.unlock() else { return }
            let all = logins.compactMap { l in Passwords.password(l).map { (l, $0) } }
            var found = Passwords.troubles(all)
            for (i, (login, password)) in all.enumerated() {
                checking = L("\(i + 1) of \(all.count)")
                switch await Passwords.isLeaked(password) {
                case true?: found[login] = .leaked
                case false?: break
                case nil: checking = nil; troubles = found; return browser.show(L("Couldn't reach the leak list"))
                }
            }
            checking = nil
            troubles = found
        }
    }
}
