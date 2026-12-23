import SwiftUI
import WebKit

// Text typed on a page and not sent, kept in case the page is lost with it: a crash, a forced quit, a tab closed by mistake. When the user
// opens that page again Blue offers it, and only their click puts it back. The page hears nothing of it before that.

/// What was typed into one document: a page, or a frame on it.
struct Draft: Codable, Hashable, Sendable {
    struct Field: Codable, Hashable, Sendable { var key, text: String }
    /// The document's own number, and its site and path.
    var doc, at: String
    /// The address of the tab, and whether it was typed there or in a frame.
    var page: String
    var top: Bool
    var profile: UUID?
    var date: Date
    var fields: [Field]
}

enum Drafts {
    /// Settings → Privacy → "Keep unfinished text".
    static let key = "drafts", file = "drafts.json"
    static let days = 14.0, count = 40, letters = 1_000_000

    /// Newest first, without the old and what goes over the limits.
    static func tidy(_ all: [Draft], now: Date = .now) -> [Draft] {
        var room = letters
        return all.filter { $0.date > now.addingTimeInterval(-days * 86400) }.sorted { $0.date > $1.date }.prefix(count).filter {
            room -= $0.fields.reduce(0) { $0 + $1.text.count }
            return room >= 0
        }
    }

    /// Where `PageText` keeps nothing either.
    @MainActor static func takes(_ tab: Tab, _ hosts: [String]) -> Bool {
        Prefs.on(key) && !tab.isPrivate && !tab.agent && !hosts.contains(where: Agent.isSensitive)
    }

    /// Part of `TypedHandler.script`. ponytail: which field is a secret is told by its kind, name and look; one that hides it well is kept.
    static let js = #"""
    const id = Array.from(crypto.getRandomValues(new Uint32Array(3))).join('-');
      let due = 0, last = '[]', pressed = 0, secret = false;
      const kind = el => el.isContentEditable ? 'rich' : el.localName, text = el => el.isContentEditable ? el.innerText : el.value;
      const words = el => ['name', 'id', 'autocomplete', 'placeholder', 'aria-label', 'data-testid'].map(a => el.getAttribute(a) || '').join(' ') + ' ' + (el.labels?.[0]?.textContent.slice(0, 80) || '');
      const anywhere = /passw|pwd|парол|secret|секрет|private.?key|seed.?phrase|recovery|token|api.?key|токен/i;
      const line = /card|cc.?(num|exp|name)|cvv|cvc|csc|iban|account.?(no|num)|routing|ssn|social.?sec|passport|tax.?id|otp|2fa|mfa|code|(^|[^a-z])pin([^a-z]|$)|карт|код|паспорт|снилс|(^|\s)инн|счёт|счет/i;
      const closed = /(^|\s)(off|one-time-code|(current|new)-password|(cc|transaction)-\S+)(\s|$)/i;
      const card = s => (s.match(/(?:\d[ -]?){13,19}/g) || []).some(m => { let n = 0; [...m.replace(/\D/g, '')].reverse().forEach((c, i) => { let d = +c; if (i % 2) { d *= 2; if (d > 9) d -= 9; } n += d; }); return n % 10 === 0; });
      const may = el => {
        const s = words(el);
        return el.isConnected && el.type !== 'password' && !closed.test(el.getAttribute('autocomplete') ?? el.closest('form')?.getAttribute('autocomplete') ?? '')
          && !anywhere.test(s) && !(el.localName === 'input' && (line.test(s) || /^[\d\s-]*$/.test(el.value) && el.value))
          && getComputedStyle(el).webkitTextSecurity === 'none' && !card(text(el));
      };
      const asks = () => secret ||= !!document.querySelector('input[type=password], input[autocomplete^="cc-"]');
      const every = k => [...document.querySelectorAll(k === 'rich' ? '[contenteditable]:not([contenteditable=false])' : k === 'input' ? 'input' : 'textarea')];
      const looks = el => [kind(el), el.getAttribute('name') || '', el.getAttribute('aria-label') || el.getAttribute('placeholder') || '', /\d\d|:/.test(el.id) ? '' : el.id].join('|');
      const key = el => { const l = looks(el); return every(kind(el)).filter(e => looks(e) === l).indexOf(el) + '|' + l; };
      const post = (fields, bye = false) => { const s = JSON.stringify(fields); if (s !== last) { last = s; window.webkit.messageHandlers.typed.postMessage({ doc: id, at: location.origin + location.pathname, url: location.href, bye, fields }); } };
      const save = bye => {
        clearTimeout(due); due = 0;
        const fields = asks() ? [] : [...typed].filter(may).map(el => [key(el), text(el).slice(0, 100000)]).filter(f => f[1].trim());
        post(fields.reduce((n, f) => n + f[1].trim().length, 0) < 15 ? [] : fields, bye === true); // a word or two is quicker typed again than put back
      };
      const soon = () => { clearTimeout(due); due = setTimeout(save, 1000); };
      // From the first word on: pages that send by script empty the field without a word, or leave right after the button.
      const begin = () => {
        addEventListener('click', e => { if (!typed.size) return; if (e.composedPath().some(n => n.matches?.('button, [role=button], input[type=submit], input[type=button], input[type=image]'))) pressed = Date.now(); soon(); }, true);
        addEventListener('keydown', e => { if (e.key === 'Enter') { if (e.target.localName === 'input') pressed = Date.now(); soon(); } }, true);
        addEventListener('pagehide', () => { if (Date.now() - pressed < 5000) post([], true); else save(true); });
      };
      // For Blue: what became of each field: there (the text stands in it), empty, full (of something else), none. `put` fills the empty ones.
      window.__ssDraft = async (at, fields, put) => {
        if (at !== location.origin + location.pathname) return null;
        const same = (a, b) => a.replace(/\s+/g, ' ').trim() === b.replace(/\s+/g, ' ').trim(), out = [];
        for (const [k, t] of fields) {
          const el = every(k.split('|')[1]).find(e => key(e) === k);
          const look = () => !el || !may(el) || asks() || el.disabled || el.readOnly ? 'none' : same(text(el), t) ? 'there' : text(el).trim() ? 'full' : 'empty';
          let now = look();
          if (put && now === 'empty') {
            if (kind(el) === 'rich') {
              el.focus();
              document.execCommand('insertText', false, t); // the page's own editing: its undo and its framework know of it
              await new Promise(r => setTimeout(r, 150));
            } else {
              Object.getOwnPropertyDescriptor(el.localName === 'input' ? HTMLInputElement.prototype : HTMLTextAreaElement.prototype, 'value').set.call(el, t);
              for (const type of ['input', 'change']) el.dispatchEvent(new Event(type, { bubbles: true }));
            }
            now = look();
          }
          if (now === 'there') take(el);
          out.push(now);
        }
        if (out.includes('there')) save(); // not sent yet: kept anew
        return out;
      };
    """#
}

extension Browser {
    /// From the page. No fields: sent, or wiped.
    func keep(_ said: [String: Any], of tab: Tab, in frame: WKFrameInfo) {
        guard let doc = said["doc"] as? String, let at = said["at"] as? String, let list = said["fields"] as? [[String]] else { return }
        let old = store.drafts.first { $0.doc == doc }, fields = list.filter { $0.count == 2 }.map { Draft.Field(key: $0[0], text: $0[1]) }
        if fields.isEmpty { if old != nil { forgetDrafts { $0.doc == doc } }; return }
        // A document's last word may come when the tab is already on another page.
        let bye = said["bye"] as? Bool == true
        guard let page = frame.isMainFrame ? Tab.place((said["url"] as? String).flatMap(URL.init)) : old?.page ?? Tab.place(tab.webView.url), page.hasPrefix("http"),
              Drafts.takes(tab, [URL(string: page)?.host() ?? "", frame.securityOrigin.host]), tab.draftsOff < tab.commits - (bye ? 1 : 0) else { return }
        if bye { tab.docs.remove(doc) } else { tab.docs.insert(doc) }
        store.drafts.removeAll { $0.doc == doc }
        store.drafts.append(Draft(doc: doc, at: at, page: page, top: frame.isMainFrame, profile: tab.profile, date: .now, fields: fields))
        saveDrafts()
    }

    func saveDrafts() {
        store.drafts = Drafts.tidy(store.drafts)
        write(store.drafts, to: Drafts.file)
    }

    func forgetDrafts(_ which: (Draft) -> Bool = { _ in true }) {
        for t in tabs where t.drafts.contains(where: which) { t.drafts.removeAll(where: which) }
        guard store.drafts.contains(where: which) else { return }
        store.drafts.removeAll(where: which)
        saveDrafts()
    }

    /// After each visit. What still stands on an open page isn't lost; neither is what the page kept by itself.
    func offerDrafts(on tab: Tab) {
        guard !store.drafts.isEmpty, let page = Tab.place(tab.url) else { return }
        func found() -> [Draft] {
            let open = tabs.reduce(into: Set<String>()) { $0.formUnion($1.docs) }
            return Drafts.tidy(store.drafts).filter { $0.page == page && $0.profile == tab.profile && !open.contains($0.doc) }
        }
        guard !found().isEmpty else { return }
        Task {
            try? await Task.sleep(for: .seconds(1.5)) // apps draw themselves after loading
            guard tab.isLoaded, Tab.place(tab.url) == page else { return }
            var left: [Draft] = []
            for d in found() { if let d = await tab.settle(d, put: false) { left.append(d) } }
            if Tab.place(tab.url) == page { tab.drafts = left }
        }
    }
}

extension Tab {
    /// What of it isn't on the page yet; nil = nothing, and then it is forgotten.
    fileprivate func settle(_ d: Draft, put: Bool) async -> Draft? {
        var answer: [String]?
        for f in d.top ? [nil] : await frameInfos().map(Optional.some) where answer == nil {
            answer = (try? await webView.callAsyncJavaScript("return await window.__ssDraft?.(at, fields, put)", arguments: ["at": d.at, "fields": d.fields.map { [$0.key, $0.text] }, "put": put],
                                                             in: f, contentWorld: .defaultClient)) as? [String]
        }
        guard let answer, answer.count == d.fields.count, answer.contains("there") else { return d }
        var left = d
        left.fields = zip(d.fields, answer).filter { $1 != "there" }.map(\.0)
        browser?.forgetDrafts { $0.doc == d.doc }
        guard !left.fields.isEmpty, let browser else { return nil }
        browser.store.drafts.append(left)
        browser.saveDrafts()
        return left
    }

    /// The user's click. True when all of it is in its place.
    func putBack() async -> Bool {
        let all = drafts, page = Tab.place(url)
        var left: [Draft] = []
        for d in all { if let d = await settle(d, put: true) { left.append(d) } }
        if Tab.place(url) == page { drafts = left }
        return left.isEmpty
    }

    func dropDrafts() {
        let docs = Set(drafts.map(\.doc))
        browser?.forgetDrafts { docs.contains($0.doc) }
        drafts = []
    }
}

/// At the bottom of the page it was typed on.
struct DraftCard: View {
    @Environment(Browser.self) private var browser
    let tab: Tab
    @State private var failed = false

    private var text: String { tab.drafts.flatMap(\.fields).map(\.text).joined(separator: "\n\n") }

    var body: some View {
        HStack(spacing: 10) {
            Icon("pencil-simple", size: 17)
            VStack(alignment: .leading, spacing: 1) {
                Text(failed ? "Its field isn't here now, or has text in it" : "Text you didn't send").fontWeight(.medium).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Text("“\(String(text.prefix(200)).replacingOccurrences(of: "\n", with: " "))”").lineLimit(1).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 12)
            Button("Discard") { tab.dropDrafts() }
            Button("Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                tab.dropDrafts()
                browser.show(L("Copied"))
            }
            Button("Put Back") { Task { failed = await !tab.putBack() } }.buttonStyle(.borderedProminent).tint(AgentMark.blue)
        }
        .font(.system(size: 13))
        .padding(.leading, 14).padding(.trailing, 10).padding(.vertical, 9)
        .frame(maxWidth: 540)
        .panel(.rect(cornerRadius: 16))
        .shadow(color: .black.opacity(0.12), radius: 10, y: 3)
        .padding(.bottom, 20)
    }
}
